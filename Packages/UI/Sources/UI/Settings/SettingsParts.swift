import SwiftUI

/// A coloured tile with a filled white symbol, 24 pt in the sidebar.
struct IconTile: View {
    /// From top to bottom.
    struct Colors {
        let top: Color
        let bottom: Color

        static let gray = Colors(top: Color(hex: 0x8A8A8E), bottom: Color(hex: 0x5E5E62))
        static let darkGray = Colors(top: Color(hex: 0x6A6A6E), bottom: Color(hex: 0x3E3E42))
        static let orange = Colors(top: Color(hex: 0xFFA63A), bottom: Color(hex: 0xF26A12))
        static let red = Colors(top: Color(hex: 0xF4567F), bottom: Color(hex: 0xD6234F))
        static let purple = Colors(top: Color(hex: 0x9A5CE6), bottom: Color(hex: 0x6432C4))
        static let blue = Colors(top: Color(hex: 0x2E9BFF), bottom: Color(hex: 0x0A66F5))
        static let lightBlue = Colors(top: Color(hex: 0x3FA9E8), bottom: Color(hex: 0x1677C8))
        static let teal = Colors(top: Color(hex: 0x2DBFA5), bottom: Color(hex: 0x0E8C7A))
    }

    let symbol: String
    let colors: Colors
    var size: CGFloat = 24
    /// Optical size: symbols differ in how much of their box they fill.
    var scale: CGFloat = 0.6

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size / 4, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * scale, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [colors.top, colors.bottom], startPoint: .top, endPoint: .bottom), in: shape
            )
            .overlay { shape.strokeBorder(.white.opacity(0.05), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255)
    }
}

/// The name of a row, with an explanation or a problem below it.
struct RowLabel: View {
    let title: LocalizedStringResource
    var note: LocalizedStringResource?
    /// Takes the place of the note.
    var problem: LocalizedStringResource?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            Text(resource: title)
            if let problem { ProblemRow(text: problem) } else if let note { NoteRow(text: note) }
        }
    }
}

/// A sentence as the last row of a group.
struct NoteRow: View {
    let text: LocalizedStringResource

    var body: some View {
        Text(resource: text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What is wrong, with a symbol, so that it does not depend on color alone.
struct ProblemRow: View {
    let text: LocalizedStringResource

    var body: some View {
        Text("\(Text(Image(systemName: "exclamationmark.triangle.fill")).foregroundStyle(.orange)) \(text.string)")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(resource: text))
    }
}

/// A switch in Gallium's amber. The tint is only on the control: on a whole form it would color every button too.
struct SettingsToggle: View {
    let title: LocalizedStringResource
    var note: LocalizedStringResource?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { RowLabel(title: title, note: note) }.tint(.amber)
    }
}

/// Status with a symbol, so that it does not depend on color alone.
struct StatusLabel: View {
    let text: LocalizedStringResource
    let isGood: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isGood ? .green : .orange)
            Text(resource: text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Something takes a moment.
struct WaitingLabel: View {
    let text: LocalizedStringResource

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(resource: text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
