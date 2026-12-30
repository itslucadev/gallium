import Models
import SwiftUI

/// Which data goes to whom. The same words in onboarding and settings.
struct DataUse: View {
    let model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            part("desktopcomputer", .ui("data.local.title"), .ui("data.local.text"))
            Divider().padding(.leading, 44)
            part(
                "sparkles", .ui("data.model.title \(modelName)"),
                model.provider?.dataUse ?? .ui("data.model.none"))
            Divider().padding(.leading, 44)
            part(
                "bolt", .ui("data.decision.title"),
                model.savedKeys.contains(.openRouter) ? .ui("data.decision.text") : .ui("data.decision.none"))
            Divider().padding(.leading, 44)
            part(
                "speaker.wave.2", .ui("data.voice.title"),
                model.voiceProvider == .elevenLabs ? .ui("data.voice.text") : .ui("data.voice.none"))
        }
        .padding(.vertical, Space.hair)
        .group()
    }

    private var modelName: String { model.provider.map { $0.title.string } ?? "-" }

    private func part(
        _ symbol: String, _ title: LocalizedStringResource, _ text: LocalizedStringResource
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.amberInk)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(resource: title).font(.system(size: 13, weight: .semibold))
                Text(resource: text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.medium)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
