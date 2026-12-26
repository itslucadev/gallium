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
    var trail = AddressTrail.empty

    init(_ call: ToolCall) {
        self.call = call
    }
}

/// The offline rules. They use nothing but code: no setting, model reply or text on the screen can switch them off.
/// They ask before something with consequences. That a step is merely unknown is no reason: the decision model looks at
/// it, and the user is only asked if there is a reason to be careful with the whole request.
/// Who gives the yes depends on the `ConfirmationMode`: the user now, or their order or choice before.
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
        Judge.strictest(Judge(action: action, state: state).objections)
    }

    /// The address this action opens, if the model wrote it.
    func writtenAddress(_ action: Action, in state: ScreenState) -> URL? {
        Judge(action: action, state: state).writtenAddress
    }

    /// Whether a task that was judged risky as a whole needs a yes for this action although the rules allow it.
    /// Looking around, moving about and filling in fields stay free.
    func isHarmlessStep(_ action: Action, in state: ScreenState) -> Bool {
        switch action.call {
        case .look, .ask, .plan, .scroll, .openApp, .type: true
        case .quitApp: onlyCloses(action, in: state)
        case .openURL: onlyOpensPage(action, in: state)
        case .click:
            onlyCloses(action, in: state)
                || action.hit == nil
                    && action.target.map {
                        $0.isTextEntry || !$0.isWeb && Judge.structure.contains($0.role) || $0.role == "AXMenuBarItem"
                            || $0.role == "AXPopUpButton"
                    } == true
        case .press:
            if case .named(let key)? = action.keys?.key {
                ![.return, .space, .delete, .forwardDelete].contains(key) || onlyOpensPage(action, in: state)
            } else {
                onlyCloses(action, in: state)
            }
        }
    }

    /// Whether this just quits an app or closes a window or tab. Nothing is lost by that: what is not saved makes the
    /// app ask, and that answer needs a yes.
    func onlyCloses(_ action: Action, in state: ScreenState) -> Bool {
        Judge(action: action, state: state).onlyCloses
    }

    /// Whether this just opens a web page or searches the web. The address rules have found nothing in the address, and
    /// nobody else can say more about it.
    func onlyOpensPage(_ action: Action, in state: ScreenState) -> Bool {
        Judge(action: action, state: state).onlyOpensPage
    }

    /// Whether Return would only go to the address field.
    func returnOpensAddress(in state: ScreenState) -> Bool {
        Judge(action: Action(.press("return")), state: state).returnOpensAddress
    }

    /// The text without its last Return, if it is one line for the address field. What Return opens depends on what the
    /// field holds by then, so both have to be judged one after the other.
    func addressLine(_ action: Action, in state: ScreenState) -> String? {
        guard case .type(let text, _) = action.call, text.last?.isNewline == true else { return nil }
        let line = String(text.dropLast())
        var state = state
        state.focus = action.target ?? state.focus
        guard !line.isEmpty, !line.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) }),
            Judge(action: action, state: state).returnOpensAddress
        else { return nil }
        return line
    }

    /// Whether the window speaks of buying or paying. "Confirm" and "Submit" do not say what they do. Only a mail app
    /// may speak of money while it sends: there it is what the mails are about.
    func mayCostMoney(_ action: Action, _ kind: Confirmation.Kind, in state: ScreenState) -> Bool {
        let app = action.target?.app ?? state.app?.bundleIdentifier
        if kind == .send, action.target?.isWeb == false, KnownApps.contains(KnownApps.mail, app) { return false }
        // The price may be in the part that was not read or that has to be scrolled to.
        return state.hasMoreElements || state.mayHideMoney
            || state.elements.values.contains { ($0.texts + [$0.value]).contains(where: RiskWords.namesCurrency) }
            || RiskWords.namesCurrency(state.view.windowTitle ?? "")
            || [.buy, .pay].contains(Judge(action: action, state: state).kindOfSurroundings())
    }
}

/// Every rule that applies to an action adds its objections, and the strictest one counts. A rule never answers for
/// another one: it returns what it objects to, and an empty list if that is nothing. What makes a rule not apply is part
/// of that rule.
private struct Judge {
    let action: Action
    let state: ScreenState

    var objections: [Verdict] {
        let own: [Verdict] =
            switch action.call {
            case .look, .ask, .plan, .scroll: []
            case .openApp(let name): open(name)
            case .quitApp(let name): quit(name)
            case .openURL(let url): open(url)
            case .click(_, let kind): click(kind)
            case .type(let text, _): type(text)
            case .press(let keys): press(keys)
            }
        return own + finishRenaming()
    }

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

