import AppKit

/// Gallium's own pointer, so that the user can tell its actions from theirs. Points as in `InputEvent`.
protocol PointerShowing: Sendable {
    /// Moves there and returns once it has arrived.
    func show(at point: CGPoint) async
    func press() async
    /// Whether the model is deciding what comes next. Not while Gallium acts or waits for the user.
    func think(_ isThinking: Bool) async
    func hide() async
}

/// Draws the pointer in a window that takes no clicks and no focus. Screenshots leave it out like every window of
/// Gallium.
@MainActor final class PointerOverlay: PointerShowing {
    private static let size = CGSize(width: 96, height: 96)
    /// Where the orb hangs, measured from the menu bar down. The pointer comes out of it.
    private static let orbDepth: CGFloat = 28

    private var panel: NSPanel?
    private lazy var view = PointerCanvas(frame: CGRect(origin: .zero, size: Self.size))
    private var motion = PointerMotion(at: .zero)
    private var animation: Task<Void, Never>?

    nonisolated init() {}

    private var isVisible: Bool { panel?.isVisible == true }
    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func show(at point: CGPoint) async {
        motion.isThinking = false
        let isNew = !isVisible
        if isNew { motion.jump(to: orb(for: point) ?? point) }
        if isStill { motion.jump(to: point) } else { motion.fly(to: point) }
        draw()
        if isNew { appear() }
        animate()
        // Bound in time: an action must never hang on a picture.
        let deadline = ContinuousClock.now + .seconds(1)
        while motion.isMoving, .now < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(8)) }
        // If nobody waits any more, because the user is asked first, it flies on.
        if motion.isMoving, !Task.isCancelled {
            motion.jump(to: point)
            draw()
        }
    }

    func press() async {
        motion.press()
        animate()
    }

    func think(_ isThinking: Bool) async {
        motion.isThinking = isThinking && isVisible && !isStill
        animate()
    }

    func hide() async {
        animation?.cancel()
        animation = nil
        motion.isThinking = false
        panel?.orderOut(nil)
    }

    /// AppKit counts from the bottom of the main screen. The tip of the pointer sits in the middle of the window.
    static func origin(for point: CGPoint, mainScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x - size.width / 2, y: mainScreenHeight - point.y - size.height / 2)
    }

    // MARK: Drawing

    private var mainScreenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// The place of the orb on the screen that shows `point`.
    private func orb(for point: CGPoint) -> CGPoint? {
        let height = mainScreenHeight
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: point.x, y: height - point.y)) }
        return screen.map { CGPoint(x: $0.frame.midX, y: height - $0.visibleFrame.maxY + Self.orbDepth) }
    }

    private func appear() {
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.alphaValue = isStill ? 1 : 0
        draw()
        panel.orderFrontRegardless()
        guard !isStill else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    /// Runs only while something changes. By the clock and not by the frames of a screen, which stop when it sleeps.
    private func animate() {
        guard isVisible, animation == nil else { return }
        animation = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled, let self, !motion.isSettled {
                try? await Task.sleep(for: .milliseconds(motion.isMoving ? 8 : 16))
                guard !Task.isCancelled else { return }
                let now = ContinuousClock.now
                motion.advance(by: (now - last) / .seconds(1))
                last = now
                draw()
            }
            if !Task.isCancelled { self?.animation = nil }
        }
    }

    private func draw() {
        panel?.setFrameOrigin(Self.origin(for: motion.position, mainScreenHeight: mainScreenHeight))
        view.show(motion)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        panel.contentView = view
        return panel
    }
}

/// The picture: an amber arrowhead with a white edge in a soft glow, which makes something this small easy to find on
/// light and dark ground.
final class PointerCanvas: NSView {
    private static let amber = CGColor(srgbRed: 0.94, green: 0.54, blue: 0.08, alpha: 1)
    private static let glowRadius: CGFloat = 32

    private let glow = CAGradientLayer()
    private let ring = CAShapeLayer()
    private let arrow = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Of its own, because AppKit decides about the direction of a view's layer.
        let stage = CALayer()
        stage.isGeometryFlipped = true
        stage.frame = bounds
        layer?.addSublayer(stage)

        glow.type = .radial
        glow.colors = [0.55, 0.25, 0].compactMap { Self.amber.copy(alpha: $0) }
        glow.locations = [0, 0.45, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.bounds = CGRect(x: 0, y: 0, width: 2 * Self.glowRadius, height: 2 * Self.glowRadius)

        ring.path = CGPath(ellipseIn: CGRect(x: -18, y: -18, width: 36, height: 36), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = Self.amber
        ring.lineWidth = 2
        ring.opacity = 0

        arrow.path = Self.shape
        arrow.fillColor = Self.amber
        arrow.strokeColor = .white
        arrow.lineWidth = 1.7
        arrow.lineJoin = .round
        arrow.shadowOpacity = 0.3
        arrow.shadowRadius = 1.5
        arrow.shadowOffset = CGSize(width: 0, height: 1)
        for layer in [glow, ring, arrow] { stage.addSublayer(layer) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for layer in [glow, ring, arrow] { layer.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    func show(_ motion: PointerMotion) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tip = CGPoint(x: bounds.midX, y: bounds.midY)
        arrow.position = tip
        arrow.setAffineTransform(
            CGAffineTransform(rotationAngle: motion.angle).scaledBy(x: motion.scale, y: motion.scale))
        // Around the body, not around the tip.
        glow.position = CGPoint(x: tip.x - sin(motion.angle) * 9, y: tip.y + cos(motion.angle) * 9)
        glow.setAffineTransform(CGAffineTransform(scaleX: motion.glow, y: motion.glow))
        ring.position = tip
        let click = motion.click ?? 1
        ring.opacity = Float(1 - click)
        ring.setAffineTransform(CGAffineTransform(scaleX: 0.4 + 0.7 * click, y: 0.4 + 0.7 * click))
        CATransaction.commit()
    }

    /// Points straight up, with the tip at zero and y down.
    private static let shape: CGPath = {
        let path = CGMutablePath()
        let half: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: 0.9, y: 0), CGPoint(x: 1.6, y: 0.5), CGPoint(x: 2, y: 1.4)),
            (CGPoint(x: 2, y: 1.4), CGPoint(x: 7.6, y: 14.6), CGPoint(x: 7.6, y: 14.6)),
            (CGPoint(x: 8.4, y: 16.6), CGPoint(x: 6.7, y: 18), CGPoint(x: 4.9, y: 17.1)),
            (CGPoint(x: 4.9, y: 17.1), CGPoint(x: 0.9, y: 15.2), CGPoint(x: 0.9, y: 15.2)),
            (CGPoint(x: 0.6, y: 15.06), CGPoint(x: 0.3, y: 15), CGPoint(x: 0, y: 15)),
        ]
        func mirrored(_ point: CGPoint) -> CGPoint { CGPoint(x: -point.x, y: point.y) }
        path.move(to: .zero)
        for (control1, control2, end) in half { path.addCurve(to: end, control1: control1, control2: control2) }
        for (index, (control1, control2, _)) in half.enumerated().reversed() {
            let end = index == 0 ? CGPoint.zero : half[index - 1].2
            path.addCurve(to: mirrored(end), control1: mirrored(control2), control2: mirrored(control1))
        }
        path.closeSubpath()
        return path
    }()
}
