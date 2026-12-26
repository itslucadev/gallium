import AppKit
import Carbon.HIToolbox

/// One keyboard or mouse event. Points are in points from the top left corner of the main display.
enum InputEvent: Sendable, Equatable {
    /// Presses and releases a key.
    case key(CGKeyCode, KeyCombo.Modifiers)
    /// Types characters whatever the keyboard layout is.
    case text(String)
    case click(ClickButton, CGPoint, count: Int)
    /// In pixels; positive values move the content down and to the right.
    case scroll(x: Int, y: Int, CGPoint)
    /// Puts the user's pointer back.
    case movePointer(CGPoint)
}

enum ClickButton: Sendable { case left, right }

/// Seam over the event system.
protocol InputPosting: Sendable {
    var pointer: CGPoint { get }
    /// The user holds a mouse button down, for example to drag something.
    var isButtonDown: Bool { get }
    func post(_ event: InputEvent)
    /// The key for a character on the current keyboard layout.
    func key(for character: Character) async -> (code: CGKeyCode, needsShift: Bool)?
}

/// Posts events marked as Gallium's own, so that they never count as the user's.
struct LiveInput: InputPosting {
    /// Different on every launch. Other processes cannot rely on it to hide their events.
    static let mark = Int64.random(in: 1...Int64.max)

    var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
    var isButtonDown: Bool {
        [CGMouseButton.left, .right].contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
    }

    func post(_ event: InputEvent) {
        let source = CGEventSource(stateID: .privateState)
        // Without this, the system ignores the user's own mouse and keys for a moment after each event.
        source?.localEventsSuppressionInterval = 0
        func send(_ event: CGEvent?, flags: CGEventFlags = []) {
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            event?.post(tap: .cghidEventTap)
        }
        switch event {
        case .key(let code, let modifiers):
            let flags = Self.flags(modifiers)
            for down in [true, false] {
                send(CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down), flags: flags)
            }
        case .text(let text):
            let units = Array(text.utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                send(event)
            }
        case .click(let button, let point, let count):
            let isLeft = button == .left
            for click in 1...count {
                for type in isLeft ? [CGEventType.leftMouseDown, .leftMouseUp] : [.rightMouseDown, .rightMouseUp] {
                    let event = CGEvent(
                        mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                        mouseButton: isLeft ? .left : .right)
                    event?.setIntegerValueField(.mouseEventClickState, value: Int64(click))
                    send(event)
                }
            }
        case .scroll(let x, let y, let point):
            let event = CGEvent(
                scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x),
                wheel3: 0)
            event?.location = point
            send(event)
        case .movePointer(let point):
            send(
                CGEvent(
                    mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
        }
    }

    /// Asks the current layout, since for example Y and Z change places on a German keyboard.
    @MainActor func key(for character: Character) -> (code: CGKeyCode, needsShift: Bool)? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for needsShift in [false, true] {
                for code in 0..<CGKeyCode(128) where code < 64 || code > 92 {  // Not the number pad.
                    var deadKeys: UInt32 = 0
                    var length = 0
                    var units = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(
                        layout, code, UInt16(kUCKeyActionDown), needsShift ? UInt32(shiftKey >> 8) : 0,
                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, units.count,
                        &length, &units)
                    if status == noErr, String(decoding: units.prefix(length), as: UTF16.self) == String(character) {
                        return (code, needsShift)
                    }
                }
            }
            return nil
        }
    }

    private static func flags(_ modifiers: KeyCombo.Modifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        return flags
    }
}

extension KeyCombo.Named {
    /// The same on every keyboard layout.
    var code: CGKeyCode {
        let code =
            switch self {
            case .return: kVK_Return
            case .tab: kVK_Tab
            case .space: kVK_Space
            case .escape: kVK_Escape
            case .delete: kVK_Delete
            case .forwardDelete: kVK_ForwardDelete
            case .up: kVK_UpArrow
            case .down: kVK_DownArrow
            case .left: kVK_LeftArrow
            case .right: kVK_RightArrow
            case .home: kVK_Home
            case .end: kVK_End
            case .pageUp: kVK_PageUp
            case .pageDown: kVK_PageDown
            case .f1: kVK_F1
            case .f2: kVK_F2
            case .f3: kVK_F3
            case .f4: kVK_F4
            case .f5: kVK_F5
            case .f6: kVK_F6
            case .f7: kVK_F7
            case .f8: kVK_F8
            case .f9: kVK_F9
            case .f10: kVK_F10
            case .f11: kVK_F11
            case .f12: kVK_F12
            }
        return CGKeyCode(code)
    }
}
