import AppKit
import SwiftUI

/// The window of pill and cards: above everything, on every space and over full-screen apps, and never active. It
/// takes the keyboard only while the user types into it.
final class PillPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isRestorable = false
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        // Older ways of capturing leave the window out. ScreenCaptureKit ignores this and has to exclude Gallium.
        sharingType = .none
        title = "Gallium"
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if !InputOrigin.isOwnKey(event) { super.sendEvent(event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        InputOrigin.isOwnKey(event) || super.performKeyEquivalent(with: event)
    }
}

/// Reacts to the first click, although the app is never active.
private final class PillHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
}

/// Takes the keyboard from the app in front and gives it back.
struct PillKeyboard {
    var take: @MainActor () -> Void = {}
    var release: @MainActor () -> Void = {}
}

@MainActor
final class PillPanelController {
    /// Space around the glass for its shadow.
    static let margin: CGFloat = 16
    private static let distanceFromTop: CGFloat = 6

    let panel = PillPanel()
    private var shrinking: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []

    init(@ViewBuilder content: (PillKeyboard) -> some View) {
        let root = content(
            PillKeyboard(
                take: { [weak self] in self?.panel.makeKey() }, release: { [weak self] in self?.releaseKeyboard() })
        )
        .padding(Self.margin)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: { [weak self] in
            self?.fit($0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        let host = PillHost(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.place(self?.panel.frame.size ?? .zero) } })
    }

    isolated deinit {
        shrinking?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        panel.orderOut(nil)
    }

    func show() { panel.orderFrontRegardless() }

    /// Gives the keyboard back to the app in front. Gallium types there next, so this must not wait for a click.
    private func releaseKeyboard() {
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        // The system hands the keyboard on only when the window that has it goes away.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// Grows at once and shrinks after the animation, so that nothing is ever cut off.
    private func fit(_ size: CGSize) {
        shrinking?.cancel()
        let old = panel.frame.size
        place(CGSize(width: max(size.width, old.width), height: max(size.height, old.height)))
        guard size.width < old.width || size.height < old.height else { return }
        shrinking = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(0.6))) != nil else { return }
            self?.place(size)
        }
    }

    private func place(_ size: CGSize) {
        guard let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let origin = CGPoint(
            x: (screen.frame.midX - size.width / 2).rounded(),
            y: top - Self.distanceFromTop - size.height + Self.margin)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }
}
