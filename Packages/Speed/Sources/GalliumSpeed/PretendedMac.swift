import Core
import CoreGraphics
import Foundation
import Pilot
import Synchronization

@testable import PilotLive

/// A mail window on a Mac that exists only in memory, behind the real pilot with its real waiting times and its real
/// safety gate. Reading takes as long as on a real Mac.
final class PretendedMac: Sendable {
    /// Not Safari, so that a guess shows.
    static let defaults: [AppKind: String] = [.browser: "org.mozilla.firefox", .mail: "com.apple.mail"]
    static let apps = [
        "Safari": "com.apple.Safari", "Firefox": "org.mozilla.firefox", "Mail": "com.apple.mail",
        "Notizen": "com.apple.Notes",
        "Kalender": "com.apple.iCal", "Musik": "com.apple.Music", "Finder": "com.apple.finder",
        "Nachrichten": "com.apple.MobileSMS", "Slack": "com.tinyspeck.slackmacgap", "Spotify": "com.spotify.client",
    ]
    private static let buttons = [
        "Archivieren", "Reload", "Senden", "Als gelesen markieren", "Neue Mail", "Antworten", "Weiterleiten", "Suchen",
    ]
    private static let field = "Postfach durchsuchen"
    private static let mails = [
        "Robin: Protokoll vom Dienstag", "Kim: Angebot für die Küche", "Bahn: Ihre Reise nach Hamburg",
        "Sascha: Bilder vom Wochenende", "Stadtwerke: Neue Abschlagszahlung",
    ]

    let mac = FakeMac(app: "com.apple.mail")
    let pointer = TimedPointer()
    private let done = Mutex<[(deed: Deed, at: ContinuousClock.Instant)]>([])

    init() {
        for label in Self.buttons { mac.add(NodeRef(base: label), AXNode(role: "AXButton", title: label)) }
        for label in Self.mails { mac.add(NodeRef(base: label), AXNode(role: "AXButton", title: label)) }
        mac.add(NodeRef(base: Self.field), AXNode(role: "AXTextField", title: Self.field))
        // As many texts as a usual window has.
        for number in 1...90 {
            let frame = CGRect(x: 300 + number % 6 * 110, y: 40 + number / 6 * 40, width: 100, height: 30)
            let text = AXNode(role: "AXStaticText", value: "Zeile \(number) der Mail", frame: frame)
            mac.add(NodeRef(base: "line\(number)"), text)
        }
        mac.update("window") { $0.title = "Protokoll vom Dienstag" }
        mac.change { state in
            state.apps[0].name = "Mail"
            state.installed = Self.apps.map { InstalledApp($0.key, $0.value) }
            state.defaults = Self.defaults
            state.defaultBrowser = RunningApp(process: 90, bundleIdentifier: "org.mozilla.firefox", name: "Firefox")
            state.onPress = { [weak self] mac, ref in
                self?.note(Self.deed(ref))
                Self.react(mac, to: ref)
            }
            state.onEvent = { [weak self] mac, event in
                switch event {
                case .scroll:
                    self?.note(.scroll)
                    mac.update("line1") { $0.value += "." }
                case .key(let code, let modifiers):
                    self?.note(.key("\(modifiers.rawValue):\(code)"))
                    mac.change { $0.shade = $0.shade &- 20 }
                    Self.react(mac, toKey: code, modifiers.contains(.command))
                case .text(let text):
                    self?.note(.text(text))
                    let focus = mac.node(FakeMac.root(mac[\.front]))?.focusedElement
                    mac.update(focus ?? "note") { $0.value += text }
                case .click(_, let point, _):
                    // Only fields are clicked with the mouse.
                    guard mac.element(at: point) == NodeRef(base: Self.field) else { break }
                    self?.note(.click(Self.field))
                    mac.setFocus(NodeRef(base: Self.field))
                case .movePointer: break
                }
            }
        }
    }

