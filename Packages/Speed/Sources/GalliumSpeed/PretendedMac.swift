import Core
import CoreGraphics
import Foundation
import Pilot
import Synchronization

@testable import PilotLive

/// A mail window on a Mac that exists only in memory, behind the real pilot with its real waiting times and its real
/// safety gate. Reading takes as long as on a real Mac.
final class PretendedMac: Sendable {
    static let apps = [
        "Safari": "com.apple.Safari", "Mail": "com.apple.mail", "Notizen": "com.apple.Notes",
        "Kalender": "com.apple.iCal", "Musik": "com.apple.Music", "Finder": "com.apple.finder",
        "Nachrichten": "com.apple.MobileSMS", "Slack": "com.tinyspeck.slackmacgap", "Spotify": "com.spotify.client",
    ]
    private static let buttons = [
        "Archivieren", "Reload", "Senden", "Als gelesen markieren", "Neue Mail", "Antworten", "Weiterleiten", "Suchen",
    ]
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
            state.onPress = { [weak self] mac, ref in
                self?.note(Self.deed(ref))
                mac.change { $0.shade = $0.shade &- 20 }
            }
            state.onEvent = { [weak self] mac, event in
                switch event {
                case .scroll:
                    self?.note(.scroll)
                    mac.update("line1") { $0.value += "." }
                case .key(let code, let modifiers):
                    self?.note(.key("\(modifiers.rawValue):\(code)"))
                    mac.change { $0.shade = $0.shade &- 20 }
                case .text(let text): self?.note(.text(text))
                case .click, .movePointer: break
                }
            }
        }
    }

    private static func deed(_ ref: NodeRef) -> Deed {
        let name = ref.base as? String ?? "something"
        return .click(mails.contains(name) ? String(name.prefix { $0 != ":" }) : name)
    }

    var deeds: [(deed: Deed, at: ContinuousClock.Instant)] { done.withLock { $0 } }

    private func note(_ deed: Deed) {
        done.withLock { done in
            // One movement of the wheel is several events.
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
    func open(_ app: InstalledApp) async throws {
        note(.open(app.names[0]))
        try await Task.sleep(for: .milliseconds(60))
        try await mac.open(app)
        let process = mac[\.front]
        mac.change { state in
            guard state.nodes[FakeMac.root(process)] == nil else { return }
            let window = NodeRef(base: "window\(process)")
            state.nodes[FakeMac.root(process)] = AXNode(role: "AXApplication", focusedWindow: window)
            state.nodes[window] = AXNode(
                role: "AXWindow", title: app.names[0], frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
            state.shade = state.shade &- 20
        }
    }
    func open(_ url: URL) async throws {
        note(.website(url.host() ?? ""))
        try await mac.open(url)
        mac.change { state in
            state.shade = state.shade &- 20
            state.nodes["window"]?.title = url.host() ?? ""
        }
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
