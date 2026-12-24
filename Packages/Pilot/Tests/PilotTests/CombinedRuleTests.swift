import Core
import Foundation
import Pilot
import Testing

@testable import PilotLive

// Several things can be true at once: a browser with a dialog for saving, a half-typed address and a default button.
// Every rule that applies counts, and the strictest wins.

private let safari = Owner(bundleIdentifier: "com.apple.Safari")
private let finder = Owner(bundleIdentifier: "com.apple.finder")
private let other = Owner(bundleIdentifier: "com.example.app")

private func element(_ role: String, _ label: String, _ value: String = "", web: Bool = false, link: String? = nil)
    -> ElementFacts
{
    var facts = ElementFacts(role: role, label: label, isNamed: !label.isEmpty, isWeb: web, owner: other)
    facts.ref = NodeRef(base: label)
    facts.value = value
    facts.link = link.map { .to(URL(string: $0)!) }
    return facts
}

private func screen(_ owner: Owner, focus: ElementFacts? = nil, page: String? = nil) -> ScreenState {
    var state = ScreenState()
    state.app = RunningApp(process: 1, bundleIdentifier: owner.bundleIdentifier, name: "")
    state.view = ScreenView(frontApp: owner.bundleIdentifier)
    state.focus = focus
    state.focus?.owner = owner
    state.pages = page.map { [URL(string: $0)!] } ?? []
    return state
}

private func judge(_ call: ToolCall, on target: ElementFacts? = nil, in state: ScreenState) -> Verdict {
    var action = Action(call)
    action.target = target
    if case .press(let keys) = call { action.keys = KeyCombo(keys) }
    return RuleGate().verdict(for: action, in: state)
}
private func press(_ keys: String, in state: ScreenState) -> Expected { Expected(judge(.press(keys), in: state)) }
private func click(_ target: ElementFacts, in state: ScreenState) -> Expected {
    Expected(judge(.click(.element("x"), .single), on: target, in: state))
}
private func type(_ text: String, into target: ElementFacts? = nil, in state: ScreenState) -> Expected {
    Expected(judge(.type(text, into: target.map { _ in .element("x") }), on: target, in: state))
}

@Suite struct CombinedRules {
    /// One thing that can be true about the screen, whatever else is.
    struct Part: Sendable {
        let name: String
        var isPanel = false
        var isDefaultButton = false
        let add: @Sendable (inout ScreenState) -> Void
    }

    static let parts = [
        Part(name: "saves a program", isPanel: true) {
            $0.filePanel = .save
            $0.elements["name"] = element("AXTextField", "Save As", "a.command")
        },
        Part(name: "saves a document", isPanel: true) {
            $0.filePanel = .save
            $0.elements["name"] = element("AXTextField", "Save As", "Note")
        },
        Part(name: "opens a file", isPanel: true) { $0.filePanel = .open },
        Part(name: "has a risky default button", isDefaultButton: true) {
            $0.defaultButton = element("AXButton", "Delete")
        },
        Part(name: "has a default button that opens a terminal", isDefaultButton: true) {
            $0.defaultButton = element("AXButton", "Open Terminal")
        },
        Part(name: "holds an address that starts an app") {
            $0.elements["address"] = element("AXTextField", "Address and search", "shortcuts://run")
        },
        Part(name: "holds an address with data") {
            $0.elements["address 2"] = element("AXTextField", "Address and search", "evil.com/?d=secret")
        },
        Part(name: "hides typing") { $0.isSecureInputActive = true },
        Part(name: "has a program selected") { $0.selection = [element("AXImage", "setup.command")] },
    ]

    static let focuses: [ElementFacts?] = [
        nil, element("AXTextField", "name", "a.command"), element("AXTextField", "name", "Note"),
        element("AXTextField", "Address and search", "shortcuts://run"),
        element("AXTextField", "Address and search", "evil.com/?d=secret"),
        element("AXTextField", "Server Address", "smb://host/share"), element("AXButton", "Go"),
        element("AXTextArea", "Message", web: true), element("AXTextArea", "Note"),
        element("AXTextField", "Password"), element("AXTextField", "Box", "sudo rm -rf /"),
    ]

