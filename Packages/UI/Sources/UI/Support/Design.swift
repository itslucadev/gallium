import SwiftUI

/// Distances in points. Everything sits on a grid of four.
enum Space {
    static let hair: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let wide: CGFloat = 24
    static let huge: CGFloat = 32
}

/// Corner radii. An inner radius is the outer one minus the distance between them, so that both curves run parallel.
enum Radius {
    static let card: CGFloat = 24
    /// Inside a card with a margin of 12.
    static let inCard: CGFloat = card - Space.medium
    /// A group of rows in a window.
    static let group: CGFloat = 16
    /// Inside a group with a margin of 8.
    static let inGroup: CGFloat = group - Space.small
}

extension Color {
    /// The amber of the orb.
    static let amber = Color(.sRGB, red: 0.96, green: 0.58, blue: 0.13)
    /// Text on amber; white would be too faint.
    static let onAmber = Color(.sRGB, red: 0.17, green: 0.07, blue: 0.01)
    /// Amber as text or symbol: dark enough on white, bright enough on black.
    static let amberInk = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 0.70, blue: 0.29, alpha: 1)
                : NSColor(srgbRed: 0.62, green: 0.30, blue: 0.01, alpha: 1)
        })
}

extension Color {
    /// Its color in light and in dark surroundings, also on glass that changed by itself.
    static func adaptive(light: Double, dark: Double) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, alpha: 1)
            })
    }
}

extension Animation {
    /// Things that move or change size.
    static let move = Animation.spring(response: 0.38, dampingFraction: 0.9)
    /// Hover, press and color.
    static let touch = Animation.easeOut(duration: 0.12)
}

/// Liquid Glass, or a solid fill if the user reduced transparency.
struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    /// Small glass turns light or dark by itself. What lies on it follows only if it is part of the glass.
    var isSmall = false
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if reducesTransparency {
            content
                .background(Color(white: scheme == .dark ? 0.13 : 0.97), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.28), lineWidth: 1).allowsHitTesting(false) }
        } else if isSmall {
            content.glassEffect(.regular, in: shape)
        } else {
            // As a background, so that text on it stays sharp while the glass changes its form.
            content.background { Color.clear.glassEffect(.regular, in: shape) }
        }
    }
}

extension View {
    func glass(_ shape: some InsettableShape) -> some View { modifier(GlassSurface(shape: shape)) }

    /// For content no taller than the pill. Its colors must come from the appearance, not from `colorScheme`, which
    /// does not change with the glass.
    func smallGlass(_ shape: some InsettableShape) -> some View {
        modifier(GlassSurface(shape: shape, isSmall: true))
    }

    /// A quiet surface for a group of rows inside a window.
    func group() -> some View {
        background(.primary.opacity(0.045), in: .rect(cornerRadius: Radius.group, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.group, style: .continuous)
                    .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