    /// What the window shows after a click, so that everybody can see that it worked.
    private static func react(_ mac: FakeMac, to ref: NodeRef) {
        mac.change { $0.shade = $0.shade &- 20 }
        let robin = NodeRef(base: mails[0])
        switch ref.base as? String {
        case "Archivieren":
            mac.change { $0.nodes["window"]?.children.removeAll { $0 == robin } }
            mac.update("window") { $0.title = "Angebot für die Küche" }
            mac.update("line1") { $0.value = "1 Mail archiviert" }
        case "Reload": mac.update("line1") { $0.value = "Gerade neu geladen" }
        case "Als gelesen markieren": mac.update("line1") { $0.value = "Als gelesen markiert" }
        case "Neue Notiz": addNote(mac)
        case "Nächste Woche": mac.update("week") { $0.value = "Woche 1, Januar" }
        case let name?: mac.update("line1") { $0.value = "\(name) ist offen" }
        case nil: break
        }
    }

    private static func react(_ mac: FakeMac, toKey code: CGKeyCode, _ isCommand: Bool) {
        switch mac[\.apps].first(where: { $0.process == mac[\.front] })?.bundleIdentifier {
        case "com.apple.Notes" where isCommand && code == FakeMac.code("n"): addNote(mac)
        case "com.apple.iCal" where code == 124: mac.update("week") { $0.value = "Woche 1, Januar" }
        default: break
        }
    }

    private static func addNote(_ mac: FakeMac) {
        let window = mac.node(FakeMac.root(mac[\.front]))?.focusedWindow ?? "window"
        mac.change { state in
            state.nodes[window]?.children.removeAll { $0 == "note" }
            state.stack.removeAll { $0 == "note" }
        }
        let frame = CGRect(x: 300, y: 80, width: 600, height: 600)
        mac.add("note", AXNode(role: "AXTextArea", details: "Notiz", frame: frame), to: window)
        mac.setFocus("note")
    }

    /// What an app shows when it is opened for the first time.
    fileprivate static func fill(_ window: NodeRef, _ app: String, _ mac: FakeMac) {
        func add(_ role: String, _ names: [String], x: CGFloat) {
            for (index, name) in names.enumerated() {
                let frame = CGRect(x: x, y: CGFloat(80 + index * 40), width: 200, height: 30)
                mac.add(NodeRef(base: name), AXNode(role: role, title: name, frame: frame), to: window)
            }
        }
        switch app {
        case "com.apple.Notes": add("AXButton", ["Neue Notiz", "Ideen", "Rezepte"], x: 20)
        case "com.apple.iCal":
            add("AXButton", ["Heute", "Nächste Woche", "Vorherige Woche"], x: 20)
            let frame = CGRect(x: 300, y: 80, width: 300, height: 30)
            mac.add("week", AXNode(role: "AXStaticText", value: "Woche 52, Dezember", frame: frame), to: window)
        default: break
        }
    }

    /// Whether this can be read anywhere, also in a window behind others.
    func shows(_ text: String) -> Bool {
        mac[\.nodes].values.contains { $0.title.contains(text) || $0.value.contains(text) }
    }

    private static func deed(_ ref: NodeRef) -> Deed {
        let name = ref.base as? String ?? "something"
        return .click(mails.contains(name) ? String(name.prefix { $0 != ":" }) : name)
    }

    var deeds: [(deed: Deed, at: ContinuousClock.Instant)] { done.withLock { $0 } }

    private func note(_ deed: Deed) {
        done.withLock { done in
            // One movement of the wheel is several events.
            // Text arrives in pieces.
            if case .text(let new) = deed, case .text(let text)? = done.last?.deed {
                done[done.count - 1].deed = .text(text + new)
                return
            }
            if deed == .scroll, let last = done.last, last.deed == .scroll, .now - last.at < .milliseconds(200) {
                return
            }
            done.append((deed, .now))
        }
    }

    func pilot(_ contact: any UserContact, judge: RiskJudge?) -> LiveTaskPilot {
        LiveTaskPilot(
            access: SlowAccess(mac: mac), capture: SlowCapture(mac: mac), input: mac, userInput: mac,
            ownMark: FakeMac.mark, apps: WatchedApps(mac: mac) { [weak self] in self?.note($0) }, pointer: pointer,
            contact: contact, judge: judge, ownApp: FakeMac.ownApp)
    }
}

