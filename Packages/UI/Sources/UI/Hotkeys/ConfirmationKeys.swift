import AppKit
import Carbon.HIToolbox
import Store

/// Sees the keys that can lead to a yes, event by event, while Gallium asks. The system's service for global shortcuts
/// does not tell who pressed a key, so it is not enough here.
@MainActor
protocol ConfirmationKeys: AnyObject {
    /// The user pressed the keys for yes.
    var agreed: () -> Void { get set }
    /// The user pressed the talk keys. Comes before the shortcut itself.
    var talkPressed: () -> Void { get set }
    /// False if the keys cannot be seen. Then nothing pressed counts as a yes.
    func start(talk: Hotkey?) -> Bool
    func stop()
}

/// What to do with a key press while Gallium asks.
enum KeyVerdict: Equatable {
    /// Not ours; the app in front gets it.
    case pass
    /// Ours, but not from the user's keyboard or not a fresh press. Nobody gets it.
    case drop
    case agree
    case talk

    /// - Parameter isKeyDown: Whether a key is physically down.
    static func of(_ event: CGEvent, talk: Hotkey?, isKeyDown: (UInt16) -> Bool) -> KeyVerdict {
        let pressed = Hotkey(
            keyCode: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
            modifiers: Hotkey.Modifiers(event.flags))
        guard pressed == HotkeyCenter.agree || pressed == talk else { return .pass }
        let isFresh = event.getIntegerValueField(.keyboardEventAutorepeat) == 0
        if pressed == talk {
            // A held talk key repeats all the time; only a forged press must not reach the shortcut.
            guard InputOrigin.isDevice(event), pressed.modifiers.areDown(isKeyDown) else { return .drop }
            return isFresh ? .talk : .pass
        }
        return isFresh && InputOrigin.isDevice(event) && pressed.modifiers.areDown(isKeyDown) ? .agree : .drop
    }
}

extension Hotkey.Modifiers {
    init(_ flags: CGEventFlags) {
        self = []
        if flags.contains(.maskControl) { insert(.control) }
        if flags.contains(.maskAlternate) { insert(.option) }
        if flags.contains(.maskShift) { insert(.shift) }
        if flags.contains(.maskCommand) { insert(.command) }
    }

    /// Whether each of them is down, on the left or on the right.
    func areDown(_ isKeyDown: (UInt16) -> Bool) -> Bool {
        let keys: [(Self, [Int])] = [
            (.control, [kVK_Control, kVK_RightControl]), (.option, [kVK_Option, kVK_RightOption]),
            (.shift, [kVK_Shift, kVK_RightShift]), (.command, [kVK_Command, kVK_RightCommand]),
        ]
        return keys.allSatisfy { modifier, sides in !contains(modifier) || sides.contains { isKeyDown(UInt16($0)) } }
    }
}

/// Watches through an event tap. It may hold events back, which Accessibility allows; without that permission it stays
/// off and asks for nothing.
@MainActor
final class SystemConfirmationKeys: ConfirmationKeys {
    var agreed: () -> Void = {}
    var talkPressed: () -> Void = {}
    private var talk: Hotkey?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    func start(talk: Hotkey?) -> Bool {
        self.talk = talk
        if port != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventMask(CGEventType.keyDown.rawValue),
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                nonisolated(unsafe) let (owner, event) = (context, event)
                // The source below is on the main run loop.
                let passes = MainActor.assumeIsolated {
                    Unmanaged<SystemConfirmationKeys>.fromOpaque(owner).takeUnretainedValue().receive(type, event)
                }
                return passes ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return false }
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }

    isolated deinit { stop() }

    /// Whether the event goes on to the app in front.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard type == .keyDown else {
            // The system switches a slow tap off.
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        }
        let verdict = KeyVerdict.of(event, talk: talk) { CGEventSource.keyState(.hidSystemState, key: $0) }
        switch verdict {
        case .pass: return true
        case .drop: return false
        case .agree:
            agreed()
            return false
        case .talk:
            talkPressed()
            return true
        }
    }
}
