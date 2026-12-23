import SwiftUI

/// The buttons of Gallium's windows and cards.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind {
        /// The one thing to do next.
        case primary
        case secondary
        /// Text only, for ways out.
        case quiet
    }

    let kind: Kind
    var isWide = false

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, isWide: isWide, configuration: configuration)
    }

    private struct Face: View {
        let kind: Kind
        let isWide: Bool
        let configuration: Configuration
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reducesMotion

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: kind == .quiet ? .medium : .semibold))
                .lineLimit(1)
                .foregroundStyle(foreground)
                .padding(.horizontal, kind == .quiet ? Space.small : Space.large)
                .frame(maxWidth: isWide ? .infinity : nil)
                .frame(height: 32)
                .background(background, in: .capsule)
                .contentShape(.capsule)
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reducesMotion ? 0.97 : 1)
                .animation(.touch, value: configuration.isPressed)
                .animation(.touch, value: isHovered)
                .onHover { isHovered = $0 }
        }

        private var foreground: Color {
            switch kind {
            case .primary: .onAmber
            case .secondary: .primary
            case .quiet: isHovered && isEnabled ? .primary : .secondary
            }
        }

        private var background: Color {
            let isActive = isEnabled && (isHovered || configuration.isPressed)
            return switch kind {
            case .primary: isActive ? Color.amber.mix(with: .white, by: 0.14) : .amber
            case .secondary: .primary.opacity(isActive ? 0.14 : 0.08)
            case .quiet: .primary.opacity(isActive ? 0.06 : 0)
            }
        }
    }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static var primary: CapsuleButtonStyle { CapsuleButtonStyle(kind: .primary) }
    static var secondary: CapsuleButtonStyle { CapsuleButtonStyle(kind: .secondary) }
    static var quiet: CapsuleButtonStyle { CapsuleButtonStyle(kind: .quiet) }
}

/// A round button with a symbol. Its name is shown on hover and read by VoiceOver.
struct SymbolButton: View {
    let symbol: String
    let label: LocalizedStringResource
    var size: CGFloat = 28
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: (size * 0.42).rounded(), weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(RoundButtonStyle(size: size))
        .help(Text(resource: label))
        .accessibilityLabel(Text(resource: label))
    }
}

struct RoundButtonStyle: ButtonStyle {
    let size: CGFloat
    /// Drawn inverted on a solid disc.
    var isSolid = false

    func makeBody(configuration: Configuration) -> some View {
        Face(size: size, isSolid: isSolid, configuration: configuration)
    }

    private struct Face: View {
        let size: CGFloat
        let isSolid: Bool
        let configuration: Configuration
        @State private var isHovered = false
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceMotion) private var reducesMotion

        var body: some View {
            configuration.label
                .foregroundStyle(isSolid ? (scheme == .dark ? .black : .white) : Color.primary.opacity(0.78))
                .frame(width: size, height: size)
                .background(disc, in: .circle)
                .contentShape(.circle)
                .scaleEffect(configuration.isPressed && !reducesMotion ? 0.94 : 1)
                .animation(.touch, value: configuration.isPressed)
                .animation(.touch, value: isHovered)
                .onHover { isHovered = $0 }
        }

        private var disc: Color {
            if isSolid { return Color(white: scheme == .dark ? (isHovered ? 1 : 0.94) : (isHovered ? 0.22 : 0.13)) }
            return .primary.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.09 : 0)
        }
    }
}
