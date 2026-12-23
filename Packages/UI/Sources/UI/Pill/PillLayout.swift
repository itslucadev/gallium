import AppKit
import SwiftUI

/// How the parts of the pill are arranged: a capsule with orb, line and one action, and the two switches as drops of
/// their own beside it. ADR 0001 changes only this file.
struct PillLayout<Orb: View, Line: View, Action: View, Microphone: View, Voice: View>: View {
    let lineWidth: CGFloat
    @ViewBuilder let orb: Orb
    @ViewBuilder let line: Line
    @ViewBuilder let action: Action
    @ViewBuilder let microphone: Microphone
    @ViewBuilder let voice: Voice

    var body: some View {
        row {
            HStack(spacing: 0) {
                orb.frame(width: PillMetrics.height, height: PillMetrics.height)
                line.frame(width: lineWidth, height: PillMetrics.height)
                action.frame(width: PillMetrics.height, height: PillMetrics.height)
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
                    Color.clear.frame(width: lineWidth + 2 * PillMetrics.height, height: PillMetrics.height)
                        .glass(.capsule)
                } microphone: {
                    Color.clear.frame(width: PillMetrics.drop, height: PillMetrics.drop).glass(.circle)
                } voice: {
                    Color.clear.frame(width: PillMetrics.drop, height: PillMetrics.drop).glass(.circle)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func row(
        @ViewBuilder main: () -> some View, @ViewBuilder microphone: () -> some View,
        @ViewBuilder voice: () -> some View
    ) -> some View {
        HStack(spacing: 6) {
            main()
            microphone()
            voice()
        }
    }
}

enum PillMetrics {
    static let height: CGFloat = 44
    static let orb: CGFloat = 27
    /// Diameter of the glass around a switch.
    static let drop: CGFloat = 36
    static let button: CGFloat = 28
    static let fontSize: CGFloat = 13
    private static let lineWidths: ClosedRange<CGFloat> = 132...264
    /// Room for typing.
    static let typingWidth: CGFloat = 264

    static func lineWidth(for text: String, isTyping: Bool) -> CGFloat {
        guard !isTyping else { return typingWidth }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let width = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 6
        return min(max(width, lineWidths.lowerBound), lineWidths.upperBound)
    }
}