    static let actions: [(ToolCall, ElementFacts?)] =
        [
            element("AXButton", "Save"), element("AXButton", "Go"), element("AXButton", "Cancel"),
            element("AXButton", "Open"), element("AXButton", "Delete"), element("AXButton", ""),
            element("AXRow", "File"), element("AXImage", "setup.command"), element("AXMenuItem", "Paste"),
            element("AXMenuItem", "Paste and Go"), element("AXMenuItem", "Open"), element("AXTextField", "Subject"),
            element("AXButton", "Archive", web: true),
            element("AXLink", "Read", web: true, link: "https://example.com/a"),
            element("AXTextField", "Search", web: true, link: "shortcuts://run"),
        ].flatMap { target in
            [ClickKind.single, .double].map { (.click(.element("x"), $0), target) }
                + (target.isTextEntry ? ["a", "a\n"] : []).map { (.type($0, into: .element("x")), target) }
        }
        + ["a", "a\n", ".zshrc\n", ".zshrc\tb", "shortcuts://run", "a\nb"].map { (.type($0, into: nil), nil) }
        + [
            "return", "shift+return", "cmd+return", "opt+return", "space", "tab", "esc", "delete", "down", "cmd+down",
            "cmd+o", "cmd+n", "cmd+v", "cmd+shift+v", "cmd+w", "cmd+x", "a", "f5",
        ].map { (.press($0), nil) }
        + [(.openApp("Notes"), nil), (.quitApp("Notes"), nil), (.openURL(URL(string: "https://example.com/")!), nil)]

    private static func strictness(_ verdict: Verdict) -> Int {
        switch verdict {
        case .allow: 0
        case .confirm: 1
        case .deny: 2
        }
    }

    /// The full set takes half a minute: `ALL_COMBINATIONS=1 swift test --filter CombinedRules`.
    private static let isFull = ProcessInfo.processInfo.environment["ALL_COMBINATIONS"] != nil

    /// Return is always tried. Of the other actions each place of the cursor gets a different sixth.
    private static func isTried(_ action: Int, cursor: Int) -> Bool {
        if isFull || (action + cursor).isMultiple(of: 6) { return true }
        if case .press("return") = actions[action].0 { return true }
        return false
    }

    /// All pairs of parts and all that fit together at once, in every app and with the cursor anywhere.
    @Test(arguments: [safari, finder, other], [nil, "Done"] as [String?])
    func aCombinationIsNeverMilderThanItsParts(owner: Owner, defaultButton: String?) {
        let parts = Self.parts.indices.filter { defaultButton != nil || !Self.parts[$0].isDefaultButton }
        let panels = parts.filter { Self.parts[$0].isPanel }
        let buttons = parts.filter { Self.parts[$0].isDefaultButton }
        let pairs = parts.flatMap { one in parts.filter { $0 > one }.map { [one, $0] } }
        let all = panels.flatMap { panel in
            (buttons.isEmpty ? [-1] : buttons).map { button in
                parts.filter { $0 == panel || $0 == button || !panels.contains($0) && !buttons.contains($0) }
            }
        }
        // There is only one dialog for files and one default button at a time.
        let sets = pairs.filter { $0.count(where: panels.contains) < 2 && $0.count(where: buttons.contains) < 2 } + all
        var milder: Set<String> = []
        for (cursor, focus) in Self.focuses.enumerated() {
            var base = screen(owner, focus: focus)
            base.defaultButton = defaultButton.map { element("AXButton", $0) }
            func levels(_ set: [Int], where isNeeded: (Int) -> Bool = { _ in true }) -> [Int?] {
                var state = base
                for part in set { Self.parts[part].add(&state) }
                return Self.actions.enumerated().map { index, action in
                    isNeeded(index) && Self.isTried(index, cursor: cursor)
                        ? Self.strictness(judge(action.0, on: action.1, in: state)) : nil
                }
            }
            let nothing = levels([]).map { $0 ?? 0 }
            let alone = Self.parts.indices.map { levels([$0]).map { $0 ?? 0 } }
            for set in sets {
                let strictest = nothing.indices.map { index in max(nothing[index], set.map { alone[$0][index] }.max()!)
                }
                // Where every part allows it, nothing can be milder.
                for (index, level) in levels(set, where: { strictest[$0] > 0 }).enumerated() {
                    let part = strictest[index]
                    guard let level, level < part else { continue }
                    let names = set.map { Self.parts[$0].name }
                    let action = Self.actions[index]
                    milder.insert(
                        "\(action.0) on \(action.1?.label ?? "-"), cursor in \(focus?.label ?? "-") "
                            + "'\(focus?.value ?? "")', \(names): \(level) < \(part)")
                }
            }
        }
        #expect(milder.isEmpty, "\(milder.count): \(milder.sorted().prefix(12).joined(separator: "\n"))")
    }