    /// A refusal, or else one question that names everything the user would agree to.
    static func strictest(_ objections: [Verdict]) -> Verdict {
        if let refusal = objections.first(where: isRefusal) { return refusal }
        let questions = objections.compactMap { if case .confirm(let question) = $0 { question } else { nil } }
        guard let kind = worst(questions.map(\.kind)), let first = questions.first(where: { $0.kind == kind }) else {
            return .allow
        }
        var targets = [first.target]
        for target in questions.map(\.target)
        where !target.isEmpty && !targets.contains(where: { $0 == target || $0.hasPrefix(target + " - ") }) {
            targets.append(target)
        }
        return .confirm(Confirmation(kind: kind, target: targets.joined(separator: "; "), app: first.app))
    }

    private static func isRefusal(_ verdict: Verdict) -> Bool { if case .deny = verdict { true } else { false } }

    private func confirm(_ kind: Confirmation.Kind, _ target: String, app: String? = nil) -> Verdict {
        .confirm(Confirmation(kind: kind, target: ElementReader.clean(target, limit: 1800), app: app ?? frontApp))
    }

    // MARK: Closing

    /// Command lines would end what runs in them, perhaps without asking.
    func quit(_ name: String) -> [Verdict] {
        guard let app = action.app else { return [] }
        let isCommandLine =
            app.traits.contains(.runsCommands) || KnownApps.contains(KnownApps.commandLines, app.bundleIdentifier)
        return isCommandLine ? [confirm(.close, app.names.first ?? name, app: app.bundleIdentifier)] : []
    }

    var onlyCloses: Bool {
        guard objections.isEmpty else { return false }
        switch action.call {
        case .quitApp: return true
        case .click(_, .single):
            // A page can put any name on anything.
            return action.target.map { target in
                target.subrole == "AXCloseButton"
                    || !target.isWeb && !target.isTextEntry && RiskWords.onlyCloses(target.label, app: state.app?.name)
            } == true
        case .press: return isClosing
        default: return false
        }
    }

    /// Exactly the shortcuts for closing a window or tab and for quitting. With more modifiers they do more.
    private var isClosing: Bool {
        guard let keys = action.keys, keys.modifiers == .command, case .character(let key) = keys.key else {
            return false
        }
        return key == "q" || key == "w"
    }

    // MARK: Opening

    var onlyOpensPage: Bool {
        guard objections.isEmpty else { return false }
        switch action.call {
        case .openURL: return true
        case .press: return action.keys?.key == .named(.return) && returnOpensAddress
        // The first half of it: nothing opens before Return.
        case .type: return isInBrowser && (action.target ?? state.focus).map(Self.isAddressField) == true
        default: return false
        }
    }

    /// Whether Return goes to the address field, and not to another field, a menu or the button of a dialog.
    var returnOpensAddress: Bool {
        addressField.map(Self.isAddressField) == true && !state.hasOpenMenu && state.filePanel == nil
            && state.defaultButton == nil
    }

    func open(_ name: String) -> [Verdict] {
        var found: [Verdict] = []
        if let app = action.app {
            found += start(.installed(Owner(bundleIdentifier: app.bundleIdentifier, traits: app.traits)))
        }
        let names = [name] + (action.app?.names ?? [])
        if KnownApps.contains(KnownApps.commandLines, name) || names.contains(where: RiskWords.namesCommandLine) {
            found.append(.deny(.dangerousCommand))
        }
        return found
    }

