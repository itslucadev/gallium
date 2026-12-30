import Store
import SwiftUI

/// A key is typed once, checked, and then only lives in the Keychain. It is never shown again.
struct KeyRow: View {
    let setup: SetupModel
    let name: SecretName
    let title: LocalizedStringResource
    @State private var text = ""

    private var isChecking: Bool { setup.keyChecks[name] == .checking }
    private var problem: LocalizedStringResource? {
        if case .failed(let reason) = setup.keyChecks[name] { reason } else { nil }
    }

    var body: some View {
        LabeledContent {
            HStack {
                if setup.savedKeys.contains(name) {
                    StatusLabel(text: .ui("settings.key.saved"), isGood: true)
                    Button {
                        setup.remove(name)
                    } label: {
                        Text(ui: "key.remove")
                    }
                } else {
                    SecureField(text: $text, prompt: Text(ui: "settings.key.paste")) { Text(resource: title) }
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .disabled(isChecking)
                        .onSubmit(save)
                        .accessibilityIdentifier("key.\(name.rawValue)")
                    Button(action: save) { Text(ui: "settings.key.save") }
                        .fixedSize()
                        .disabled(text.isEmpty || isChecking)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: Space.hair) {
                RowLabel(title: title, problem: problem)
                if isChecking { WaitingLabel(text: .ui("check.running")).font(.subheadline) }
            }
        }
    }

    private func save() {
        guard !text.isEmpty, !isChecking else { return }
        let key = text
        Task { if await setup.save(key, as: name) { text = "" } }
    }
}
