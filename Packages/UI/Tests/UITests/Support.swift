import Core
import Foundation
import Session
import Store

@testable import UI

@MainActor
final class FakeRegistrar: HotkeyRegistrar {
    var pressed: (HotkeyAction, Bool) -> Void = { _, _ in }
    var registered: [HotkeyAction: Hotkey] = [:]
    var taken: [Hotkey] = []
    var usedBySystem: [Hotkey] = []

    func register(_ hotkey: Hotkey, for action: HotkeyAction) -> Bool {
        guard !taken.contains(hotkey) else { return false }
        registered[action] = hotkey
        return true
    }

    func unregister(_ action: HotkeyAction) { registered[action] = nil }
    func isUsedBySystem(_ hotkey: Hotkey) -> Bool { usedBySystem.contains(hotkey) }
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

/// A session with a model that has already seen its snapshot.
@MainActor
func session(showing snapshot: SessionSnapshot, readingTime: Duration = .seconds(20)) async
    -> (FakeSessionController, SessionModel)
{
    let controller = FakeSessionController(snapshot: snapshot)
    let model = SessionModel(session: controller, readingTime: readingTime)
    _ = await eventually { model.snapshot == snapshot }
    return (controller, model)
}
