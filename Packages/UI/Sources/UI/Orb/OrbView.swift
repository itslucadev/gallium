import AppKit
import Core
import QuartzCore
import SwiftUI

/// How loud the voice is that the orb follows, 0 to 1. Read once per frame, so a change redraws no view.
@MainActor
public final class OrbLevel {
    public var value: Float = 0
    public init() {}
}

/// The orb. Everything about its look is behind this view; ADR 0001 only changes the files in this folder.
struct OrbView: View {
    let state: AppState
    /// Gray instead of amber: Gallium cannot hear or work.
    var isUnable = false
    var level: OrbLevel?
    /// Diameter of the resting drop. The halo reaches beyond the frame.
    var size: CGFloat = 28

    /// The canvas shows more than the drop, so that lobes and halo are not cut off.
    private static let canvas: CGFloat = 1.794

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @Environment(\.drawsStillOrb) private var isPicture

    var body: some View {
        let edge = (size * Self.canvas).rounded()
        Group {
            if OrbRenderer.shared == nil {
                PlainDrop(state: state, isUnable: isUnable).frame(width: size, height: size)
            } else if isPicture {
                StillOrb(
                    state: state, isUnable: isUnable, level: level?.value ?? 0, edge: edge,
                    hasHalo: !reducesTransparency)
            } else {
                MovingOrb(
                    state: state, isUnable: isUnable, level: level, isStill: reducesMotion,
                    hasHalo: !reducesTransparency)
            }
        }
        .frame(width: edge, height: edge)
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// Draws the orb as an image, for pictures of a view.
    @Entry var drawsStillOrb = false
}

private struct StillOrb: View {
    let state: AppState
    let isUnable: Bool
    let level: Float
    let edge: CGFloat
    let hasHalo: Bool
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let image = OrbRenderer.shared?.image(uniforms, pixels: Int(edge * scale)) {
            Image(decorative: image, scale: scale)
        }
    }

    private var uniforms: OrbUniforms {
        var motion = OrbMotion(state: state, isUnable: isUnable)
        motion.advance(by: 1, level: level, isStill: false)
        return motion.uniforms(isStill: false, hasHalo: hasHalo)
    }
}

/// Without Metal: a drop in the color of the state.
private struct PlainDrop: View {
    let state: AppState
    let isUnable: Bool

    var body: some View {
        let look = OrbLook.of(state, isUnable: isUnable)
        Circle().fill(
            RadialGradient(
                colors: [color(look.coreHigh), color(look.coreLow), color(look.fold)],
                center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: 24))
    }

    private func color(_ value: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(value.x), green: Double(value.y), blue: Double(value.z))
    }
}

private struct MovingOrb: NSViewRepresentable {
    let state: AppState
    let isUnable: Bool
    let level: OrbLevel?
    let isStill: Bool
    let hasHalo: Bool

    func makeNSView(context: Context) -> OrbCanvas { OrbCanvas(state: state, isUnable: isUnable) }

    func updateNSView(_ view: OrbCanvas, context: Context) {
        view.show(state, isUnable: isUnable, level: level, isStill: isStill, hasHalo: hasHalo)
    }

    static func dismantleNSView(_ view: OrbCanvas, coordinator: ()) { view.stop() }
}

/// Draws only while it can be seen and something changes.
final class OrbCanvas: NSView {
    /// More pixels cost time and cannot be seen in something this soft.
    private static let maxPixels: CGFloat = 640
    /// Frames per second while a small orb rests: its outline then moves by a third of a pixel from one to the next.
    /// Displays with 60 and 120 Hz can both show this rate evenly.
    private static let restingRate: Float = 20
    /// In a larger orb, as in the onboarding, the same motion covers more pixels and would be seen to step.
    private static let largestResting: CGFloat = 64

    private let metalLayer = CAMetalLayer()
    private var motion: OrbMotion
    private var level: OrbLevel?
    private var isStill = false
    private var hasHalo = true
    private var isResting = false
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    private var occlusion: (any NSObjectProtocol)?

    init(state: AppState, isUnable: Bool) {
        motion = OrbMotion(state: state, isUnable: isUnable)
        super.init(frame: .zero)
        metalLayer.device = OrbRenderer.shared?.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.isOpaque = false
        wantsLayer = true
        layer = metalLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ state: AppState, isUnable: Bool, level: OrbLevel?, isStill: Bool, hasHalo: Bool) {
        // At rest the last frame can be long ago. That time belongs to the old look, or the change would start with a leap.
        if isResting, lastFrame != nil { advance(to: CACurrentMediaTime()) }
        motion.show(state, isUnable: isUnable)
        self.level = level
        self.isStill = isStill
        self.hasHalo = hasHalo
        run()
    }

    func stop() {
        link?.invalidate()
        link = nil
        lastFrame = nil
        isResting = false
        occlusion.map(NotificationCenter.default.removeObserver)
        occlusion = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let window else { return }
        occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.run() } }
        let link = displayLink(target: self, selector: #selector(drawFrame))
        link.add(to: .main, forMode: .common)
        self.link = link
        run()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        resize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize()
    }

    private func resize() {
        let edge = min(bounds.width * (window?.backingScaleFactor ?? 2), Self.maxPixels).rounded()
        guard edge >= 1, metalLayer.drawableSize.width != edge else { return }
        metalLayer.drawableSize = CGSize(width: edge, height: edge)
        run()
    }

    private var canBeSeen: Bool { window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor }

    override func viewDidHide() { run() }
    override func viewDidUnhide() { run() }

    private func run() {
        link?.isPaused = !canBeSeen
        if !canBeSeen { lastFrame = nil }
        setPace()
    }

    /// Slows down at rest and is back at the full rate of the display for everything else.
    private func setPace() {
        let rests = motion.isResting && bounds.width <= Self.largestResting
        guard rests != isResting, let link else { return }
        isResting = rests
        link.preferredFrameRateRange =
            rests
            ? CAFrameRateRange(minimum: Self.restingRate, maximum: Self.restingRate, preferred: Self.restingRate)
            : .default
    }

    @objc private func drawFrame(_ link: CADisplayLink) {
        guard canBeSeen else { return run() }
        let elapsed = advance(to: link.timestamp)
        OrbRenderer.shared?.draw(motion.uniforms(isStill: isStill, hasHalo: hasHalo), on: metalLayer)
        if elapsed > 0, motion.isSettled(isStill: isStill) {
            link.isPaused = true
            lastFrame = nil
        }
        setPace()
    }

    @discardableResult private func advance(to now: CFTimeInterval) -> CFTimeInterval {
        // The first frame after a break continues where the last one was. At rest, frames are further apart than usual.
        let elapsed = lastFrame.map { min(max(now - $0, 0), isResting ? 0.1 : 0.05) } ?? 0
        lastFrame = max(now, lastFrame ?? now)
        // A voice that has just begun does not count for the time before it.
        motion.advance(by: Float(elapsed), level: isResting ? 0 : level?.value ?? 0, isStill: isStill)
        return elapsed
    }
}
