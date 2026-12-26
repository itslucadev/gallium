import AppKit
import SwiftUI

/// Tells real input from input that a program made.
enum InputOrigin {
    /// Events made by a program carry its process number; those of a mouse or trackpad carry none. A program that
    /// forges this field on purpose is not caught, so this is a barrier and not a proof.
    static func isDevice(_ event: CGEvent?) -> Bool {
        guard let event else { return false }
        return event.getIntegerValueField(.eventSourceUnixProcessID) == 0
            && event.getIntegerValueField(.eventSourceUserData) == 0
    }

    /// A key that Gallium itself pressed for a task. It is meant for another app; in a field of Gallium it would become
    /// a request of the user.
    static func isOwnKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown || event.type == .keyUp, let event = event.cgEvent else { return false }
        return event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
    }
}

/// An invisible button for answers with consequences. It reacts to the mouse only: Return and Space do nothing, an
/// app cannot press it through Accessibility, and clicks that a program posted, Gallium's own included, are ignored.
/// Clicks in the first moment do not count either, because they were meant for what was there before.
struct DeviceButton: NSViewRepresentable {
    let label: String
    let help: String
    let identifier: String
    /// From when on a press counts; nil if not yet.
    let armed: Date?
    @Binding var isPressed: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> DeviceButtonView { DeviceButtonView() }

    func updateNSView(_ view: DeviceButtonView, context: Context) {
        view.armed = armed ?? .distantFuture
        view.setAccessibilityEnabled(armed != nil)
        view.action = action
        view.pressed = { isPressed = $0 }
        view.toolTip = help
        view.setAccessibilityLabel(label)
        view.setAccessibilityHelp(help)
        view.setAccessibilityIdentifier(identifier)
    }
}

final class DeviceButtonView: NSView {
    var armed = Date.distantFuture
    var action: () -> Void = {}
    var pressed: (Bool) -> Void = { _ in }
    /// Replaced in tests.
    var isTrusted: (NSEvent) -> Bool = { InputOrigin.isDevice($0.cgEvent) }
    private var isTracking = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { false }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        selector != #selector(accessibilityPerformPress) && super.isAccessibilitySelectorAllowed(selector)
    }

    override func mouseDown(with event: NSEvent) {
        guard Date() >= armed, isTrusted(event) else { return }
        isTracking = true
        pressed(true)
    }

    override func mouseDragged(with event: NSEvent) {
        if isTracking { pressed(isInside(event)) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isTracking else { return }
        isTracking = false
        pressed(false)
        if isInside(event), isTrusted(event) { action() }
    }

    private func isInside(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }
}
