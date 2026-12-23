import Core
import CoreGraphics
import Foundation
import Pilot

/// A tool call with everything it refers to looked up, so that gate and executor judge and do the same thing.
struct Action: Sendable {
    let call: ToolCall
    var target: ElementFacts?
    /// Where to act, in points.
    var point: CGPoint?
    var keys: KeyCombo?
    var app: InstalledApp?
    /// The control inside or around the target that a mouse click would press instead.
    var hit: ElementFacts?
    /// What was typed into this app recently. Commands can come in pieces.
    var typedBefore = ""
    var trail = AddressTrail()

    init(_ call: ToolCall) {
        self.call = call
    }
}

/// The offline rules. They use nothing but code: no setting, model reply or text on the screen can switch them off.
/// Whatever they do not understand needs a yes.
struct RuleGate: SafetyGate {
    /// Judges with the little a plain view knows, so more ends in a question than with a full state.
    func verdict(for call: ToolCall, on screen: ScreenView) async -> Verdict {
        var state = ScreenState(view: screen)
        state.app = RunningApp(process: 0, bundleIdentifier: screen.frontApp, name: "")
        for element in screen.elements {
            var facts = ElementFacts(role: element.role, subrole: element.isSecure ? "AXSecureTextField" : "")
            facts.label = element.label
            facts.isNamed = !element.label.isEmpty
            facts.frame = element.frame
            // Nobody said it is a native control.
            facts.isWeb = true
            facts.app = screen.frontApp
            state.elements[element.id] = facts
        }
        var action = Action(call)
        switch call {
        case .click(let target, _), .type(_, into: let target?), .scroll(_, at: let target?):
            switch target {
            case .element(let id): action.target = state.elements[id]
            case .point(let point):
                action.target = state.elements.values.filter { $0.frame.contains(point) }
                    .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            }
        case .press(let keys): action.keys = KeyCombo(keys)
        default: break
        }
        return verdict(for: action, in: state)
    }

    func verdict(for action: Action, in state: ScreenState) -> Verdict {
        let judge = Judge(action: action, state: state)
        if let verdict = judge.finishRenaming() { return verdict }
        switch action.call {
        case .look, .ask, .scroll: return .allow
        case .openApp(let name): return judge.open(name)
        case .openURL(let url): return judge.open(url)
        case .click(_, let kind): return judge.click(kind)
        case .type(let text, _): return judge.type(text)
        case .press(let keys): return judge.press(keys)
        }
    }

    /// The address this action opens, if the model wrote it.
    func writtenAddress(_ action: Action, in state: ScreenState) -> URL? {
        Judge(action: action, state: state).writtenAddress
    }

    /// Whether a task that was judged risky as a whole needs a yes for this action although the rules allow it.
    /// Looking around, moving about and filling in fields stay free.
    func isHarmlessStep(_ action: Action, in state: ScreenState) -> Bool {
        switch action.call {
        case .look, .ask, .scroll, .openApp, .type: true
        case .openURL: false
        case .click:
            action.hit == nil
                && action.target.map {
                    $0.isTextEntry || !$0.isWeb && Judge.structure.contains($0.role) || $0.role == "AXMenuBarItem"
                        || $0.role == "AXPopUpButton"
                } == true
        case .press:
            if case .named(let key)? = action.keys?.key {
                ![.return, .space, .delete, .forwardDelete].contains(key)
            } else {
                false
            }
        }
    }
}

private struct Judge {
    let action: Action
    let state: ScreenState

    /// Containers and texts of native apps. Clicking them selects or does nothing.
    static let structure: Set<String> = [
        "AXRow", "AXCell", "AXOutline", "AXTable", "AXList", "AXScrollArea", "AXScrollBar", "AXSplitGroup",
        "AXSplitter", "AXDisclosureTriangle", "AXWindow", "AXHeading", "AXLayoutArea", "AXLayoutItem", "AXRuler",
        "AXColumn", "AXValueIndicator", "AXTabGroup", "AXToolbar", "AXBrowser",
    ]

    private var frontApp: String? { state.app?.bundleIdentifier }

