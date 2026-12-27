import Core
import Models
import Store
import SwiftUI

/// The ways to a main model, with what is installed and signed in on this Mac.
struct ModelPicker: View {
    @Bindable var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            VStack(spacing: 2) {
                ForEach(ModelProvider.all) { provider in
                    row(provider)
                }
            }
            .padding(Space.small)
            .group()
            if let provider = model.provider { details(provider) }
        }
        .animation(.move, value: model.choices.model?.provider)
        .animation(.move, value: model.modelCheck)
        .task { await model.findAgents() }
    }

    private func row(_ provider: ModelProvider) -> some View {
        ChoiceRow(isChosen: model.choices.model?.provider == provider.id) {
            model.choose(provider)
        } content: {
            Text(resource: provider.title).font(.system(size: 13, weight: .semibold))
            Spacer(minLength: Space.small)
            status(provider)
        }
        .accessibilityIdentifier("model.\(provider.id)")
    }

    @ViewBuilder private func status(_ provider: ModelProvider) -> some View {
        Group {
            if provider.isAgent {
                switch model.agents[provider.id] {
                case .ready(let billing):
                    Label {
                        Text(resource: billing.label)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                    }
                    .foregroundStyle(Color.amberInk)
                case .signedOut: Text(ui: "model.signedOut")
                case .notInstalled: Text(ui: "model.absent")
                case nil: ProgressView().controlSize(.mini)
                }
            } else {
                Text(ui: provider.id == ModelProvider.custom.id ? "model.address.kind" : "model.key.kind")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private func details(_ provider: ModelProvider) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if provider.id == ModelProvider.custom.id {
                AddressField(model: model)
                KeyField(model: model, name: .customAPI, prompt: .ui("key.optional"))
            } else if !provider.isAgent {
                KeyField(model: model, name: .openRouter, prompt: .ui("key.prompt \(provider.name)"))
            }
            if !model.modelNames.isEmpty { names(provider) }
            CheckLine(check: model.modelCheck)
            if case .failed = model.modelCheck {
                Button {
                    Task { await model.findAgents() }
                } label: {
                    Text(ui: "model.checkAgain")
                }
                .buttonStyle(.secondary)
            }
            if let caution = provider.caution {
                Text(resource: caution).font(.system(size: 12)).foregroundStyle(Color.amberInk)
            }
            Text(resource: provider.dataUse)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.hair)
    }

    private func names(_ provider: ModelProvider) -> some View {
        Picker(
            selection: Binding {
                model.choices.model?.model
            } set: {
                model.chooseModel($0)
            }
        ) {
            Text(ui: "model.default \(provider.defaultModel ?? "-")").tag(String?.none)
            if let chosen = model.choices.model?.model, !model.modelNames.contains(chosen) {
                Text(verbatim: chosen).tag(Optional(chosen))
            }
            ForEach(model.modelNames, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
        } label: {
            Text(ui: "model.name")
        }
        .font(.system(size: 13))
    }
}

/// One of several choices, chosen by clicking anywhere in the row.
struct ChoiceRow<Content: View>: View {
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle()
                    .strokeBorder(isChosen ? Color.amber : .primary.opacity(0.25), lineWidth: isChosen ? 5 : 1.5)
                    .frame(width: 16, height: 16)
                content
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(
                isChosen ? Color.amber.opacity(0.13) : .primary.opacity(isHovered ? 0.05 : 0),
                in: .rect(cornerRadius: Radius.inGroup, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.touch, value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// How a check went.
struct CheckLine: View {
    let check: SetupModel.Check

    var body: some View {
        switch check {
        case .open: EmptyView()
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(ui: "check.running")
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
        case .ready:
            Label {
                Text(ui: "check.ready")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.amberInk)
        case .failed(let reason):
            Label {
                Text(resource: reason).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.failure)
        }
    }
}

extension Color {
    static let failure = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 0.52, blue: 0.44, alpha: 1)
                : NSColor(srgbRed: 0.74, green: 0.12, blue: 0.06, alpha: 1)
        })
}

/// A field in Gallium's look.
struct FieldFrame: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, Space.medium)
            .frame(height: 32)
            .background(.primary.opacity(0.06), in: .capsule)
            .overlay {
                Capsule()
                    .strokeBorder(isFocused ? Color.amber : .primary.opacity(0.10), lineWidth: isFocused ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .animation(.touch, value: isFocused)
    }
}

/// A key is typed here once, checked, and then only lives in the Keychain. It is never shown again.
struct KeyField: View {
    let model: SetupModel
    let name: SecretName
    let prompt: LocalizedStringResource
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Space.small) {
                if model.savedKeys.contains(name) {
                    Label {
                        Text(ui: "key.saved")
                    } icon: {
                        Image(systemName: "key.fill")
                    }
                    .font(.system(size: 13))
                    .frame(height: 32)
                    Spacer(minLength: Space.small)
                    Button {
                        model.remove(name)
                    } label: {
                        Text(ui: "key.remove")
                    }.buttonStyle(.secondary)
                } else {
                    SecureField(text: $text) { Text(resource: prompt) }
                        .focused($isFocused)
                        .modifier(FieldFrame(isFocused: isFocused))
                        .onSubmit(save)
                        .accessibilityIdentifier("key.\(name.rawValue)")
                    Button(action: save) { Text(ui: "key.save") }
                        .buttonStyle(.secondary)
                        .disabled(text.isEmpty || model.keyChecks[name] == .checking)
                }
            }
            if let check = model.keyChecks[name], !check.isReady { CheckLine(check: check) }
        }
    }

    private func save() {
        let key = text
        Task { if await model.save(key, as: name) { text = "" } }
    }
}

private struct AddressField: View {
    @Bindable var model: SetupModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.small) {
            TextField(text: $model.address, prompt: Text(verbatim: "https://api.example.com/v1")) {
                Text(ui: "model.address")
            }
            .focused($isFocused)
            .modifier(FieldFrame(isFocused: isFocused))
            .onSubmit(model.useAddress)
            Button(action: model.useAddress) { Text(ui: "model.address.check") }
                .buttonStyle(.secondary)
                .disabled(model.address.isEmpty)
        }
    }
}
