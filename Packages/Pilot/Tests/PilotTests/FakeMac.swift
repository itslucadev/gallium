import Core
import CoreGraphics
import Foundation
import Models
import Pilot
import Synchronization

@testable import PilotLive

/// A Mac made of plain values: apps, a tree of elements and an event log. Nothing touches the real screen.
final class FakeMac: AccessibilityAccess, ScreenCapturing, InputPosting, UserInputSource, AppControlling, PointerShowing
{
    static let mark: Int64 = 4711
    static let ownApp = "app.getgallium.Gallium"

    struct State {
        var nodes: [NodeRef: AXNode] = [:]
        var apps: [RunningApp] = [RunningApp(process: 1, bundleIdentifier: "com.example.app", name: "Example")]
        var installed: [InstalledApp] = []
        var front: pid_t = 1
        var owners: [NodeRef: pid_t] = [:]
        /// Topmost last.
        var stack: [NodeRef] = []
        var events: [InputEvent] = []
        var pressed: [NodeRef] = []
        var openedURLs: [URL] = []
        /// The first app if nil.
        var defaultBrowser: RunningApp?
        var defaults: [AppKind: String] = [:]
        /// Where the addresses were opened.
        var browsers: [String] = []
        /// The browser opens a page without coming to the front.
        var staysBehind = false
        /// By list, also rows that no look reaches.
        var selected: [NodeRef: [NodeRef]] = [:]
        /// By bundle identifier.
        var running: Set<String> = []
        /// Apps that stay open, because they ask something first.
        var stubborn: Set<String> = []
        var isSecure = false
        var hasOwnKeyboard = false
        /// The user drags something.
        var isButtonDown = false
        /// Whether the pointer showed that the model thinks.
        var thoughts: [Bool] = []
        var isTrusted = true
        var mayCapture = true
        var canWatch = true
        var handler: (@Sendable (RawInput) -> Void)?
        var shade: UInt8 = 200
        var captures = 0
        /// How many elements were read.
        var reads = 0
        var pressResult = PressResult.pressed
        var hidden: Set<String> = []
        /// What the apps do in response.
        var onPress: @Sendable (FakeMac, NodeRef) -> Void = { _, _ in }
        var onEvent: @Sendable (FakeMac, InputEvent) -> Void = { _, _ in }
        var onOpen: @Sendable (FakeMac) -> Void = { _ in }
        /// Where Gallium's pointer went; nil when it was hidden.
        var pointerPath: [CGPoint?] = []
        var flight = Duration.zero
        /// Runs when the pointer sets off, right before it can be seen.
        var onPointer: @Sendable (FakeMac) -> Void = { _ in }
    }

    let state = Mutex(State())

