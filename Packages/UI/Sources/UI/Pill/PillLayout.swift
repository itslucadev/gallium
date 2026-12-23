import AppKit
import SwiftUI

/// How the parts of the pill are arranged. The bare orb is always there; the line comes out of it to the right, and the
/// two switches appear at both ends.
struct PillLayout<Orb: View, Line: View, Microphone: View, Voice: View>: View {
    let showsLine: Bool
    let showsSwitches: Bool
    @ViewBuilder let orb: Orb
    @ViewBuilder let line: Line
    @ViewBuilder let microphone: Microphone
    @ViewBuilder let voice: Voice
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        // No container around the glass: it would draw over the orb.
        HStack(spacing: PillMetrics.gap) {
            if showsSwitches {
                microphone.frame(width: PillMetrics.drop, height: PillMetrics.drop)
                    .smallGlass(.circle).transition(entrance(from: .trailing))
            }
            orb.frame(width: PillMetrics.height, height: PillMetrics.height)
            if showsLine {
                line.frame(height: PillMetrics.drop).smallGlass(.capsule).transition(entrance(from: .leading))
            }
            if showsSwitches {
                voice.frame(width: PillMetrics.drop, height: PillMetrics.drop)
                    .smallGlass(.circle).transition(entrance(from: .leading))
            }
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
    static let lineWidths: ClosedRange<CGFloat> = 16...264

    /// Room for typing.
    static let typingWidth: CGFloat = 264

    static func lineWidth(for text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let width = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 6
        return min(max(width, lineWidths.lowerBound), lineWidths.upperBound)
    }
}