    /// The apps that a click or key could reach.
    private var owners: [Owner] {
        [state.app?.owner, state.focus?.owner, action.target?.owner, action.hit?.owner].compactMap(\.self)
    }
    private func isIn(_ apps: Set<String>) -> Bool { owners.contains { KnownApps.contains(apps, $0.bundleIdentifier) } }
    private var isInBrowser: Bool {
        owners.contains {
            $0.traits.contains(.showsWebsites) || KnownApps.contains(KnownApps.browsers, $0.bundleIdentifier)
        }
    }
    private var isInEditor: Bool {
        owners.contains { $0.traits.contains(.editsCode) || KnownApps.isEditor($0.bundleIdentifier) }
    }

    /// The strictest answer. Of two questions the first is asked.
    private static func strictest(_ verdicts: [Verdict]) -> Verdict {
        verdicts.first { if case .deny = $0 { true } else { false } } ?? verdicts.first { $0 != .allow } ?? .allow
    }

    private func confirm(_ kind: Confirmation.Kind, _ target: String, app: String? = nil) -> Verdict {
        .confirm(Confirmation(kind: kind, target: ElementReader.clean(target, limit: 1800), app: app ?? frontApp))
    }

    // MARK: Opening

    func open(_ name: String) -> Verdict {
        let names = [name] + (action.app?.names ?? [])
        if let app = action.app {
            if let verdict = start(.installed(Owner(bundleIdentifier: app.bundleIdentifier, traits: app.traits))) {
                return verdict
            }
        }
        if KnownApps.contains(KnownApps.commandLines, name) || names.contains(where: RiskWords.namesCommandLine) {
            return .deny(.dangerousCommand)
        }
        return .allow
    }

    /// Nil if the app may be started.
    private func start(_ app: StartedApp) -> Verdict? {
        guard case .installed(let app) = app else { return nil }
        if app.traits.contains(.runsCommands) || KnownApps.contains(KnownApps.commandLines, app.bundleIdentifier) {
            return .deny(.dangerousCommand)
        }
        return KnownApps.contains(KnownApps.secrets, app.bundleIdentifier) ? .deny(.password) : nil
    }

    /// The address that the model wrote and that this action opens.
    var writtenAddress: URL? {
        switch action.call {
        case .openURL(let url): return url
        case .press where [.named(.return), .named(.space)].contains(action.keys?.key): break
        case .click where action.target.map(mayOpenAddress) == true: break
        default: return nil
        }
        for text in unopenedAddresses { if case .url(let url) = TypedAddress(text) { return url } }
        return nil
    }

    /// - Parameter isLink: The address comes from a page and not from the model, so it cannot carry anything the model
    ///   knows.
    func open(_ url: URL, isLink: Bool = false) -> Verdict {
        let scheme = url.scheme?.lowercased()
        // The page's own script, as behind a button, or a draft.
        if isLink, scheme == "javascript" || scheme == "mailto" { return confirm(.other, url.absoluteString) }
        // Other schemes start apps, run scripts or read files.
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else {
            return .deny(.dangerousCommand)
        }
        guard AddressRisk.needsConsent(url) || !isLink && action.trail.needsConsent(url) else { return .allow }
        // The host comes first: it says where the address really leads.
        return confirm(.other, "\(url.host() ?? "") - \(url.absoluteString)")
    }

    // MARK: Clicking

    func click(_ kind: ClickKind) -> Verdict {
        if let verdict = forbiddenApp() { return verdict }
        guard let target = action.target else { return confirm(.other, Words.unknownSpot) }
        // What is inside is named more exactly than what is around it.
        return Self.strictest([action.hit, target].compactMap(\.self).map { press($0, isDouble: kind == .double) })
    }

    /// Terminals, script editors and launchers in front; windows that take secrets.
    private func forbiddenApp() -> Verdict? {
        let verdicts = owners.compactMap { start(.installed($0)) }
        return verdicts.isEmpty ? nil : Self.strictest(verdicts)
    }

