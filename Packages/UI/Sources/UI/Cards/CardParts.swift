import SwiftUI

enum CardMetrics {
    static let width: CGFloat = 380
    static let maxTextHeight: CGFloat = 340
}

extension View {
    /// A glass card below the pill.
    func card() -> some View {
        frame(width: CardMetrics.width, alignment: .leading)
            .glass(.rect(cornerRadius: Radius.card, style: .continuous))
    }
}

/// As tall as its content, up to a limit; then it scrolls.
struct FittingScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                height = $0
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(height, 1), maxHeight))
    }
}

/// A mark, a headline and a sentence.
struct CardHeader: View {
    let symbol: String
    let title: LocalizedStringResource
    var message: LocalizedStringResource?
    var tint = Color.amberInk

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(resource: title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let message {
                    Text(resource: message)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