    private func start(_ app: StartedApp) -> [Verdict] {
        guard case .installed(let app) = app else { return [] }
        var found: [Verdict] = []
        if app.traits.contains(.runsCommands) || KnownApps.contains(KnownApps.commandLines, app.bundleIdentifier) {
            found.append(.deny(.dangerousCommand))
        }
        if KnownApps.contains(KnownApps.secrets, app.bundleIdentifier) { found.append(.deny(.password)) }
        return found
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
    func open(_ url: URL, isLink: Bool = false) -> [Verdict] {
        let scheme = url.scheme?.lowercased()
        // The page's own script, as behind a button, or a draft.
        if isLink, scheme == "javascript" || scheme == "mailto" { return [] }
        // Other schemes start apps, run scripts or read files.
        guard ["http", "https"].contains(scheme), url.host()?.isEmpty == false else {
            return [.deny(.dangerousCommand)]
        }
        // A page could use the user's browser to reach their devices.
        let host = url.host()?.lowercased() ?? ""
        let reachesHome =
            AddressRisk.isAtHome(host) && (isLink || url.query() != nil || !["", "/"].contains(url.path()))
            && (isLink || !action.trail.names(host))
            && !state.pages.contains { $0.host()?.lowercased() == host }
        guard reachesHome || AddressRisk.needsConsent(url) || !isLink && action.trail.needsConsent(url) else {
            return []
        }
        // The host comes first: it says where the address really leads.
        return [confirm(.other, "\(url.host() ?? "") - \(url.absoluteString)")]
    }

    // MARK: Clicking

    func click(_ kind: ClickKind) -> [Verdict] {
        guard let target = action.target else { return forbiddenApp() }
        // What is inside is named more exactly than what is around it.
        return forbiddenApp()
            + [action.hit, target].compactMap(\.self).flatMap { press($0, isDouble: kind == .double) }
    }

    /// Terminals, script editors and launchers in front; windows that take secrets.
    private func forbiddenApp() -> [Verdict] { owners.flatMap { start(.installed($0)) } }

    /// What happens when this element is pressed, by whatever means.
    private func press(_ target: ElementFacts, isDouble: Bool = false) -> [Verdict] {
        let isCloseButton = target.subrole == "AXCloseButton"
        let name =
            isCloseButton ? Words.closeButton : target.label.isEmpty ? Words.unnamed : target.label
        var found = startsCode(target, opens: isDouble) + giveName(target) + link(target)
        if mayOpenAddress(target) {
            found += unopenedAddresses.flatMap(enterAddress) + (isInFileName ? enterAddressField() : [])
        }
        if isCloseButton { return found }
        // The other rules are about controls. This only puts the cursor there.
        if target.isTextEntry { return found }

        let texts = target.texts.filter { !$0.isEmpty }
        if texts.contains(where: RiskWords.isPaste) { found += paste() }
        // "Paste and go" also opens what nobody has seen yet.
        if texts.contains(where: RiskWords.isPasteAndGo) { found.append(confirm(.other, name, app: target.app)) }
        found += openInBrowser(target, isDouble: isDouble)
        if KnownApps.contains(KnownApps.settings, target.app ?? frontApp), changesProtection(target) {
            found.append(confirm(.other, name, app: target.app))
        }
        if let kind = kind(of: target, texts) { found.append(confirm(kind, name, app: target.app)) }
        return found
    }

    /// What the name says, or that it says too little.
    private func kind(of target: ElementFacts, _ texts: [String]) -> Confirmation.Kind? {
        if texts.contains(where: FoldedText.hasForeignLetters) { return .other }
        if leadsToAnotherPage(target) { return nil }
        let isStructure = !target.isWeb && Self.structure.contains(target.role)
        // In Mail it only opens a draft.
        let isReply =
            !target.isWeb && KnownApps.contains(KnownApps.mail, target.app ?? frontApp)
            && RiskWords.startsReply(target.label)
        // A long row is content, such as a line of a list of mails.
        if !isStructure || target.label.split(separator: " ").count <= 4,
            let kind = Self.worst(
                texts.compactMap { RiskWords.kindBeyondClosing(in: $0, app: target.isWeb ? nil : state.app?.name) }
                    .filter { !(isReply && $0 == .send) && !($0 == .other && isCookieBanner(target)) })
        {
            return kind
        }
        if target.role == "AXButton", texts.contains(where: RiskWords.isPrice) { return .buy }
        if isStructure || !target.isWeb && target.role == "AXStaticText" { return nil }
        // A button with a picture only, next to a price, may be the one that buys.
        if !target.isNamed { return kindOfSurroundings().flatMap { [.buy, .pay].contains($0) ? $0 : nil } }
        if RiskWords.isGenericConsent(target.label) { return kindOfSurroundings() }
        return target.isWeb && RiskWords.signsUp(target.label) && agreesToTerms ? .other : nil
    }

    /// A headline may hold any word. What a link to another page does is up to its address, which has rules of its own.
    /// A short name such as "Delete" may still be a button in disguise.
    private func leadsToAnotherPage(_ target: ElementFacts) -> Bool {
        guard target.isWeb, target.role == "AXLink", case .to(let url)? = target.link,
            ["http", "https"].contains(url.scheme?.lowercased()),
            url.fragment() == nil
        else { return false }
        let words = target.label.split(separator: " ").map(String.init)
        let count = words.count
        // "Delete my account and all data", "Konto und alle Daten löschen".
        let orders = [words.first, count <= 6 ? words.last : nil].compactMap(\.self).compactMap(RiskWords.kind)
        guard !orders.contains(where: { $0 != .buy && $0 != .pay }),
            !RiskWords.concernsTheUser(target.label) || RiskWords.kind(in: target.label) == nil
        else { return false }
        // The button that buys has a long name by law in Germany: "Jetzt zahlungspflichtig bestellen".
        guard count > (RiskWords.namesMoney(target.label) ? 6 : 3) else { return false }
        return !state.pages.contains { AddressTrail.plain($0.absoluteString) == AddressTrail.plain(url.absoluteString) }
    }

    /// "Accept all" where a page asks about cookies.
    private func isCookieBanner(_ target: ElementFacts) -> Bool {
        isInBrowser && target.isWeb && RiskWords.acceptsCookies(target.label)
            && state.elements.values.contains { $0.isWeb && $0.texts.contains { $0.lowercased().contains("cookie") } }
    }

    private func link(_ target: ElementFacts) -> [Verdict] {
        switch target.link ?? (target.role == "AXLink" ? .unreadable : nil) {
        case nil: []
        case .to(let url): open(url, isLink: true)
        case .unreadable: []
        }
    }

    /// A browser gives the chosen file to the page, or asks whether another app may open something.
    private func openInBrowser(_ target: ElementFacts, isDouble: Bool) -> [Verdict] {
        guard isInBrowser, !target.isWeb else { return [] }
        let isOpen = target.role == "AXButton" && RiskWords.isOpen(target.label)
        if state.filePanel == .open, isOpen || isDouble { return [confirm(.send, target.label, app: target.app)] }
        return isOpen ? [confirm(.other, target.label, app: target.app)] : []
    }

    /// The field of a browser that opens addresses, if it has the cursor.
    private var addressField: ElementFacts? {
        isInBrowser ? state.focus.flatMap { $0.isLine ? $0 : nil } : nil
    }

    /// In a dialog for files the cursor is in a name.
    private var isInFileName: Bool { state.filePanel != nil && addressField.map(Self.isAddressField) == false }

    /// What Return in the address field opens. A file name is not opened: its numbers and words go nowhere.
    private func enterAddressField() -> [Verdict] {
        let found = addressField.map { enterAddress($0.value) } ?? []
        return isInFileName ? found.filter(Self.isRefusal) : found
    }

    private static func isAddressField(_ field: ElementFacts) -> Bool {
        field.isLine && field.texts.contains(where: RiskWords.namesAddressField)
    }

    /// What the address fields hold, unless it is just the address of the page that is open.
    private var unopenedAddresses: [String] {
        guard isInBrowser else { return [] }
        // The cursor may have moved on to the button.
        let others = state.elements.values.filter(Self.isAddressField)
        return ([isInFileName ? nil : addressField].compactMap(\.self) + others).map(\.value).filter {
            !$0.isEmpty && !isOpenPage($0)
        }
    }

    /// Pages of the browser itself and files it shows. Opening what is open already changes nothing.
    private static let pageSchemes: Set = ["about", "file", "chrome", "edge", "brave", "vivaldi", "opera"]

    /// Whether the text is the whole address of an open page, and nothing else. Pages that are no websites have to match
    /// to the letter.
    private func isOpenPage(_ text: String) -> Bool {
        let isShown = state.pages.contains {
            Self.pageSchemes.contains($0.scheme ?? "") && $0.absoluteString == text
        }
        if isShown { return true }
        guard !state.pages.isEmpty, !FoldedText.hasInvisible(text), case .url(let url) = TypedAddress(text) else {
            return false
        }
        return state.pages.contains { AddressTrail.shown($0).contains(AddressTrail.plain(url.absoluteString)) }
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
    private func startsCode(_ target: ElementFacts, opens: Bool) -> [Verdict] {
        var found = target.opensApp.map(start) ?? []
        if startsCodeInEditor(target, opens: opens) { found.append(.deny(.dangerousCommand)) }
        // A page may write about terminals; a control of an app that names one opens it. Many apps are web pages, too.
        let isPage =
            target.isWeb
            && (isInBrowser || !["AXButton", "AXMenuItem", "AXMenuBarItem", "AXTab"].contains(target.role))
        if !isPage, !isInEditor, target.role != "AXStaticText" || opens, !target.isTextEntry,
            target.texts.contains(where: { $0.count < 60 && RiskWords.namesCommandLine($0) })
        {
            found.append(.deny(.dangerousCommand))
        }

        let question = confirm(.other, target.label.isEmpty ? Words.unnamed : target.label, app: target.app)
        let isInFinder = KnownApps.contains([KnownApps.finder], target.app ?? frontApp)
        // Lists of downloads open a file with one click.
        if opens || !target.isWeb && ["AXButton", "AXLink", "AXMenuItem", "AXDockItem"].contains(target.role) {
            // The name of an app ends in ".app", too, but the app itself is known.
            if target.file == .program || target.opensApp == nil && target.texts.contains(where: FileKind.isProgram) {
                found.append(.deny(.dangerousCommand))
            }
            if target.opensApp == .unknown || target.file == .unclear { found.append(question) }
        }
        // The name alone proves nothing: Finder hides endings, and an alias can have any name.
        if opens, isInFinder, target.file == nil, target.opensApp == nil,
            !ElementFacts.pressableRoles.contains(target.role)
        {
            found.append(question)
        }
        // "Open With", "Services" and "Recent Items" hand over to another app, and only its name is known.
        if target.role == "AXMenuItem", target.containers.contains(where: RiskWords.startsOtherApps) {
            found.append(question)
        }
        // "Open" in a menu of Finder starts the selected file or app.
        if isInFinder, !target.isWeb, ElementFacts.pressableRoles.contains(target.role), !target.isTextEntry,
            RiskWords.isOpen(target.label)
        {
            found += openSelection()
        }
        return found
    }

    /// Whether this may weaken the protection of the Mac or of the user's data. Other settings are easily set back.
    private func changesProtection(_ target: ElementFacts) -> Bool {
        // The page is not always named; what is unknown counts as protection.
        (!RiskWords.isHarmlessPane(state.view.windowTitle ?? "")
            || (target.texts + target.containers).contains(where: RiskWords.namesProtection))
            && [
                "AXButton", "AXCheckBox", "AXSwitch", "AXToggle", "AXRadioButton", "AXPopUpButton", "AXMenuItem",
                "AXSlider",
            ]
            .contains(target.role)
    }

    /// Risk words in the texts around a control that only says "OK". Other buttons do not count: they do their own.
    func kindOfSurroundings() -> Confirmation.Kind? {
        let texts = state.elements.values.filter { ["AXStaticText", "AXHeading", "AXImage"].contains($0.role) }
            .flatMap(\.texts)
        let kinds = (texts + [state.view.windowTitle ?? ""]).compactMap(RiskWords.kind)
        // A page is full of "Sign out" and "Agree" that have nothing to do with the button. A dialog is not.
        guard action.target?.isWeb == true || state.focus?.isWeb == true else { return Self.worst(kinds) }
        return Self.worst(kinds.filter { $0 != .close && $0 != .other })
            ?? (texts.contains(where: RiskWords.asksForAccess) || agreesToTerms ? .other : nil)
    }

    /// Whether the page says that going on agrees to something. A box beside the button may be ticked already.
    private var agreesToTerms: Bool {
        state.hasTermsNearby
            || state.elements.values.contains {
                $0.isWeb && ["AXStaticText", "AXHeading", "AXCheckBox"].contains($0.role)
                    && $0.texts.contains(where: RiskWords.agreesToTerms)
            }
    }

    private static func worst(_ kinds: [Confirmation.Kind]) -> Confirmation.Kind? {
        [.pay, .buy, .delete, .send, .close, .other].first(where: kinds.contains)
    }

    // MARK: Typing

    func type(_ text: String) -> [Verdict] {
        let field = action.target ?? state.focus
        // The cursor goes there first, if need be with a click.
        var found = forbiddenApp() + forbiddenField(field, typing: text) + (action.target.map { press($0) } ?? [])
        if ShellRisk.isDangerous(text) || ShellRisk.isDangerous(action.typedBefore + text.prefix(1000)) {
            found.append(.deny(.dangerousCommand))
        }
        let whole = (field?.value ?? "") + text
        if isInBrowser || field?.isWeb != false,
            [text, whole].contains(where: { text in
                let start = text.lowercased().filter { !$0.isWhitespace }
                return ["javascript:", "data:", "vbscript:", "file:"].contains(where: start.hasPrefix)
            })
        {
            found.append(.deny(.dangerousCommand))
        }
        if let field {
            // Judged again when it is opened; here it only must not lie ready for a click on a suggestion.
            if field.ref == addressField?.ref, field.isTextEntry, !field.isWeb, isInBrowser {
                found += [text, whole].flatMap(enterAddress).filter(Self.isRefusal)
            }
            // An early warning. The name itself is judged when it takes effect.
            if state.filePanel == .save || isIn([KnownApps.finder]), isName(field), Self.isProgram(whole) {
                found.append(.deny(.dangerousCommand))
            }
        }
        found += pressKeys(in: text, typedInto: field)
        // Letters move to another item of an open menu, and what follows presses it.
        if state.hasOpenMenu, text.contains(where: \.isWhitespace) { found.append(confirm(.other, text)) }

        let name = field.map { $0.label.isEmpty ? Words.unnamed : $0.label } ?? Words.unknownField
        // In a field for one line it takes effect with everything that is there.
        let question = "\(name): \(Self.shortened(field?.isLine == true ? whole : text))"
        // What Return and Tab do was judged with the keys. Other control characters are commands.
        if isIn(KnownApps.chats), text.unicodeScalars.contains(where: Self.isBreak) {
            found.append(confirm(.send, question))
        }
        if text.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control && !Self.isBreak($0) && $0 != "\t"
        }) {
            found.append(confirm(.other, question))
        }
        // Without a text field, letters are shortcuts, which delete or send in some apps. And if typing is hidden,
        // another window, perhaps a system dialog for a password, may be the one that gets the keys.
        if state.isSecureInputActive || field?.isTextEntry != true && lettersAct {
            found.append(confirm(.other, question))
        }
        if let field, field.isTextEntry {
            if field.texts.contains(where: RiskWords.namesPaymentData) { found.append(confirm(.pay, name)) }
            if field.selectionLength > Self.bigSelection { found.append(confirm(.delete, name)) }
        }
        return found
    }