    /// What happens when this element is pressed, by whatever means.
    private func press(_ target: ElementFacts, isDouble: Bool = false) -> Verdict {
        let texts = target.texts.filter { !$0.isEmpty }
        let name = target.label.isEmpty ? Words.unnamed : target.label
        if let started = startsCode(target, opens: isDouble) { return started }
        if let verdict = giveName(target) { return verdict }
        let opened = mayOpenAddress(target) ? Self.strictest(unopenedAddresses.map(enterAddress)) : .allow
        if case .deny = opened { return opened }
        if target.subrole == "AXCloseButton" { return confirm(.close, Words.closeButton, app: target.app) }
        // Only puts the cursor there.
        if target.isTextEntry { return .allow }
        if !target.isWeb, KnownApps.contains(KnownApps.mail, target.app ?? frontApp),
            RiskWords.startsReply(target.label)
        {
            return .allow
        }
        if texts.contains(where: RiskWords.isPaste) {
            // "Paste and go" also opens what nobody has seen yet.
            if texts.contains(where: RiskWords.isPasteAndGo) { return confirm(.other, name) }
            if let paste = pasteVerdict() { return paste }
        }
        let link = linkVerdict(target)
        if case .deny = link { return link }

        let isLongNativeRow =
            !target.isWeb && Self.structure.contains(target.role) && target.label.split(separator: " ").count > 4
        if !isLongNativeRow, let kind = Self.worst(texts.compactMap(RiskWords.kind)) {
            return confirm(kind, name, app: target.app)
        }
        if link != .allow { return link }
        if opened != .allow { return opened }
        if let verdict = openInBrowser(target, isDouble: isDouble) { return verdict }
        if KnownApps.contains(KnownApps.settings, target.app ?? frontApp), changesSettings(target) {
            return confirm(.other, name, app: target.app)
        }
        if !target.isWeb, Self.structure.contains(target.role) || target.role == "AXStaticText" { return .allow }
        guard target.isNamed else { return confirm(.other, name, app: target.app) }
        if texts.contains(where: FoldedText.hasForeignLetters) { return confirm(.other, name, app: target.app) }
        // Nobody writes a sentence on a button, except to talk somebody into something.
        if target.role != "AXLink", target.role != "AXStaticText", target.label.count > 100 {
            return confirm(.other, name, app: target.app)
        }
        if RiskWords.isGenericConsent(target.label), let kind = kindOfSurroundings() {
            return confirm(kind, name, app: target.app)
        }
        return .allow
    }

    private func linkVerdict(_ target: ElementFacts) -> Verdict {
        switch target.link ?? (target.role == "AXLink" ? .unreadable : nil) {
        case nil: .allow
        case .to(let url): open(url, isLink: true)
        // Nobody knows what it would start.
        case .unreadable: confirm(.other, target.label.isEmpty ? Words.unnamed : target.label, app: target.app)
        }
    }

    /// A browser gives the chosen file to the page, or asks whether another app may open something.
    private func openInBrowser(_ target: ElementFacts, isDouble: Bool) -> Verdict? {
        guard isInBrowser, !target.isWeb else { return nil }
        let isOpen = target.role == "AXButton" && RiskWords.isOpen(target.label)
        if state.filePanel == .open, isOpen || isDouble { return confirm(.send, target.label, app: target.app) }
        return isOpen ? confirm(.other, target.label, app: target.app) : nil
    }

    /// The field of a browser that opens addresses, if it has the cursor.
    private var addressField: ElementFacts? {
        isInBrowser ? state.focus.flatMap { $0.isLine ? $0 : nil } : nil
    }

    /// What the address fields hold, unless it is just the address of the page that is open.
    private var unopenedAddresses: [String] {
        guard isInBrowser else { return [] }
        // The cursor may have moved on to the button.
        let others = state.elements.values.filter { $0.isLine && $0.texts.contains(where: RiskWords.namesAddressField) }
        let pages = Set(state.pages.map { AddressTrail.plain($0.absoluteString) })
        return ([addressField].compactMap(\.self) + others).map(\.value)
            .filter { !$0.isEmpty && !pages.contains(AddressTrail.plain($0)) }
    }