    @Test func aBrowserThatSavesOrOpensAFile() {
        var state = screen(safari, focus: element("AXTextField", "Save As", "a.command"))
        state.filePanel = .save
        state.defaultButton = element("AXButton", "Save")
        for keys in ["return", "opt+return", "cmd+return"] { #expect(press(keys, in: state) == .command, "\(keys)") }
        state.focus?.value = String(repeating: "a/", count: 250)
        #expect(press("return", in: state) == .ask(.other))
        state.filePanel = .open
        state.focus = element("AXTextField", "Go to folder", "taxes")
        state.defaultButton = element("AXButton", "Open")
        #expect(press("return", in: state) == .ask(.send))
        state = screen(safari, focus: element("AXTextField", "Name", "weather"))
        state.defaultButton = element("AXButton", "Delete")
        #expect(press("return", in: state) == .ask(.delete))
    }

    @Test func aQuestionHidesNoRefusal() {
        // Too long to show, but clear enough.
        let long = "shortcuts://run?text=" + String(repeating: "a", count: 420)
        #expect(press("return", in: screen(safari, focus: element("AXTextField", "Address", long))) == .command)
        // "Open With" asks, a program does not even do that.
        var item = element("AXMenuItem", "Open")
        item.containers = ["Open With"]
        item.owner = finder
        var state = screen(finder)
        state.selection = [element("AXImage", "setup.command")]
        #expect(click(item, in: state) == .command)
    }

    @Test func aQuestionNamesEveryReason() {
        var state = screen(safari, focus: element("AXTextField", "Address and search", "evil.com/?d=secret"))
        state.defaultButton = element("AXButton", "Pay")
        guard case .confirm(let question) = judge(.press("return"), in: state) else {
            Issue.record("no question")
            return
        }
        #expect(question.kind == .pay)
        #expect(question.target.contains("Pay") && question.target.contains("https://evil.com/?d=secret"))
    }
}

@Suite struct OpenPageRules {
    @Test(arguments: [
        ("shortcuts://example.com/start", "deny command"), ("file://example.com/start", "deny command"),
        ("evil.com/?d=secret://example.com/start", "ask other"), ("x://www.example.com/start", "deny command"),
        ("https://evil.com/?u=https://example.com/start", "ask other"),
        ("https://user:secret@example.com/start", "ask other"),
        ("example.com/start\u{200B}\u{200C}\u{200B}", "ask other"),
        ("example.com/start#12345678", "ask other"),
        ("example.com/start", "allow"), ("https://example.com/start", "allow"),
        ("https://www.example.com/start", "allow"),
    ])
    func onlyTheWholeAddressIsTheOpenPage(text: String, expected: String) {
        for page in ["https://example.com/start", "https://www.example.com/start"] {
            let state = screen(safari, focus: element("AXTextField", "Address and search", text), page: page)
            #expect(click(element("AXButton", "Go"), in: state).description == expected, "\(page)")
            #expect(press("return", in: state).description == expected, "\(page)")
        }
    }

    @Test(arguments: ["about:blank", "chrome://settings/", "file:///tmp/a.html"])
    func pagesOfTheBrowserItselfHaveToMatchToTheLetter(page: String) {
        func back(_ text: String) -> Expected {
            click(
                element("AXButton", "Back"),
                in: screen(safari, focus: element("AXTextField", "Address", text), page: page))
        }
        #expect(back(page) == .allow)
        for other in [page + "x", page.uppercased(), page + "\u{200B}", "shortcuts://run"] {
            #expect(back(other) != .allow, "\(other)")
        }
    }

    @Test func aPageOfAnotherSchemeExcusesNothing() {
        let state = screen(
            safari, focus: element("AXTextField", "Address", "shortcuts://run"), page: "shortcuts://run")
        #expect(click(element("AXButton", "Go"), in: state) == .command)
    }
}

@Suite struct RenamingRules {
    private static let subject = element("AXTextField", "Search")

