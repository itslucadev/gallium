import Core
import Session
import SwiftUI

/// Asks before something that cannot be undone. No is the prominent, safe answer and also what happens by itself.
struct ConfirmationCard: View {
    let confirmation: Confirmation
    let shown: Date
    let answerBy: Date?
    let wasYesIgnored: Bool
    /// Why, if it was the voice.
    let voiceDoubt: VoiceDoubt?
    /// From when on yes counts; nil until the whole target was visible.
    let agreeFrom: Date?
    /// The key combination for yes; nil while it is off.
    let agreeKeys: String?
    let talkKeys: String
    let sawTarget: () -> Void
    let agree: () -> Void
    let decline: () -> Void

    private static let maxTargetHeight: CGFloat = 116
    @State private var progress = ReadingProgress()
    /// Stays set after reading, so that the buttons below keep their place.
    @State private var needsScrolling = false

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            CardHeader(symbol: confirmation.kind.symbol, title: confirmation.kind.question)
                .padding(.horizontal, Space.hair)
            target
            if needsScrolling {
                Label {
                    Text(ui: "confirm.more").fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "arrow.down")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.amberInk)
                .padding(.horizontal, Space.hair)
                .opacity(agreeFrom == nil ? 1 : 0)
                .accessibilityHidden(agreeFrom != nil)
                .accessibilityIdentifier("confirmation.more")
            }
            if wasYesIgnored {
                Text(resource: voiceDoubt.aboutYes(talkKeys: talkKeys))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.amberInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.hair)
            }
            HStack(spacing: Space.small) {
                TimelineView(.animation(minimumInterval: reducesMotion ? 1 : 1.0 / 30)) { context in
                    DeclineButton(left: left(at: context.date), share: share(at: context.date), action: decline)
                }
                AgreeButton(label: confirmation.kind.agree, keys: agreeKeys, armed: agreeFrom, action: agree)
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
            FittingScrollView(maxHeight: Self.maxTargetHeight) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("confirmation.target")
                    if let app = confirmation.app {
                        Text(ui: "confirm.in \(ShownTarget.text(AppNames.name(of: app)))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onScrollGeometryChange(for: Seen.self) {
                Seen(top: $0.visibleRect.minY, bottom: $0.visibleRect.maxY, height: $0.contentSize.height)
            } action: { _, seen in
                if seen.height > Self.maxTargetHeight { needsScrolling = true }
                if progress.see(from: seen.top, to: seen.bottom, of: seen.height) { sawTarget() }
            }
        }
        .padding(Space.medium)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: Radius.inCard, style: .continuous))
    }

    private struct Seen: Equatable {
        let top, bottom, height: CGFloat
    }

    private var name: String {
        let text = ShownTarget.text(confirmation.target)
        return text.isEmpty ? LocalizedStringResource.ui("confirm.unnamed").string : text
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

/// Makes text from another app safe to show: one paragraph, in which every invisible or direction-changing character
/// is a visible mark, so that it cannot read differently from what it is.
enum ShownTarget {
    static func text(_ target: String) -> String {
        let scalars = Array(target.unicodeScalars)
        var shown = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if scalar.properties.isWhitespace {
                shown.append(" ")
            } else if isHidden(scalar), !isPartOfEmoji(index, in: scalars) {
                shown.append("\u{FFFD}")
            } else {
                shown.append(scalar)
            }
        }
        return String(shown).split(separator: " ").joined(separator: " ")
    }

    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        // An empty Braille cell looks like a space.
        if scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}" { return true }
        switch scalar.properties.generalCategory {
        case .control, .format, .privateUse, .unassigned, .surrogate: return true
        default: return false
        }
    }

    /// The joiner and the color mark belong to many emoji; anywhere else they only hide something.
    private static func isPartOfEmoji(_ index: Int, in scalars: [Unicode.Scalar]) -> Bool {
        func isEmoji(_ index: Int) -> Bool {
            scalars.indices.contains(index) && scalars[index].properties.isEmoji && !scalars[index].isASCII
        }
        let follows =
            isEmoji(index - 1) || index > 1 && scalars[index - 1] == "\u{FE0F}" && isEmoji(index - 2)
        switch scalars[index] {
        case "\u{FE0F}": return isEmoji(index - 1)
        case "\u{200D}": return follows && isEmoji(index + 1)
        default: return false
        }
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
    let keys: String?
    let armed: Date?
    let action: () -> Void
    @State private var isPressed = false
    @State private var isHovered = false

    private var hint: LocalizedStringResource {
        if armed == nil { return .ui("confirm.more") }
        return keys.map { .ui("confirm.agree.hint \($0)") } ?? .ui("confirm.agree.click")
    }

    var body: some View {
        HStack(spacing: Space.small) {
            Text(resource: label).font(.system(size: 13, weight: .semibold))
            if let keys { Text(verbatim: keys).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
        }
        .opacity(armed == nil ? 0.35 : 1)
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .background(
            .primary.opacity(isPressed ? 0.2 : isHovered ? 0.15 : 0.09),
            in: .rect(cornerRadius: Radius.inCard, style: .continuous)
        )
        .accessibilityHidden(true)
        .overlay {
            DeviceButton(
                label: label.string, help: hint.string,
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
