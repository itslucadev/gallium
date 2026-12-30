import CoreGraphics
import Foundation
import Synchronization

/// An input event as the system reports it, from the user or from any program.
struct RawInput: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// Distance in points.
        case move(Double)
        case click
        case scroll
        case escape(isRepeat: Bool)
    }

    var kind: Kind
    /// The mark of the program that made the event, 0 for real devices.
    var mark: Int64 = 0
    /// Seconds since any fixed moment.
    var time: TimeInterval
}

/// Seam over the event tap. Only watches, never changes or stores input.
protocol UserInputSource: Sendable {
    /// Calls the handler until `stop`. False if watching is not possible, usually for lack of permission.
    func start(_ handler: @escaping @Sendable (RawInput) -> Void) -> Bool
    func stop()
}

/// Watches with a listen-only event tap on a thread of its own, so a busy app cannot delay the emergency brake.
final class LiveUserInput: UserInputSource {
    private let tap = Mutex<Tap?>(nil)

    func start(_ handler: @escaping @Sendable (RawInput) -> Void) -> Bool {
        tap.withLock { tap in
            if tap == nil { tap = Tap(handler) }
            return tap != nil
        }
    }

    func stop() {
        tap.withLock { tap in
            tap?.stop()
            tap = nil
        }
    }

    /// Immutable after `init` apart from the port, which is thread-safe.
    private final class Tap: @unchecked Sendable {
        private let handler: @Sendable (RawInput) -> Void
        private var port: CFMachPort?

        init?(_ handler: @escaping @Sendable (RawInput) -> Void) {
            self.handler = handler
            let types: [CGEventType] = [
                .mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                .scrollWheel, .keyDown,
            ]
            let mask = types.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
            // The thread below keeps this object alive for as long as the tap can call back.
            port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                callback: { _, type, event, context in
                    if let context {
                        Unmanaged<Tap>.fromOpaque(context).takeUnretainedValue().receive(type, event)
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            guard port != nil else { return nil }
            let thread = Thread { [self] in
                withExtendedLifetime(self) {
                    guard let port else { return }
                    let source = CFMachPortCreateRunLoopSource(nil, port, 0)
                    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                    while CFMachPortIsValid(port) { CFRunLoopRunInMode(.defaultMode, 1, false) }
                }
            }
            thread.name = "app.getgallium.input"
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        func stop() {
            guard let port else { return }
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }

        private func receive(_ type: CGEventType, _ event: CGEvent) {
            let kind: RawInput.Kind
            switch type {
            case .tapDisabledByTimeout, .tapDisabledByUserInput:
                if let port, CFMachPortIsValid(port) { CGEvent.tapEnable(tap: port, enable: true) }
                return
            case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
                kind = .move(
                    hypot(event.getDoubleValueField(.mouseEventDeltaX), event.getDoubleValueField(.mouseEventDeltaY)))
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .click
            case .scrollWheel: kind = .scroll
            case .keyDown:
                // 53 is Esc. Every other key is dropped right here.
                guard event.getIntegerValueField(.keyboardEventKeycode) == 53 else { return }
                kind = .escape(isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            default: return
            }
            handler(
                RawInput(
                    kind: kind, mark: event.getIntegerValueField(.eventSourceUserData),
                    time: ProcessInfo.processInfo.systemUptime))
        }
    }
}
