import AppKit
import Core

/// Two presses of Esc within a moment.
struct DoublePress {
    static let window: TimeInterval = 0.6
    private var last = -TimeInterval.infinity

    mutating func press(at time: TimeInterval) -> Bool {
        defer { last = time - last <= Self.window ? -.infinity : time }
        return time - last <= Self.window
    }
}

/// Esc twice stops everything, Esc once says no to a confirmation. It only watches: the key still reaches the app in
/// front. Seeing keys of other apps needs the Accessibility permission, without which Gallium cannot act either.
@MainActor
final class EscapeWatcher {
    private static let escape: UInt16 = 53

    private let model: SessionModel
    private var monitors: [Any] = []
    private var presses = DoublePress()

    init(model: SessionModel) {
        self.model = model
    }

    func start() { follow() }

    isolated deinit { stopWatching() }

    /// Watches only while there is something to stop.
    private func follow() {
        let isNeeded = withObservationTracking {
            model.snapshot.state != .idle || model.snapshot.confirmation != nil || model.snapshot.question != nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        guard isNeeded == monitors.isEmpty else { return }
        if isNeeded { startWatching() } else { stopWatching() }
    }

    private func startWatching() {
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        let here = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
        monitors = [elsewhere, here].compactMap(\.self)
    }

    private func stopWatching() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }

    private func handle(_ event: NSEvent) {
        guard event.keyCode == Self.escape, !event.isARepeat else { return }
        pressed(at: event.timestamp)
    }

    func pressed(at time: TimeInterval) {
        if let confirmation = model.snapshot.confirmation { model.send(.confirm(confirmation.id, false)) }
        if presses.press(at: time) { model.send(.stop) }
    }
}