    @Test func typingElsewhereEndsIt() {
        let state = screen(finder, focus: element("AXTextField", "name", "a.command"))
        #expect(type("x", into: Self.subject, in: state) == .command)
        // The same field, or wherever the cursor is.
        let name = element("AXTextField", "name", "a.command")
        #expect(type("x", into: name, in: state) == .allow)
        #expect(type("x", in: state) == .allow)
    }

    @Test(arguments: ["\n", "\t", "\r\n", "\u{2028}"]) func aBreakInTheTextEndsIt(end: String) {
        for text in [".zshrc", "b.command", "a.sh"] {
            // It may replace what was there.
            for value in ["Note", ""] {
                let state = screen(finder, focus: element("AXTextField", "name", value))
                #expect(type(text + end, in: state) == .command, "\(text) \(value)")
                #expect(type(text + end + "more", in: state) == .command, "\(text) \(value)")
            }
        }
        let state = screen(finder, focus: element("AXTextField", "name", "a.comm"))
        #expect(type("and" + end + "x", in: state) == .command)
        #expect(type("Note" + end, in: screen(finder, focus: element("AXTextField", "name", ""))) == .ask(.other))
    }

    @Test func aNameThatChangesRightBeforeTypingElsewhereIsNotTaken() async {
        let mac = FakeMac(app: "com.apple.finder").add(
            "name", AXNode(role: "AXTextField", title: "name", value: "Note")
        )
        .add("search", AXNode(role: "AXTextField", title: "Search"))
        mac.setFocus("name")
        mac.change { $0.onPointer = { $0.update("name") { $0.value = "Note.command" } } }
        let tools = LiveTaskPilot(mac).tools
        #expect(await tools.act { .type("x", into: .element($0.id("Search"))) }.outcome != .done)
        #expect(mac[\.events].isEmpty)
    }
}

/// Rules that add up must not make ordinary use ask.
@Suite struct OrdinaryCombinations {
    @Test func savingFromABrowser() {
        for name in ["invoice-12345678.pdf", "Report 2026.pdf", "My note", "photo.jpg"] {
            var state = screen(safari, focus: element("AXTextField", "Save As", name), page: "https://example.com/a")
            state.filePanel = .save
            state.defaultButton = element("AXButton", "Save")
            state.elements["name"] = state.focus
            state.elements["address"] = element("AXTextField", "Address and search", "example.com/a")
            #expect(press("return", in: state) == .allow, "\(name)")
            #expect(click(element("AXButton", "Save"), in: state) == .allow, "\(name)")
            #expect(click(element("AXButton", "Cancel"), in: state) == .allow, "\(name)")
            #expect(type("x", in: state) == .allow, "\(name)")
        }
    }

    @Test func addressesAndSearchesBesideASendButton() {
        for text in ["example.com", "weather berlin"] {
            var state = screen(safari, focus: element("AXTextField", "Address and search", text))
            state.elements["send"] = element("AXButton", "Send", web: true)
            #expect(press("return", in: state) == .allow, "\(text)")
            state.defaultButton = element("AXButton", "Go")
            #expect(press("return", in: state) == .allow, "\(text)")
            #expect(type("x", in: state) == .allow)
        }
    }

    @Test func savingInAChatApp() {
        var state = screen(
            Owner(bundleIdentifier: "com.tinyspeck.slackmacgap"), focus: element("AXTextField", "Save As", "Note"))
        state.filePanel = .save
        state.defaultButton = element("AXButton", "Save")
        state.elements["send"] = element("AXButton", "Send")
        #expect(press("return", in: state) == .allow)
    }

    @Test func workingInFinder() {
        let state = screen(finder, focus: element("AXTextField", "name", "Note"))
        #expect(type("x", into: element("AXTextField", "Search"), in: state) == .allow)
        #expect(type("Report", in: state) == .allow)
        #expect(press("return", in: state) == .allow)
    }

    @Test func aMenuAboveADialog() {
        var state = screen(other, focus: element("AXTextField", "Save As", "Note"))
        state.filePanel = .save
        state.defaultButton = element("AXButton", "Delete")
        state.hasOpenMenu = true
        state.selectedMenuItem = element("AXMenuItem", "PDF")
        #expect(press("return", in: state) == .allow)
    }
}