    init(app: String = "com.example.app") {
        change { state in
            state.apps[0].bundleIdentifier = app
            state.nodes[Self.root(1)] = AXNode(role: "AXApplication", focusedWindow: "window")
            state.nodes["window"] = AXNode(
                role: "AXWindow", title: "Window", frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        }
    }

    static func root(_ process: pid_t) -> NodeRef { NodeRef(base: "app\(process)") }

    func change(_ body: (inout sending State) -> Void) { state.withLock { body(&$0) } }
    subscript<T: Sendable>(_ path: KeyPath<State, T> & Sendable) -> T { state.withLock { $0[keyPath: path] } }

    /// Adds an element to the window, or below `parent`.
    @discardableResult
    func add(_ name: NodeRef, _ node: AXNode, to parent: NodeRef = "window") -> FakeMac {
        change { state in
            var node = node
            node.parent = parent
            if node.frame == .zero {
                node.frame = CGRect(x: 10, y: 60 + 40 * state.stack.count, width: 100, height: 30)
            }
            state.nodes[name] = node
            state.nodes[parent]?.children.append(name)
            state.stack.append(name)
        }
        return self
    }

    func update(_ name: NodeRef, _ body: (inout AXNode) -> Void) {
        state.withLock { state in
            guard var node = state.nodes[name] else { return }
            body(&node)
            state.nodes[name] = node
        }
    }

    func setFocus(_ name: NodeRef?) {
        state.withLock { state in state.nodes[Self.root(state.front)]?.focusedElement = name }
    }

    /// The user or another program does something.
    func input(_ kind: RawInput.Kind, mark: Int64 = 0, at time: TimeInterval) {
        let handler = state.withLock { $0.handler }
        handler?(RawInput(kind: kind, mark: mark, time: time))
    }

    /// Everything typed as text, with ⏎ and ⇥ for the keys.
    var typedText: String {
        self[\.events].map {
            switch $0 {
            case .text(let text): text
            case .key(36, []): "⏎"
            case .key(48, []): "⇥"
            default: ""
            }
        }.joined()
    }

    // MARK: Accessibility

    var isTrusted: Bool { self[\.isTrusted] }
    var isSecureInputActive: Bool { self[\.isSecure] }
    func application(_ process: pid_t) -> NodeRef { Self.root(process) }
    func node(_ ref: NodeRef) -> AXNode? {
        state.withLock { state in
            state.reads += 1
            return state.nodes[ref]
        }
    }
    func selected(in ref: NodeRef) -> [NodeRef]? { self[\.selected][ref] }
    func element(at point: CGPoint) -> NodeRef? {
        state.withLock { state in state.stack.last { state.nodes[$0]?.frame.contains(point) == true } ?? "window" }
    }
    func process(of ref: NodeRef) -> pid_t? { state.withLock { $0.owners[ref] ?? $0.front } }
    func press(_ ref: NodeRef) -> PressResult {
        let (result, react) = state.withLock { state in
            if state.pressResult != .unsupported { state.pressed.append(ref) }
            return (state.pressResult, state.onPress)
        }
        if result != .unsupported { react(self, ref) }
        return result
    }
    func focus(_ ref: NodeRef) -> Bool {
        setFocus(ref)
        return true
    }

    // MARK: Screen

    var isPermitted: Bool { self[\.mayCapture] }
    func capture(around area: CGRect?, hiding hidden: Set<String>) async throws -> CapturedDisplay {
        let shade = state.withLock { state in
            state.captures += 1
            state.hidden = hidden
            return state.shade
        }
        let context = CGContext(
            data: nil, width: 500, height: 400, bitsPerComponent: 8, bytesPerRow: 500,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: CGFloat(shade) / 255, alpha: 1)
        context.fill([CGRect(x: 0, y: 0, width: 500, height: 400)])
        return CapturedDisplay(image: context.makeImage()!, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
    }

    // MARK: Events

    var pointer: CGPoint { CGPoint(x: 5, y: 5) }
    var isButtonDown: Bool { self[\.isButtonDown] }
    func post(_ event: InputEvent) {
        let react = state.withLock { state in
            state.events.append(event)
            return state.onEvent
        }
        react(self, event)
    }
    func key(for character: Character) async -> (code: CGKeyCode, needsShift: Bool)? {
        character.asciiValue.map { (CGKeyCode($0), false) }
    }
    func start(_ handler: @escaping @Sendable (RawInput) -> Void) -> Bool {
        state.withLock { state in
            if state.canWatch { state.handler = handler }
            return state.canWatch
        }
    }
    func stop() { state.withLock { $0.handler = nil } }

    // MARK: Apps

    func frontmost() async -> RunningApp? { state.withLock { state in state.apps.first { $0.process == state.front } } }
    func app(for process: pid_t) async -> RunningApp? { state.withLock { $0.apps.first { $0.process == process } } }
    func hasOwnKeyboard() async -> Bool { self[\.hasOwnKeyboard] }
    func isRunning(_ app: InstalledApp) async -> Bool { self[\.running].contains(app.bundleIdentifier) }
    func quit(_ app: InstalledApp) async {
        state.withLock { state in
            if !state.stubborn.contains(app.bundleIdentifier) { state.running.remove(app.bundleIdentifier) }
        }
    }
    func installed() async -> [InstalledApp] { self[\.installed] }
    func defaults() async -> [AppKind: String] { self[\.defaults] }
    func open(_ app: InstalledApp) async throws {
        self[\.onOpen](self)
        state.withLock { state in
            let process =
                state.apps.first { $0.bundleIdentifier == app.bundleIdentifier }?.process ?? pid_t(state.apps.count + 1)
            if !state.apps.contains(where: { $0.process == process }) {
                state.apps.append(
                    RunningApp(
                        process: process, bundleIdentifier: app.bundleIdentifier, name: app.names[0],
                        traits: app.traits))
            }
            state.front = process
        }
    }
    func open(_ url: URL, in browser: RunningApp?) async throws -> RunningApp {
        state.withLock { state in
            state.openedURLs.append(url)
            guard let shown = browser ?? state.defaultBrowser else { return state.apps[0] }
            state.browsers.append(shown.name)
            if !state.apps.contains(shown) { state.apps.append(shown) }
            if !state.staysBehind { state.front = shown.process }
            return shown
        }
    }
    func bringToFront(_ app: RunningApp) async { change { $0.front = app.process } }

    // MARK: Pointer

    func show(at point: CGPoint) async {
        self[\.onPointer](self)
        let flight = state.withLock { state in
            defer { if state.pointerPath.last != point { state.pointerPath.append(point) } }
            return state.pointerPath.last == point ? .zero : state.flight
        }
        try? await Task.sleep(for: flight)
    }
    func press() async {}
    func think(_ isThinking: Bool) async { change { $0.thoughts.append(isThinking) } }
    func hide() async { change { if $0.pointerPath.last ?? nil != nil { $0.pointerPath.append(nil) } } }
}

extension NodeRef: ExpressibleByStringLiteral, ExpressibleByUnicodeScalarLiteral,
    ExpressibleByExtendedGraphemeClusterLiteral
{
    public init(stringLiteral value: String) { self.init(base: value) }
}

extension InstalledApp {
    init(_ name: String, _ identifier: String, runsCommands: Bool = false) {
        self.init(
            url: URL(filePath: "/Applications/\(name).app"), bundleIdentifier: identifier, names: [name],
            traits: runsCommands ? .runsCommands : [])
    }
}

/// A user who answers as prepared and remembers what was asked.
final class TestUser: UserContact {
    private let asked = Mutex<[Core.Confirmation]>([])
    private let questions = Mutex<[String]>([])
    private let decide: @Sendable (Core.Confirmation) async -> Bool
    private let trust: Trust
    private let answer: @Sendable (String) async -> String?

    init(decide: @escaping @Sendable (Core.Confirmation) async -> Bool = { _ in false }) {
        self.decide = decide
        trust = .trusted
        answer = { _ in nil }
    }

    init(trust: Trust = .trusted, answer: @escaping @Sendable (String) async -> String?) {
        decide = { _ in false }
        self.trust = trust
        self.answer = answer
    }

    var confirmations: [Core.Confirmation] { asked.withLock { $0 } }
    var askedQuestions: [String] { questions.withLock { $0 } }

    func confirm(_ confirmation: Core.Confirmation) async -> Bool {
        asked.withLock { $0.append(confirmation) }
        return await decide(confirmation)
    }
    func ask(_ question: String) async -> UserAnswer? {
        questions.withLock { $0.append(question) }
        return await answer(question).map { UserAnswer($0, trust: trust) }
    }
}

extension LiveTaskPilot {
    /// A pilot on a fake Mac, with waits short enough for tests.
    convenience init(
        _ mac: FakeMac, user: any UserContact = TestUser(), judge: RiskJudge? = nil,
        orderJudge: OrderJudge? = nil, mode: @escaping @Sendable () -> ConfirmationMode = { .ask },
        confirmation: Duration = .seconds(5), judgement: Duration = .milliseconds(150), grace: Duration = .zero
    ) {
        var limits = GatedToolbox.Limits()
        limits.confirmation = confirmation
        limits.judge = judgement
        limits.poll = .milliseconds(2)
        limits.effect = .milliseconds(6)
        limits.settling = .milliseconds(60)
        limits.loginPoll = .milliseconds(5)
        var pace = LiveActionExecutor.Pace()
        pace.poll = .milliseconds(2)
        pace.appStart = .milliseconds(100)
        pace.browserFront = .milliseconds(10)
        pace.typing = .zero
        pace.focus = .milliseconds(20)
        pace.ownKeyboard = .milliseconds(60)
        pace.quiet = .milliseconds(10)
        pace.quietLimit = .milliseconds(40)
        self.init(
            access: mac, capture: mac, input: mac, userInput: mac, ownMark: FakeMac.mark, apps: mac, pointer: mac,
            contact: user, judge: judge, orderJudge: orderJudge, mode: mode, ownApp: FakeMac.ownApp, limits: limits,
            pace: pace, grace: grace)
    }
}

extension ScreenView {
    func id(_ label: String) -> String { elements.first { $0.label.hasPrefix(label) }?.id ?? "missing \(label)" }
}

extension Toolbox {
    /// Looks, then runs the call on what was seen.
    func act(_ call: (ScreenView) -> ToolCall) async -> ToolResult {
        guard let screen = await run(.look).screen else { return ToolResult(.failed, text: "no screen") }
        return await run(call(screen))
    }
    func click(_ label: String) async -> ToolResult { await act { .click(.element($0.id(label)), .single) } }
}

/// Waits for something another task does.
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return false
}