    /// Any control of the browser itself could be the one that opens what the address field holds: "Go", a suggestion
    /// below it, a menu item. Names are no help here, and an ordinary address costs no question.
    private func mayOpenAddress(_ target: ElementFacts) -> Bool {
        isInBrowser && !target.isWeb && !target.isTextEntry
            && ![
                "AXMenuBarItem", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXTab", "AXTabButton", "AXScrollBar",
                "AXDisclosureTriangle", "AXSlider",
            ].contains(target.role)
    }

    /// Run buttons, terminals and command lists of editors, which are often web pages themselves.
    private func startsCodeInEditor(_ target: ElementFacts, opens: Bool) -> Bool {
        guard isInEditor, !target.isTextEntry else { return false }
        if state.focus.map({ isPalette($0) }) == true { return true }
        let isText = ["AXStaticText", "AXHeading", "AXImage"].contains(target.role)
        // Files may have any name; they are only shown.
        let isFile =
            target.role != "AXButton" && target.role != "AXMenuItem"
            && target.label.contains(/^[^\s,]+\.[A-Za-z0-9]{1,8}($|[\s,])/)
        guard !isFile, !isText || opens else { return false }
        if target.texts.contains(where: { RiskWords.namesCommandLine(String($0.prefix(120))) }) { return true }
        return !Self.structure.contains(target.role) && target.texts.contains(where: RiskWords.startsProgram)
    }

    /// The box for opening files runs commands after ">" and some words.
    private func isPalette(_ field: ElementFacts, typing text: String = "") -> Bool {
        guard field.isTextEntry, field.role != "AXTextArea" else { return false }
        return isCommandLine(field)
            || [text, field.value + text].contains { text in
                let text = FoldedText.fold(FoldedText.visible(text) + (text.last?.isWhitespace == true ? " " : ""))
                return [">", "task ", "debug ", "term "].contains(where: text.hasPrefix)
            }
    }

    /// Items that open a command line or run a file.
    private func startsCode(_ target: ElementFacts, opens: Bool) -> Verdict? {
        let name = target.label.isEmpty ? Words.unnamed : target.label
        if let app = target.opensApp, let verdict = start(app) { return verdict }
        if startsCodeInEditor(target, opens: opens) { return .deny(.dangerousCommand) }
        // A page may write about terminals; a control of an app that names one opens it. Many apps are web pages, too.
        let isPage =
            target.isWeb
            && (isInBrowser || !["AXButton", "AXMenuItem", "AXMenuBarItem", "AXTab"].contains(target.role))
        if !isPage, !isInEditor, target.role != "AXStaticText" || opens, !target.isTextEntry,
            target.texts.contains(where: { $0.count < 60 && RiskWords.namesCommandLine($0) })
        {
            return .deny(.dangerousCommand)
        }
        // Lists of downloads open a file with one click.
        let opensFile =
            opens || !target.isWeb && ["AXButton", "AXLink", "AXMenuItem", "AXDockItem"].contains(target.role)
        if opensFile {
            // The name of an app ends in ".app", too, but the app itself is known.
            if target.file == .program || target.opensApp == nil && target.texts.contains(where: FileKind.isProgram) {
                return .deny(.dangerousCommand)
            }
            if target.opensApp == .unknown || target.file == .unclear { return confirm(.other, name, app: target.app) }
        }
        // The name alone proves nothing: Finder hides endings, and an alias can have any name.
        if opens, KnownApps.contains([KnownApps.finder], target.app ?? frontApp), target.file == nil,
            target.opensApp == nil, !ElementFacts.pressableRoles.contains(target.role)
        {
            return confirm(.other, name, app: target.app)
        }
        // "Open With", "Services" and "Recent Items" hand over to another app, and only its name is known.
        if target.role == "AXMenuItem", target.containers.contains(where: RiskWords.startsOtherApps) {
            return confirm(.other, name, app: target.app)
        }
        guard !target.isWeb, ElementFacts.pressableRoles.contains(target.role), !target.isTextEntry else { return nil }
        // "Open" in a menu of Finder starts the selected file or app.
        if KnownApps.contains([KnownApps.finder], target.app ?? frontApp), RiskWords.isOpen(target.label) {
            return openSelection(target.label)
        }
        return nil
    }