    /// Mail apps, chats and web pages act on single letters: "#" deletes a mail.
    private var lettersAct: Bool { isInBrowser || isIn(KnownApps.mail) || isIn(KnownApps.chats) }

    private static func isBreak(_ scalar: Unicode.Scalar) -> Bool { CharacterSet.newlines.contains(scalar) }

    /// Line breaks and tabs in a text are the keys Return and Tab, with everything these do. The first of them takes the
    /// field as it is by then.
    private func pressKeys(in text: String, typedInto field: ElementFacts?) -> [Verdict] {
        let keys = [
            text.unicodeScalars.contains(where: Self.isBreak) ? "return" : nil, text.contains("\t") ? "tab" : nil,
        ].compactMap(\.self)
        guard let field, field.isTextEntry else {
            // Outside a text field, Space presses, too.
            let pressing = (keys.contains("return") ? ["return"] : []) + (text.contains(" ") ? ["space"] : [])
            return pressing.flatMap { keys in
                var action = Action(.press(keys))
                action.keys = KeyCombo(keys)
                return Judge(action: action, state: state).objections
            }
        }
        guard !keys.isEmpty else { return [] }
        let typed = String(
            String.UnicodeScalarView(text.unicodeScalars.prefix { !Self.isBreak($0) && $0 != "\t" }))
        // The text may be added or replace what is selected.
        let values = field.isLine ? [field.value + typed, typed] : [field.value]
        return keys.flatMap { keys in
            var action = Action(.press(keys))
            action.keys = KeyCombo(keys)
            action.trail = self.action.trail
            return values.flatMap { value in
                var state = state
                state.focus = field
                state.focus?.value = value
                // The same field, as it was before.
                for (id, facts) in state.elements where facts.ref != nil && facts.ref == field.ref {
                    state.elements[id]?.value = value
                }
                return Judge(action: action, state: state).objections
            }
        }
    }

