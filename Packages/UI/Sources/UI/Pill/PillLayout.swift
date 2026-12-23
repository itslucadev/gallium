import AppKit
import SwiftUI

/// How the parts of the pill are arranged. The orb is always there; line and action widen its circle to a capsule, and
/// the two switches come out of it as drops, one on each side, so that the orb stays where it is under the pointer.
struct PillLayout<Orb: View, Line: View, Action: View, Microphone: View, Voice: View>: View {
    /// Nil while there is nothing to read.
    let lineWidth: CGFloat?
    let showsSwitches: Bool
    @ViewBuilder let orb: Orb
    @ViewBuilder let line: Line
    @ViewBuilder let action: Action
    @ViewBuilder let microphone: Microphone
    @ViewBuilder let voice: Voice
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        row {
            HStack(spacing: 0) {
                orb.frame(width: PillMetrics.height, height: PillMetrics.height)
                if let lineWidth {
                    HStack(spacing: 0) {
                        line.frame(width: lineWidth, height: PillMetrics.height)
                        action.frame(width: PillMetrics.height, height: PillMetrics.height)
                    }
                    .transition(.opacity)
                }
            }
        } microphone: {
            microphone.frame(width: PillMetrics.drop, height: PillMetrics.drop)
        } voice: {
            voice.frame(width: PillMetrics.drop, height: PillMetrics.drop)
        }
        // The glass lies behind the whole row: a container draws its glass over everything else inside it.
        .background {
            GlassEffectContainer(spacing: 10) {
                row {
                    Color.clear.frame(width: mainWidth, height: PillMetrics.height).glass(.capsule)
                } microphone: {
                    Color.clear.frame(width: PillMetrics.drop, height: PillMetrics.drop).glass(.circle)
                } voice: {
                    Color.clear.frame(width: PillMetrics.drop, height: PillMetrics.drop).glass(.circle)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private var mainWidth: CGFloat { PillMetrics.height + (lineWidth.map { $0 + PillMetrics.height } ?? 0) }

    private func row(
        @ViewBuilder main: () -> some View, @ViewBuilder microphone: () -> some View,
        @ViewBuilder voice: () -> some View
    ) -> some View {
        HStack(spacing: PillMetrics.gap) {
            if showsSwitches { microphone().transition(entrance(from: .trailing)) }
            main()
            if showsSwitches { voice().transition(entrance(from: .leading)) }
        }
    }

    private func entrance(from side: UnitPoint) -> AnyTransition {
        reducesMotion ? .opacity : .scale(scale: 0.4, anchor: side).combined(with: .opacity)
    }
}

enum PillMetrics {
    static let height: CGFloat = 44
    static let orb: CGFloat = 27
    /// Diameter of the glass around a switch.
    static let drop: CGFloat = 36
    static let gap: CGFloat = 6
    static let button: CGFloat = 28
    static let fontSize: CGFloat = 13
    static let lineWidths: ClosedRange<CGFloat> = 60...264

    static func lineWidth(for text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let width = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 6
        return min(max(width, lineWidths.lowerBound), lineWidths.upperBound)
    }
}
