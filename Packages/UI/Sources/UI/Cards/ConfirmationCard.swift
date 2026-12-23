import Core
import SwiftUI

/// Asks before something that cannot be undone. No is the prominent, safe answer and also what happens by itself.
struct ConfirmationCard: View {
    let confirmation: Confirmation
    let shown: Date
    let answerBy: Date?
    let wasYesIgnored: Bool
    /// The key combination for yes.
    let agreeKeys: String
    let talkKeys: String
    let answer: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            CardHeader(symbol: confirmation.kind.symbol, title: confirmation.kind.question)
                .padding(.horizontal, Space.hair)
            target
            if wasYesIgnored {
                Text(ui: "confirm.yesIgnored \(talkKeys)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.amberInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.hair)
            }
            HStack(spacing: Space.small) {
                TimelineView(.animation(minimumInterval: reducesMotion ? 1 : 1.0 / 30)) { context in
                    DeclineButton(left: left(at: context.date), share: share(at: context.date)) { answer(false) }
                }
                AgreeButton(label: confirmation.kind.agree, keys: agreeKeys, armed: shown + 0.6) { answer(true) }
            }
        }
        .padding(Space.medium)
        .padding(.top, 2)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(resource: confirmation.kind.question))
    }

    /// What exactly, and where. Comes from another app, so it is shown as plain text.
    private var target: some View {
        HStack(alignment: .center, spacing: 10) {
            if let app = confirmation.app, let icon = AppNames.icon(of: app) {
                Image(nsImage: icon).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: ShownTarget.text(confirmation.target))
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .help(Text(verbatim: ShownTarget.text(confirmation.target)))
                    .accessibilityIdentifier("confirmation.target")
                if let app = confirmation.app {
                    Text(ui: "confirm.in \(AppNames.name(of: app))").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.medium)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: Radius.inCard, style: .continuous))
    }

    private func left(at date: Date) -> Int? {
        answerBy.map { max(0, Int($0.timeIntervalSince(date).rounded(.up))) }
    }

    private func share(at date: Date) -> Double {
        guard let answerBy else { return 1 }
        let total = max(answerBy.timeIntervalSince(shown), 1)
        return min(max(answerBy.timeIntervalSince(date) / total, 0), 1)
    }
}

/// Makes text from another app safe to show: one line, no invisible or direction-changing characters that could make
/// it read differently from what it is.
enum ShownTarget {
    static func text(_ target: String) -> String {
        let visible = target.unicodeScalars.map { scalar -> Character in
            if scalar.properties.isWhitespace { return " " }
            switch scalar.properties.generalCategory {
            // A joiner inside an emoji looks harmless but hides as well anywhere else.
            case .control, .format, .privateUse, .unassigned, .surrogate:
                return scalar == "\u{200D}" ? "\u{200D}" : "\u{FFFD}"
            default: return Character(scalar)
            }
        }
        return String(visible).split(separator: " ").joined(separator: " ")
    }
}

/// No, with the time running out inside it.
private struct DeclineButton: View {
    let left: Int?
    let share: Double
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(ui: "confirm.decline")
                if let left { Text(verbatim: "\(left)").monospacedDigit().opacity(0.65).accessibilityHidden(true) }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.onAmber)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background {
                GeometryReader { space in
                    Color.amber.opacity(0.62)
                    Color.amber.frame(width: space.size.width * share)
                }
            }
            .brightness(isHovered ? 0.05 : 0)
            .clipShape(.rect(cornerRadius: Radius.inCard, style: .continuous))
            .contentShape(.rect(cornerRadius: Radius.inCard, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.touch, value: isHovered)
        .accessibilityLabel(Text(ui: "confirm.decline"))
        .accessibilityValue(left.map { Text(ui: "confirm.left \($0)") } ?? Text(verbatim: ""))
        .accessibilityIdentifier("confirmation.decline")
    }
}

/// Yes. Only the user's own mouse can press it, see `DeviceButton`.
private struct AgreeButton: View {
    let label: LocalizedStringResource
    let keys: String
    let armed: Date
    let action: () -> Void
    @State private var isPressed = false
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: Space.small) {
            Text(resource: label).font(.system(size: 13, weight: .semibold))
            Text(verbatim: keys).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .background(
            .primary.opacity(isPressed ? 0.2 : isHovered ? 0.15 : 0.09),
            in: .rect(cornerRadius: Radius.inCard, style: .continuous)
        )
        .accessibilityHidden(true)
        .overlay {
            DeviceButton(
                label: label.string, help: LocalizedStringResource.ui("confirm.agree.hint \(keys)").string,
                identifier: "confirmation.agree", armed: armed, isPressed: $isPressed, action: action)
        }
        .onHover { isHovered = $0 }
        .animation(.touch, value: isHovered)
        .animation(.touch, value: isPressed)
    }
}

extension Confirmation.Kind {
    var question: LocalizedStringResource {
        switch self {
        case .send: .ui("confirm.send.question")
        case .delete: .ui("confirm.delete.question")
        case .buy: .ui("confirm.buy.question")
        case .pay: .ui("confirm.pay.question")
        case .close: .ui("confirm.close.question")
        case .other: .ui("confirm.other.question")
        }
    }

    var agree: LocalizedStringResource {
        switch self {
        case .send: .ui("confirm.send.agree")
        case .delete: .ui("confirm.delete.agree")
        case .buy: .ui("confirm.buy.agree")
        case .pay: .ui("confirm.pay.agree")
        case .close: .ui("confirm.close.agree")
        case .other: .ui("confirm.other.agree")
        }
    }

    var symbol: String {
        switch self {
        case .send: "paperplane.fill"
        case .delete: "trash.fill"
        case .buy: "cart.fill"
        case .pay: "creditcard.fill"
        case .close: "xmark.circle.fill"
        case .other: "exclamationmark.shield.fill"
        }
    }
}
