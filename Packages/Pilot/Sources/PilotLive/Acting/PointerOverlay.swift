import AppKit
import SwiftUI

/// Gallium's own pointer, so that the user can tell its actions from theirs. Points as in `InputEvent`.
protocol PointerShowing: Sendable {
    /// Moves there and returns once it has arrived.
    func show(at point: CGPoint) async
    func press() async
    func hide() async
}

/// Draws the pointer in a window that takes no clicks and no focus. Screenshots leave it out like every window of
/// Gallium.
@MainActor final class PointerOverlay: PointerShowing {
    private static let size = CGSize(width: 56, height: 56)
    private static let travel = 0.22

    private var panel: NSPanel?
    private lazy var model = PointerModel()

    nonisolated init() {}

    func show(at point: CGPoint) async {
        let isNew = panel?.isVisible != true
        let panel = panel ?? makePanel()
        self.panel = panel
        let origin = Self.origin(for: point, mainScreenHeight: NSScreen.screens.first?.frame.height ?? 0)
        if isNew || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrameOrigin(origin)
            panel.orderFrontRegardless()
            return
        }
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.travel
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            panel.animator().setFrameOrigin(origin)
        }
    }

    func press() async { model.presses += 1 }

    func hide() async { panel?.orderOut(nil) }

    /// AppKit counts from the bottom of the main screen. The tip of the arrow sits in the middle of the window.
    static func origin(for point: CGPoint, mainScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x - size.width / 2, y: mainScreenHeight - point.y - size.height / 2)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        panel.contentView = NSHostingView(rootView: PointerView(model: model))
        return panel
    }
}

@MainActor @Observable final class PointerModel {
    var presses = 0
}

struct PointerView: View {
    let model: PointerModel

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white, lineWidth: 2)
                .shadow(color: .black.opacity(0.4), radius: 1)
                .phaseAnimator([1, 0.35, 1], trigger: model.presses) { circle, phase in
                    circle.scaleEffect(phase == 1 ? 1 : phase).opacity(phase == 1 ? 0 : 1)
                } animation: { _ in
                    .easeOut(duration: 0.14)
                }
                .frame(width: 34, height: 34)
            PointerShape()
                .fill(LinearGradient(colors: [.white, Color(white: 0.62)], startPoint: .topLeading, endPoint: .bottom))
                .stroke(.black.opacity(0.75), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
                .frame(width: 18, height: 22)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                .offset(x: 9, y: 11)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// A rounded drop with its tip in the top left corner.
private struct PointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.height * 0.62),
            control: CGPoint(x: rect.width * 0.62, y: rect.height * 0.2))
        path.addQuadCurve(
            to: CGPoint(x: rect.width * 0.3, y: rect.maxY),
            control: CGPoint(x: rect.width * 0.55, y: rect.height * 0.68))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: rect.width * 0.02, y: rect.height * 0.5))
        path.closeSubpath()
        return path
    }
}