    private func changesSettings(_ target: ElementFacts) -> Bool {
        ["AXButton", "AXCheckBox", "AXSwitch", "AXToggle", "AXRadioButton", "AXPopUpButton", "AXMenuItem", "AXSlider"]
            .contains(target.role)
    }

    /// Risk words in the texts around a control that only says "OK". Other buttons do not count: they do their own.
    private func kindOfSurroundings() -> Confirmation.Kind? {
        let texts = state.elements.values.filter { ["AXStaticText", "AXHeading", "AXImage"].contains($0.role) }
            .flatMap(\.texts)
        return Self.worst((texts + [state.view.windowTitle ?? ""]).compactMap(RiskWords.kind))
    }

    private static func worst(_ kinds: [Confirmation.Kind]) -> Confirmation.Kind? {
        [.pay, .buy, .delete, .send, .close, .other].first(where: kinds.contains)
    }

    // MARK: Typing

    func type(_ text: String) -> Verdict {
        if let verdict = forbiddenApp() { return verdict }
        let field = action.target ?? state.focus
        if let verdict = forbiddenField(field, typing: text) { return verdict }
        if ShellRisk.isDangerous(text) || ShellRisk.isDangerous(action.typedBefore + text.prefix(1000)) {
            return .deny(.dangerousCommand)
        }
        let address = ((field?.value ?? "") + text).lowercased().filter { !$0.isWhitespace }
        let start = text.lowercased().filter { !$0.isWhitespace }
        if ["javascript:", "data:", "vbscript:", "file:"].contains(where: {
            start.hasPrefix($0) || address.hasPrefix($0)
        }),
            isInBrowser || field?.isWeb != false
        {
            return .deny(.dangerousCommand)
        }
        if let field {
            let whole = field.value + text
            // Judged again when it is opened; here it only must not lie ready for a click on a suggestion.
            if field.ref == addressField?.ref, field.isTextEntry, !field.isWeb, isInBrowser,
                [text, whole].contains(where: { if case .deny = enterAddress($0) { true } else { false } })
            {
                return .deny(.dangerousCommand)
            }
            // An early warning. The name itself is judged when it takes effect.
            if state.filePanel == .save || isIn([KnownApps.finder]), isName(field), Self.isProgram(whole) {
                return .deny(.dangerousCommand)
            }
        }

        let name = field.map { $0.label.isEmpty ? Words.unnamed : $0.label } ?? Words.unknownField
        // In a field for one line it takes effect with everything that is there.
        let text = field?.isLine == true ? (field?.value ?? "") + text : text
        // Return can send or confirm, wherever it lands.
        if text.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) }) {
            return confirm(isIn(KnownApps.chats) ? .send : .other, "\(name): \(Self.shortened(text))")
        }
        // Tab leaves the field, other control characters are commands.
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return confirm(.other, "\(name): \(Self.shortened(text))")
        }
        // Without a text field, letters are shortcuts.
        guard let field, field.isTextEntry else {
            return confirm(.other, "\(name): \(Self.shortened(text))")
        }
        // Another window, perhaps a system dialog for a password, may be the one that gets the keys.
        if state.isSecureInputActive { return confirm(.other, "\(name): \(Self.shortened(text))") }
        if field.texts.contains(where: RiskWords.namesPaymentData) { return confirm(.pay, name) }
        if field.selectionLength > Self.bigSelection { return confirm(.delete, name) }
        return .allow
    }

    /// Long texts keep their beginning and their end.
    private static func shortened(_ text: String) -> String {
        text.count <= 1500 ? text : "\(text.prefix(1000)) … \(text.suffix(400))"
    }

    /// More selected characters than this are lost only after a yes.
    private static let bigSelection = 200

    /// Password fields and command lines inside other apps.
    private func forbiddenField(_ field: ElementFacts?, typing text: String = "") -> Verdict? {
        if let field {
            if field.isSecret { return .deny(.password) }
            if isCommandLine(field) || isInEditor && isPalette(field, typing: text) { return .deny(.dangerousCommand) }
        }
        // Something hides typing, and it is not clear that it is something else.
        if state.isSecureInputActive, field?.isTextEntry != true { return .deny(.password) }
        // Editors do not always say that the cursor is in their terminal.
        if isInEditor, field?.isTextEntry != true || field?.isNamed != true {
            return .deny(.dangerousCommand)
        }
        return nil
    }

    private func isCommandLine(_ field: ElementFacts) -> Bool {
        if field.texts.contains(where: { RiskWords.namesCommandLine(String($0.prefix(120))) }) { return true }
        // A page may have a chapter about terminals; in an app it is a panel.
        if !(isInBrowser && field.isWeb), field.containers.contains(where: RiskWords.namesCommandLine) { return true }
        // Developer tools in a window of their own.
        return isInBrowser
            && ["devtools", "developer tools", "web inspector", "webinformationen"]
                .contains { (state.view.windowTitle ?? "").lowercased().contains($0) }
    }

    // MARK: Names of files

    private func isName(_ field: ElementFacts) -> Bool {
        field.isLine && !field.subrole.contains("Search") && !field.role.contains("Search")
    }

    /// Names under which a text would be run later: scripts, settings of the shell and jobs of the system.
    private static func isProgram(_ text: String) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return FileKind.isProgram(name: name) || name.hasPrefix(".") && !name.hasPrefix("./") || name.contains("/.")
            || name.contains("library/launch")
    }

    /// Finder takes a new name as soon as the cursor leaves it, whatever does that. Nil if there is none, or if the
    /// action keeps editing.
    func finishRenaming() -> Verdict? {
        guard frontApp?.lowercased() == KnownApps.finder, let field = state.focus, isName(field),
            Self.isProgram(field.value)
        else { return nil }
        switch action.call {
        case .look, .ask, .scroll, .type: return nil
        case .click: if let ref = action.target?.ref, ref == field.ref { return nil }
        case .openApp, .openURL: break
        case .press:
            guard let keys = action.keys else { return nil }
            switch keys.key {
            case .named(let key):
                let editing: [KeyCombo.Named] = [
                    .escape, .left, .right, .up, .down, .home, .end, .delete, .forwardDelete, .space,
                ]
                if editing.contains(key), !keys.modifiers.contains(.command) || key != .down && key != .up {
                    return nil
                }
            case .character(let key):
                if keys.modifiers.isSubset(of: .shift) || keys.modifiers == .command && "acvxz".contains(key) {
                    return nil
                }
            }
        }
        return .deny(.dangerousCommand)
    }

    /// Judges the name that a button gives to a file. Nil if it gives none, or a harmless one.
    private func giveName(_ target: ElementFacts) -> Verdict? {
        guard target.role == "AXButton", !target.isWeb, !RiskWords.isCancel(target.label) else { return nil }
        let isFinder =
            KnownApps.contains([KnownApps.finder], target.app ?? frontApp) || frontApp?.lowercased() == KnownApps.finder
        // "Use .command" after a file got another ending.
        if state.filePanel == .save || isFinder,
            target.label.split(separator: " ").contains(where: { word in
                FileKind.isProgram(name: word.trimmingCharacters(in: .alphanumerics.union(["."]).inverted))
            })
        {
            return .deny(.dangerousCommand)
        }
        if state.filePanel == .save { return saveName() }
        let names = nameFields.map(\.value)
        if isFinder, let server = names.first(where: { $0.contains("://") }) { return confirm(.other, server) }
        // Perhaps a dialog for a file that does not say so. Editors show files with such names and do not run them.
        guard RiskWords.isSave(target.label), !isInEditor,
            let name = names.first(where: { Self.isProgram($0) && !$0.contains("://") && !$0.contains("@") })
        else { return nil }
        return confirm(.other, "\(target.label): \(name)", app: target.app)
    }

    private var nameFields: [ElementFacts] {
        ([state.focus].compactMap(\.self) + state.elements.values).filter(isName)
    }

    private func saveName() -> Verdict? {
        let names = nameFields.map(\.value)
        if names.contains(where: Self.isProgram) { return .deny(.dangerousCommand) }
        // The end of a long name was not read, and it is what counts.
        if let long = names.first(where: { $0.count >= ElementFacts.maxValue }) { return confirm(.other, long) }
        return names.isEmpty ? confirm(.other, Words.unknownField) : nil
    }

    private func pasteVerdict() -> Verdict? {
        if let verdict = forbiddenField(state.focus) { return verdict }
        return state.focus?.isTextEntry == true ? nil : confirm(.other, Words.paste)
    }

    // MARK: Keys

    func press(_ text: String) -> Verdict {
        if let verdict = forbiddenApp() { return verdict }
        guard let keys = action.keys else { return confirm(.other, text) }
        if opensCommandLine(keys) { return .deny(.dangerousCommand) }
        let title = state.shortcuts[keys]
        let name = title.map { "\(keys.symbols) (\($0))" } ?? keys.symbols
        if let title {
            if RiskWords.namesCommandLine(title) { return .deny(.dangerousCommand) }
            if !RiskWords.isPaste(title), let kind = RiskWords.kind(in: title) { return confirm(kind, name) }
        }
        switch keys.key {
        case .named(let key): return press(key, keys.modifiers, name: name)
        case .character(let key): return press(key, keys.modifiers, name: name, isKnown: title != nil)
        }
    }

    private func press(_ key: KeyCombo.Named, _ modifiers: KeyCombo.Modifiers, name: String) -> Verdict {
        let isInText = state.focus?.isTextEntry == true
        switch key {
        case .return, .space:
            if let verdict = forbiddenField(state.focus), key == .return || !isInText { return verdict }
            // With modifiers it opens the address in another tab or window.
            if key == .return, !state.hasOpenMenu, let field = addressField { return enterAddress(field.value) }
            if !modifiers.isSubset(of: .shift) { return confirm(key == .return ? .send : .other, name) }
            return key == .space && isInText && !state.hasOpenMenu ? .allow : activate(key, name: name)
        case .delete, .forwardDelete:
            let isSmall = (state.focus?.selectionLength ?? 0) <= Self.bigSelection
            return isInText && isSmall && !modifiers.contains([.command, .shift]) ? .allow : confirm(.delete, name)
        case .escape:
            return modifiers.isEmpty ? .allow : confirm(.close, name)
        case .down where modifiers.contains(.command) && isIn([KnownApps.finder]):
            return openSelection(name)
        case .up, .down, .left, .right, .home, .end, .pageUp, .pageDown, .tab:
            return modifiers.contains(.control) && key != .tab ? confirm(.other, name) : .allow
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12:
            return confirm(.other, name)
        }
    }

    /// Return and Space press something. Finds out what.
    private func activate(_ key: KeyCombo.Named, name: String) -> Verdict {
        if state.hasOpenMenu {
            return state.selectedMenuItem.map { press($0, isDouble: true) } ?? confirm(.other, name)
        }
        if key == .return, state.filePanel == .save, let verdict = saveName() { return verdict }
        var verdicts: [Verdict] = []
        if key == .return, let button = state.defaultButton { verdicts.append(press(button)) }
        if let focus = state.focus, ElementFacts.pressableRoles.contains(focus.role) {
            verdicts.append(press(focus, isDouble: true))
        }
        let strictest = Self.strictest(verdicts)
        if strictest != .allow { return strictest }
        if !verdicts.isEmpty { return .allow }
        if key == .return, isInBrowser, state.filePanel == .open { return confirm(.send, name) }

        guard let focus = state.focus else { return confirm(.other, name) }
        let field = "\(name) - \(focus.label.isEmpty ? Words.unnamed : focus.label)"
        if focus.isTextEntry {
            if isIn(KnownApps.chats) { return confirm(.send, field) }
            if focus.subrole == "AXSearchField" || focus.role == "AXSearchField" { return .allow }
            // On a web page Return sends the form, or the message.
            if focus.isWeb { return confirm(.send, field) }
            // An unknown chat app sends with Return.
            if state.elements.values.contains(where: {
                ElementFacts.pressableRoles.contains($0.role) && RiskWords.isSend($0.label)
            }) {
                return confirm(.send, field)
            }
            if focus.role == "AXTextArea" { return .allow }
            // A box that runs what it holds, however it got there.
            if ShellRisk.isDangerous(focus.value) { return .deny(.dangerousCommand) }
            // A file name or folder, or the address of a server.
            if isIn([KnownApps.finder]) { return focus.value.contains("://") ? confirm(.other, focus.value) : .allow }
        }
        return confirm(.other, field)
    }

    /// The address field of a browser takes more than web addresses: `shortcuts://` would start a shortcut.
    private func enterAddress(_ text: String) -> Verdict {
        // Long enough to carry content of the screen away.
        if text.count > 400 { return confirm(.other, text) }
        return switch TypedAddress(text) {
        case .words: .allow
        case .url(let url): open(url)
        case .unclear: confirm(.other, text)
        case .otherScheme: .deny(.dangerousCommand)
        }
    }

    private func openSelection(_ name: String) -> Verdict {
        guard !state.selection.isEmpty else { return .deny(.dangerousCommand) }
        return Self.strictest(state.selection.compactMap { startsCode($0, opens: true) })
    }

    private func press(_ key: Character, _ modifiers: KeyCombo.Modifiers, name: String, isKnown: Bool) -> Verdict {
        if modifiers.isSubset(of: .shift) { return type(String(key)) }
        let isInText = state.focus?.isTextEntry == true
        let isPlainCommand = modifiers == .command
        switch key {
        case "q" where modifiers.contains(.command), "w" where modifiers.contains(.command):
            return confirm(.close, name)
        case "d" where modifiers == [.command, .shift] && isIn(KnownApps.mail): return confirm(.send, name)
        case "v" where modifiers.isSuperset(of: [.command, .shift]) && addressField != nil:
            // "Paste and go" in some browsers.
            return confirm(.other, name)
        case "v" where modifiers.contains(.command):
            return forbiddenField(state.focus) ?? (isInText ? .allow : confirm(.other, name))
        case "x" where isPlainCommand:
            let isSmall = (state.focus?.selectionLength ?? .max) <= Self.bigSelection
            return isInText && isSmall ? .allow : confirm(.delete, name)
        case "o" where isPlainCommand && isIn([KnownApps.finder]): return openSelection(name)
        default: break
        }
        if isPlainCommand, "abcfgilmnoprstuz,+-=0123456789[]`h".contains(key) { return .allow }
        if modifiers == [.command, .shift], "ntzgs[]+=".contains(key) { return .allow }
        return isKnown ? .allow : confirm(.other, name)
    }

    /// Spotlight, consoles of browsers and terminals of editors.
    private func opensCommandLine(_ keys: KeyCombo) -> Bool {
        let hasCommand = keys.modifiers.contains(.command)
        if keys.key == .named(.space), hasCommand { return true }
        if isInBrowser {
            if keys.key == .named(.f12) { return true }
            if case .character(let key) = keys.key {
                if keys.modifiers.isSuperset(of: [.command, .option]), "ijcku".contains(key) { return true }
                if keys.modifiers == [.command, .shift], "ijck".contains(key) { return true }
            }
        }
        if isInEditor {
            switch keys.key {
            case .named(.return): return !keys.modifiers.isEmpty
            case .named(.f12), .named(.f4): return !keys.modifiers.isEmpty
            case .named(let key): return [.f1, .f5, .f6, .f8, .f9, .f10].contains(key)
            case .character(let key):
                if key == "`" || key == "~" || keys.modifiers.contains(.control) { return true }
                if key == "t", keys.modifiers == [.option, .shift] { return true }
                return hasCommand && ("jrub".contains(key) || "pacy".contains(key) && keys.modifiers.contains(.shift))
            }
        }
        return false
    }
}

/// Texts of the gate that the user reads in a confirmation.
enum Words {
    static var unnamed: String { String(localized: "target.unnamed", bundle: .module) }
    static var unknownSpot: String { String(localized: "target.unknownSpot", bundle: .module) }
    static var unknownField: String { String(localized: "target.unknownField", bundle: .module) }
    static var closeButton: String { String(localized: "target.closeButton", bundle: .module) }
    static var paste: String { String(localized: "target.paste", bundle: .module) }
    static var handOver: String { String(localized: "login.handOver", bundle: .module) }
}

extension Bundle {
    static var pilotLive: Bundle { .module }
}