extension FakeMac {
    /// The pretended keyboard has the ASCII code as the code of every key.
    static func code(_ character: Character) -> CGKeyCode { CGKeyCode(character.asciiValue ?? 0) }
}

/// Every question to another app takes 0.35 ms, as measured with a real window.
private struct SlowAccess: AccessibilityAccess {
    let mac: FakeMac

    var isTrusted: Bool { mac.isTrusted }
    var isSecureInputActive: Bool { mac.isSecureInputActive }
    func application(_ process: pid_t) -> NodeRef { mac.application(process) }
    func node(_ ref: NodeRef) -> AXNode? {
        usleep(350)
        return mac.node(ref)
    }
    func selected(in ref: NodeRef) -> [NodeRef]? { mac.selected(in: ref) }
    func element(at point: CGPoint) -> NodeRef? { mac.element(at: point) }
    func process(of ref: NodeRef) -> pid_t? { mac.process(of: ref) }
    func press(_ ref: NodeRef) -> PressResult { mac.press(ref) }
    func focus(_ ref: NodeRef) -> Bool { mac.focus(ref) }
}

/// Assumed, not measured: a picture of the display takes 100 ms.
private struct SlowCapture: ScreenCapturing {
    let mac: FakeMac

    var isPermitted: Bool { true }
    func capture(around area: CGRect?, hiding hidden: Set<String>) async throws -> CapturedDisplay {
        try await Task.sleep(for: .milliseconds(100))
        return try await mac.capture(around: area, hiding: hidden)
    }
}

/// Tells when an app or a page is opened. An app is in front 60 ms later.
private struct WatchedApps: AppControlling {
    let mac: FakeMac
    let note: @Sendable (Deed) -> Void

    func frontmost() async -> RunningApp? { await mac.frontmost() }
    func app(for process: pid_t) async -> RunningApp? { await mac.app(for: process) }
    func installed() async -> [InstalledApp] { await mac.installed() }
    func defaults() async -> [AppKind: String] { await mac.defaults() }
    func open(_ app: InstalledApp) async throws {
        note(.open(app.names[0]))
        try await Task.sleep(for: .milliseconds(60))
        try await mac.open(app)
        showWindow(of: mac[\.front], title: app.names[0])
    }
    func open(_ url: URL, in browser: RunningApp?) async throws -> RunningApp {
        note(.website(url.host() ?? ""))
        let shown = try await mac.open(url, in: browser)
        showWindow(of: shown.process, title: url.host() ?? "")
        return shown
    }
    func bringToFront(_ app: RunningApp) async { await mac.bringToFront(app) }
    private func showWindow(of process: pid_t, title: String) {
        let root = FakeMac.root(process)
        let known = mac.node(root)?.focusedWindow
        let window = known ?? NodeRef(base: "window\(process)")
        mac.change { state in
            state.shade = state.shade &- 20
            if known == nil { state.nodes[root] = AXNode(role: "AXApplication", focusedWindow: window) }
            var node =
                state.nodes[window] ?? AXNode(role: "AXWindow", frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
            node.title = title
            state.nodes[window] = node
        }
        let app = mac[\.apps].first { $0.process == process }?.bundleIdentifier ?? ""
        if known == nil { PretendedMac.fill(window, app, mac) }
    }
    func isRunning(_ app: InstalledApp) async -> Bool { await mac.isRunning(app) }
    func quit(_ app: InstalledApp) async { await mac.quit(app) }
    func hasOwnKeyboard() async -> Bool { false }
}

/// Flies as long as the real one, without a picture.
actor TimedPointer: PointerShowing {
    private var position = CGPoint(x: 500, y: 28)

    func show(at point: CGPoint) async {
        let distance = hypot(point.x - position.x, point.y - position.y)
        position = point
        guard distance > 1 else { return }
        try? await Task.sleep(for: .seconds(PointerMotion.duration(for: distance)))
    }
    func press() async {}
    func think(_ isThinking: Bool) async {}
    func hide() async { position = CGPoint(x: 500, y: 28) }
}