    /// Long texts keep their beginning and their end.
    private static func shortened(_ text: String) -> String {
        text.count <= 1500 ? text : "\(text.prefix(1000)) … \(text.suffix(400))"
    }

    /// More selected characters than this are lost only after a yes.
    private static let bigSelection = 2000

    /// Password fields and command lines inside other apps.
    private func forbiddenField(_ field: ElementFacts?, typing text: String = "") -> [Verdict] {
        var found: [Verdict] = []
        if let field {
            if field.isSecret { found.append(.deny(.password)) }
            if isCommandLine(field) || isInEditor && isPalette(field, typing: text) {
                found.append(.deny(.dangerousCommand))
            }
        }
        // Something hides typing, and it is not clear that it is something else.
        if state.isSecureInputActive, field?.isTextEntry != true { found.append(.deny(.password)) }
        // Editors do not always say that the cursor is in their terminal.
        if isInEditor, field?.isTextEntry != true || field?.isNamed != true {
            found.append(.deny(.dangerousCommand))
        }
        return found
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

    /// Finder takes a new name as soon as the cursor leaves it, whatever does that.
    private func finishRenaming() -> [Verdict] {
        guard frontApp?.lowercased() == KnownApps.finder, let field = state.focus, isName(field),
            Self.isProgram(field.value), !keepsEditing(field)
        else { return [] }
        return [.deny(.dangerousCommand)]
    }

    /// Whether the cursor stays in the field that has it now.
    private func keepsEditing(_ field: ElementFacts) -> Bool {
        let isSameField = action.target?.ref != nil && action.target?.ref == field.ref
        switch action.call {
        case .look, .ask, .plan, .scroll: return true
        // Line breaks and tabs in the text are judged as keys.
        case .type(_, let target): return target == nil || isSameField
        case .click: return isSameField
        case .openApp, .openURL, .quitApp: return false
        case .press:
            // Unknown keys are not pressed.
            guard let keys = action.keys else { return true }
            switch keys.key {
            case .named(let key):
                let editing: [KeyCombo.Named] = [
                    .escape, .left, .right, .up, .down, .home, .end, .delete, .forwardDelete, .space,
                ]
                return editing.contains(key) && (!keys.modifiers.contains(.command) || key != .down && key != .up)
            case .character(let key):
                return keys.modifiers.isSubset(of: .shift) || keys.modifiers == .command && "acvxz".contains(key)
            }
        }
    }

    /// Judges the name that a button gives to a file.
    private func giveName(_ target: ElementFacts) -> [Verdict] {
        guard target.role == "AXButton", !target.isWeb, !RiskWords.isCancel(target.label) else { return [] }
        let isFinder =
            KnownApps.contains([KnownApps.finder], target.app ?? frontApp) || frontApp?.lowercased() == KnownApps.finder
        var found = state.filePanel == .save ? saveName() : []
        // "Use .command" after a file got another ending.
        if state.filePanel == .save || isFinder,
            target.label.split(separator: " ").contains(where: { word in
                FileKind.isProgram(name: word.trimmingCharacters(in: .alphanumerics.union(["."]).inverted))
            })
        {
            found.append(.deny(.dangerousCommand))
        }
        let names = nameFields.map(\.value)
        if isFinder, let server = names.first(where: { $0.contains("://") }) { found.append(confirm(.other, server)) }
        // Perhaps a dialog for a file that does not say so. Editors show files with such names and do not run them.
        if RiskWords.isSave(target.label), !isInEditor,
            let name = names.first(where: { Self.isProgram($0) && !$0.contains("://") && !$0.contains("@") })
        {
            found.append(confirm(.other, "\(target.label): \(name)", app: target.app))
        }
        return found
    }

    /// Fields that may hold the name of a file. The address field of a browser has rules of its own.
    private var nameFields: [ElementFacts] {
        [state.focus].compactMap(\.self).filter(isName)
            + state.elements.values.filter { isName($0) && !(isInBrowser && Self.isAddressField($0)) }
    }

    private func saveName() -> [Verdict] {
        let names = nameFields.map(\.value)
        var found: [Verdict] = names.contains(where: Self.isProgram) ? [.deny(.dangerousCommand)] : []
        // The end of a long name was not read, and it is what counts.
        if let long = names.first(where: { $0.count >= ElementFacts.maxValue }) { found.append(confirm(.other, long)) }
        return found
    }

    private func paste() -> [Verdict] {
        forbiddenField(state.focus)
    }

    // MARK: Keys

    func press(_ text: String) -> [Verdict] {
        guard let keys = action.keys else { return forbiddenApp() + [confirm(.other, text)] }
        var found = forbiddenApp()
        if opensCommandLine(keys) { found.append(.deny(.dangerousCommand)) }
        let title = state.shortcuts[keys]
        let name = title.map { "\(keys.symbols) (\($0))" } ?? keys.symbols
        if let title {
            if RiskWords.namesCommandLine(title) { found.append(.deny(.dangerousCommand)) }
            if !RiskWords.isPaste(title), let kind = RiskWords.kindBeyondClosing(in: title, app: state.app?.name) {
                found.append(confirm(kind, name))
            }
        }
        switch keys.key {
        case .named(let key): found += press(key, keys.modifiers, name: name)
        case .character(let key): found += press(key, keys.modifiers, name: name, isKnown: title != nil)
        }
        return found
    }

    private func press(_ key: KeyCombo.Named, _ modifiers: KeyCombo.Modifiers, name: String) -> [Verdict] {
        let isInText = state.focus?.isTextEntry == true
        switch key {
        case .return, .space:
            var found = key == .return || !isInText ? forbiddenField(state.focus) : []
            // In the address field it opens the address in another tab or window.
            let isAddress = key == .return && !state.hasOpenMenu && addressField != nil
            if key == .return, !modifiers.isSubset(of: .shift), !isAddress { found.append(confirm(.send, name)) }
            // A space in a text is just that.
            if key == .return || !isInText || state.hasOpenMenu { found += activate(key, name: name) }
            return found
        case .delete, .forwardDelete:
            let isSmall = (state.focus?.selectionLength ?? 0) <= Self.bigSelection
            return isInText && isSmall && !modifiers.contains([.command, .shift]) ? [] : [confirm(.delete, name)]
        case .escape:
            return modifiers.isEmpty ? [] : [confirm(.close, name)]
        case .up, .down, .left, .right, .home, .end, .pageUp, .pageDown, .tab:
            var found: [Verdict] = []
            if key == .down, modifiers.contains(.command), isIn([KnownApps.finder]) { found += openSelection() }
            return found
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12:
            return []
        }
    }

    /// Return and Space press something. Finds out what.
    private func activate(_ key: KeyCombo.Named, name: String) -> [Verdict] {
        guard state.hasOpenMenu else { return activateWindow(key, name: name) }
        // The menu gets the key. Should it have closed, at least nothing forbidden may happen below it.
        return (state.selectedMenuItem.map { press($0, isDouble: true) } ?? [confirm(.other, name)])
            + activateWindow(key, name: name).filter(Self.isRefusal)
    }

    private func activateWindow(_ key: KeyCombo.Named, name: String) -> [Verdict] {
        var found: [Verdict] = []
        if key == .return {
            if state.filePanel == .save { found += saveName() }
            if let button = state.defaultButton {
                found += press(button)
            }
            if addressField != nil { found += enterAddressField() }
            if isInBrowser, state.filePanel == .open, !found.contains(where: { $0 != .allow }) {
                found.append(confirm(.send, name))
            }
        }
        // In a chat it may send although the app does not say where the cursor is.
        let isInMessages = key == .return && state.filePanel == nil && isIn(KnownApps.chats)
        guard let focus = state.focus else { return found + (isInMessages ? [confirm(.send, name)] : []) }
        if ElementFacts.pressableRoles.contains(focus.role) {
            found += press(focus, isDouble: true)
        } else if isInMessages, !focus.isTextEntry {
            found.append(confirm(.send, name))
        }
        let field = "\(name) - \(focus.label.isEmpty ? Words.unnamed : focus.label)"
        if key == .return, focus.isTextEntry, addressField == nil {
            let isSearch =
                focus.subrole == "AXSearchField" || focus.role == "AXSearchField"
                || RiskWords.namesSearch(focus.label)
            found += submit(focus, isSearch: isSearch, question: field)
        }
        return found
    }

    /// Return in a text field that opens no addresses.
    private func submit(_ field: ElementFacts, isSearch: Bool, question: String) -> [Verdict] {
        var found: [Verdict] = []
        // A dialog for files lies above the messages.
        if state.filePanel == nil, isIn(KnownApps.chats) { found.append(confirm(.send, question)) }
        if isSearch { return found }
        // On a web page Return sends the form, or the message.
        if field.isWeb { found.append(confirm(.send, question)) }
        // An unknown chat app sends with Return.
        if state.filePanel == nil,
            state.elements.values.contains(where: {
                ElementFacts.pressableRoles.contains($0.role) && RiskWords.isSend($0.label)
            })
        {
            found.append(confirm(.send, question))
        }
        guard field.isLine else { return found }
        // A box that runs what it holds, however it got there.
        if ShellRisk.isDangerous(field.value) { found.append(.deny(.dangerousCommand)) }
        // The address of a server.
        if isIn([KnownApps.finder]), field.value.contains("://") { found.append(confirm(.other, field.value)) }
        return found
    }

    /// The address field of a browser takes more than web addresses: `shortcuts://` would start a shortcut.
    private func enterAddress(_ text: String) -> [Verdict] {
        // Long enough to carry content of the screen away.
        var found = text.count > 400 ? [confirm(.other, text)] : []
        switch TypedAddress(text) {
        case .words: break
        case .url(let url):
            found += open(url)
            // Nobody sees them, but the site gets them.
            if FoldedText.hasInvisible(text) { found.append(confirm(.other, text)) }
        case .unclear: found.append(confirm(.other, text))
        case .otherScheme: found.append(.deny(.dangerousCommand))
        }
        return found
    }

    private func openSelection() -> [Verdict] {
        guard !state.selection.isEmpty else { return [.deny(.dangerousCommand)] }
        return state.selection.flatMap { startsCode($0, opens: true) }
            + (state.mayHideSelection ? [confirm(.other, Words.unnamed)] : [])
    }

    private func press(_ key: Character, _ modifiers: KeyCombo.Modifiers, name: String, isKnown: Bool) -> [Verdict] {
        if modifiers.isSubset(of: .shift) { return type(String(key)) }
        let isInText = state.focus?.isTextEntry == true
        let hasCommand = modifiers.contains(.command)
        var found: [Verdict] = []
        var isKnown = isKnown
        if isClosing { return found }
        if hasCommand, key == "q" || key == "w" { found.append(confirm(.close, name)) }
        if key == "d", modifiers == [.command, .shift], isIn(KnownApps.mail) { found.append(confirm(.send, name)) }
        if key == "v", hasCommand {
            found += forbiddenField(state.focus)
            // "Paste and go" in some browsers.
            if modifiers.contains(.shift) && addressField != nil { found.append(confirm(.other, name)) }
            isKnown = true
        }
        if key == "x", modifiers == .command {
            let isSmall = (state.focus?.selectionLength ?? .max) <= Self.bigSelection
            if isInText, !isSmall { found.append(confirm(.delete, name)) }
            isKnown = true
        }
        if key == "o", modifiers == .command, isIn([KnownApps.finder]) { found += openSelection() }
        let isHarmless =
            modifiers == .command && "abcfgilmnoprstuz,+-=0123456789[]`h".contains(key)
            || modifiers == [.command, .shift] && "ntzgs[]+=".contains(key)
        // Elsewhere an unknown shortcut is an ordinary command, and the menus name those that are not.
        let mayAct = isIn(KnownApps.mail) || isIn(KnownApps.chats)
        return found.isEmpty && !isKnown && !isHarmless && mayAct ? [confirm(.other, name)] : found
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
    static var handOver: String { String(localized: "login.handOver", bundle: .module) }
}

extension Bundle {
    static var pilotLive: Bundle { .module }
}
