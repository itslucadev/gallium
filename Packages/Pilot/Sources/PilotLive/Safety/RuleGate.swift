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
    /// What was typed into this app recently. Commands can come in pieces.
    var typedBefore = ""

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
        switch action.call {
        case .look, .ask, .scroll: return .allow
        case .openApp(let name): return judge.open(name)
        case .openURL(let url): return judge.open(url)
        case .click(_, let kind): return judge.click(kind)
        case .type(let text, _): return judge.type(text)
        case .press(let keys): return judge.press(keys)
        }
    }

    /// Whether a task that was judged risky as a whole needs a yes for this action although the rules allow it.
    /// Looking around, moving about and filling in fields stay free.
    func isHarmlessStep(_ action: Action, in state: ScreenState) -> Bool {
        switch action.call {
        case .look, .ask, .scroll, .openApp, .type: true
        case .openURL: false
        case .click:
            action.target.map {
                $0.isTextEntry || !$0.isWeb && Judge.structure.contains($0.role) || $0.role == "AXMenuBarItem"
                    || $0.role == "AXPopUpButton"
            } ?? false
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

    private func isIn(_ apps: Set<String>) -> Bool {
        KnownApps.contains(apps, frontApp) || KnownApps.contains(apps, state.focus?.app)
    }

    private func confirm(_ kind: Confirmation.Kind, _ target: String, app: String? = nil) -> Verdict {
        .confirm(Confirmation(kind: kind, target: ElementReader.clean(target, limit: 1800), app: app ?? frontApp))
    }

    // MARK: Opening

    func open(_ name: String) -> Verdict {
        let names = [name] + (action.app?.names ?? [])
        if let app = action.app {
            if app.runsCommands || KnownApps.contains(KnownApps.commandLines, app.bundleIdentifier) {
                return .deny(.dangerousCommand)
            }
            if KnownApps.contains(KnownApps.secrets, app.bundleIdentifier) { return .deny(.password) }
        }
        if KnownApps.contains(KnownApps.commandLines, name) || names.contains(where: RiskWords.namesCommandLine) {
            return .deny(.dangerousCommand)
        }
        return .allow
    }

    func open(_ url: URL) -> Verdict {
        // Other schemes start apps, run scripts or read files.
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else {
            return .deny(.dangerousCommand)
        }
        guard AddressRisk.needsConsent(url) else { return .allow }
        // The host comes first: it says where the address really leads.
        return confirm(.other, "\(url.host() ?? "") - \(url.absoluteString)")
    }

    // MARK: Clicking

    func click(_ kind: ClickKind) -> Verdict {
        if let verdict = forbiddenApp() { return verdict }
        guard let target = action.target else { return confirm(.other, Words.unknownSpot) }
        return press(target, isDouble: kind == .double)
    }

    /// Terminals, script editors and launchers in front; windows that take secrets.
    private func forbiddenApp() -> Verdict? {
        if isIn(KnownApps.commandLines) || KnownApps.contains(KnownApps.commandLines, action.target?.app) {
            return .deny(.dangerousCommand)
        }
        if isIn(KnownApps.secrets) || KnownApps.contains(KnownApps.secrets, action.target?.app) {
            return .deny(.password)
        }
        return nil
    }

    /// What happens when this element is pressed, by whatever means.
    private func press(_ target: ElementFacts, isDouble: Bool = false) -> Verdict {
        let texts = target.texts.filter { !$0.isEmpty }
        let name = target.label.isEmpty ? Words.unnamed : target.label
        if let started = startsCode(target, opens: isDouble) { return started }
        if target.subrole == "AXCloseButton" { return confirm(.close, Words.closeButton, app: target.app) }
        // Only puts the cursor there.
        if target.isTextEntry { return .allow }
        if !target.isWeb, KnownApps.contains(KnownApps.mail, target.app ?? frontApp),
            RiskWords.startsReply(target.label)
        {
            return .allow
        }
        if texts.contains(where: RiskWords.isPaste), let paste = pasteVerdict() { return paste }

        let isLongNativeRow =
            !target.isWeb && Self.structure.contains(target.role) && target.label.split(separator: " ").count > 4
        if !isLongNativeRow, let kind = Self.worst(texts.compactMap(RiskWords.kind)) {
            return confirm(kind, name, app: target.app)
        }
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

    /// Items that open a command line or run a file.
    private func startsCode(_ target: ElementFacts, opens: Bool) -> Verdict? {
        if let app = target.opensApp {
            if KnownApps.contains(KnownApps.commandLines, app) { return .deny(.dangerousCommand) }
            if KnownApps.contains(KnownApps.secrets, app) { return .deny(.password) }
        }
        // A page may write about terminals; a control of an app that names one opens it.
        if !target.isWeb, target.role != "AXStaticText" || opens, !target.isTextEntry,
            target.texts.contains(where: { $0.count < 60 && RiskWords.namesCommandLine($0) })
        {
            return .deny(.dangerousCommand)
        }
        // Lists of downloads open a file with one click.
        let opensFile = opens || !target.isWeb && ["AXButton", "AXLink", "AXMenuItem"].contains(target.role)
        if opensFile, target.file == .program || target.texts.contains(where: FileKind.isProgram) {
            return .deny(.dangerousCommand)
        }
        // Without an ending it may be a folder, or a program that opens Terminal.
        if opens, KnownApps.contains([KnownApps.finder], target.app ?? frontApp), target.file == nil,
            target.opensApp == nil, !target.label.contains(/\.[A-Za-z0-9]{2,5}$/),
            !ElementFacts.pressableRoles.contains(target.role)
        {
            return confirm(.other, target.label.isEmpty ? Words.unnamed : target.label, app: target.app)
        }
        guard !target.isWeb, ElementFacts.pressableRoles.contains(target.role), !target.isTextEntry else { return nil }
        if KnownApps.isEditor(target.app ?? frontApp), target.texts.contains(where: RiskWords.startsProgram) {
            return .deny(.dangerousCommand)
        }
        // "Open" in a menu of Finder starts the selected file or app.
        if KnownApps.contains([KnownApps.finder], target.app ?? frontApp), RiskWords.isOpen(target.label) {
            let verdict = openSelection(target.label)
            return verdict == .allow ? nil : verdict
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
        if let verdict = forbiddenField(field) { return verdict }
        if ShellRisk.isDangerous(text) || ShellRisk.isDangerous(action.typedBefore + text.prefix(1000)) {
            return .deny(.dangerousCommand)
        }
        let address = ((field?.value ?? "") + text).lowercased().filter { !$0.isWhitespace }
        let start = text.lowercased().filter { !$0.isWhitespace }
        if ["javascript:", "data:", "vbscript:", "file:"].contains(where: {
            start.hasPrefix($0) || address.hasPrefix($0)
        }),
            isIn(KnownApps.browsers) || field?.isWeb != false
        {
            return .deny(.dangerousCommand)
        }

        let name = field.map { $0.label.isEmpty ? Words.unnamed : $0.label } ?? Words.unknownField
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
    private func forbiddenField(_ field: ElementFacts?) -> Verdict? {
        if let field {
            if field.isSecret { return .deny(.password) }
            if isCommandLine(field) { return .deny(.dangerousCommand) }
        }
        // Something hides typing, and it is not clear that it is something else.
        if state.isSecureInputActive, field?.isTextEntry != true { return .deny(.password) }
        // Editors do not always say that the cursor is in their terminal.
        if KnownApps.isEditor(frontApp), field?.isTextEntry != true || field?.isNamed != true {
            return .deny(.dangerousCommand)
        }
        return nil
    }

    private func isCommandLine(_ field: ElementFacts) -> Bool {
        if field.texts.contains(where: { $0.count < 120 && RiskWords.namesCommandLine($0) }) { return true }
        // Developer tools in a window of their own.
        return isIn(KnownApps.browsers)
            && ["devtools", "developer tools", "web inspector", "webinformationen"]
                .contains { (state.view.windowTitle ?? "").lowercased().contains($0) }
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
        var verdicts: [Verdict] = []
        if key == .return, let button = state.defaultButton { verdicts.append(press(button)) }
        if let focus = state.focus, ElementFacts.pressableRoles.contains(focus.role) {
            verdicts.append(press(focus, isDouble: true))
        }
        if let denied = verdicts.first(where: { if case .deny = $0 { true } else { false } }) { return denied }
        if let asks = verdicts.first(where: { $0 != .allow }) { return asks }
        if !verdicts.isEmpty { return .allow }

        guard let focus = state.focus else { return confirm(.other, name) }
        let field = "\(name) - \(focus.label.isEmpty ? Words.unnamed : focus.label)"
        if focus.isTextEntry {
            if isIn(KnownApps.chats) { return confirm(.send, field) }
            if !focus.isWeb, isIn(KnownApps.browsers), focus.role != "AXTextArea" { return enterAddress(focus.value) }
            if focus.subrole == "AXSearchField" || focus.role == "AXSearchField" { return .allow }
            // On a web page Return sends the form, or the message.
            if focus.isWeb { return confirm(.send, field) }
            if focus.role == "AXTextArea" { return .allow }
            // A file name.
            if isIn([KnownApps.finder]) { return .allow }
        }
        return confirm(.other, field)
    }

    /// The address field of a browser takes more than web addresses: `shortcuts://` would start a shortcut.
    private func enterAddress(_ text: String) -> Verdict {
        let text = FoldedText.visible(text)
        let hasScheme = text.contains(/^[A-Za-z][A-Za-z0-9+.\-]*:/) && !text.contains(/^[^:\/\s]+:\d+(\/|$)/)
        if hasScheme, !text.contains(/^[^:]+:\s/) {
            return URL(string: text).map { open($0) } ?? .deny(.dangerousCommand)
        }
        // Words are searched for.
        guard !text.contains(" "), text.contains(/[.:\/]/), let url = URL(string: "https://\(text)") else {
            return .allow
        }
        return open(url)
    }

    private func openSelection(_ name: String) -> Verdict {
        guard !state.selection.isEmpty else { return .deny(.dangerousCommand) }
        for item in state.selection {
            if let verdict = startsCode(item, opens: true) { return verdict }
        }
        return .allow
    }

    private func press(_ key: Character, _ modifiers: KeyCombo.Modifiers, name: String, isKnown: Bool) -> Verdict {
        if modifiers.isSubset(of: .shift) { return type(String(key)) }
        let isInText = state.focus?.isTextEntry == true
        let isPlainCommand = modifiers == .command
        switch key {
        case "q" where modifiers.contains(.command), "w" where modifiers.contains(.command):
            return confirm(.close, name)
        case "d" where modifiers == [.command, .shift] && isIn(KnownApps.mail): return confirm(.send, name)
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
        if isIn(KnownApps.browsers) {
            if keys.key == .named(.f12) { return true }
            if case .character(let key) = keys.key {
                if keys.modifiers.isSuperset(of: [.command, .option]), "ijcku".contains(key) { return true }
                if keys.modifiers == [.command, .shift], "ijck".contains(key) { return true }
            }
        }
        if KnownApps.isEditor(frontApp) {
            if case .named(let key) = keys.key { return [.f1, .f5].contains(key) }
            if case .character(let key) = keys.key {
                if key == "`" || key == "~" || keys.modifiers.contains(.control) { return true }
                return hasCommand && ("jrub".contains(key) || key == "p" && keys.modifiers.contains(.shift))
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
