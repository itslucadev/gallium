import Core
import Foundation
import Hearing
import Session
import Store
import Synchronization

@testable import UI

@MainActor
final class FakeRegistrar: HotkeyRegistrar {
    var pressed: (HotkeyAction, Bool) -> Void = { _, _ in }
    var registered: [HotkeyAction: Hotkey] = [:]
    var taken: [Hotkey] = []
    var usedBySystem: [Hotkey] = []
    private(set) var registrations: [HotkeyAction: Int] = [:]

    func register(_ hotkey: Hotkey, for action: HotkeyAction) -> Bool {
        guard !taken.contains(hotkey) else { return false }
        registered[action] = hotkey
        registrations[action, default: 0] += 1
        return true
    }

    func unregister(_ action: HotkeyAction) { registered[action] = nil }
    func isUsedBySystem(_ hotkey: Hotkey) -> Bool { usedBySystem.contains(hotkey) }
}

/// Which keys are down, by hand and by other apps.
@MainActor
final class FakeKeyboard {
    var down: Set<UInt16> = []
    var pressedByPrograms: Set<UInt16> = []
}

extension FakeSettingsStore {
    convenience init(_ mode: ListeningMode) {
        var settings = AppSettings()
        settings.listening = mode.rawValue
        self.init(settings)
    }
}

/// Takes longer for a press than for letting go.
final class SlowController: SessionController {
    private let state = Mutex<[SessionCommand]>([])
    var finished: [SessionCommand] { state.withLock { $0 } }

    func snapshots() -> AsyncStream<SessionSnapshot> { AsyncStream { $0.finish() } }
    func send(_ command: SessionCommand) async {
        if command == .talk(true) { try? await Task.sleep(for: .milliseconds(5)) }
        state.withLock { $0.append(command) }
    }
}

@MainActor
final class FakeConfirmationKeys: ConfirmationKeys {
    var agreed: () -> Void = {}
    var talkPressed: () -> Void = {}
    var isAllowed = true
    private(set) var isWatching = false
    private(set) var attempts = 0

    func start(talk: Hotkey?) -> Bool {
        attempts += 1
        isWatching = isAllowed
        return isAllowed
    }

    func stop() { isWatching = false }
}

/// Waits for something that happens in another task.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// Time that passes only when the test says so, however slow the Mac is.
@MainActor
final class TestClock {
    private(set) var now = Date()
    func pass(_ seconds: TimeInterval) { now += seconds }
    /// Until a yes counts.
    func settle() { pass(SessionModel.settlingTime + 0.05) }
}

/// A session with a model that has already seen its snapshot.
@MainActor
func session(
    showing snapshot: SessionSnapshot, readingTime: Duration = .seconds(20), clock: TestClock? = nil
) async -> (FakeSessionController, SessionModel) {
    let controller = FakeSessionController(snapshot: snapshot)
    let model = SessionModel(
        session: controller, readingTime: readingTime, hintTimes: SessionModel.usualHintTimes,
        now: { clock?.now ?? Date() })
    _ = await eventually { model.snapshot == snapshot }
    return (controller, model)
}
