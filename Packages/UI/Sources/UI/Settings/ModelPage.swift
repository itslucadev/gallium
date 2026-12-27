import Models
import SwiftUI

struct ModelPage: View {
    @Bindable var setup: SetupModel
    let localModel: LocalModelSetup
    /// Looking again leaves the old result in place, so this shows that something happens.
    @State private var isLooking = false

    var body: some View {
        Form {
            Section {
                picker
                if let provider = setup.provider {
                    access(provider)
                    name(provider)
                }
                status
            } header: {
                Text(ui: "model.title")
            }
            if setup.provider?.id != ModelProvider.openRouter.id {
                Section {
                    openRouterKey
                    NoteRow(text: .ui("quick.note"))
                } header: {
                    Text(ui: "keys.decision.title")
                }
            }
            LocalModelSection(model: localModel)
        }
        .task { await setup.findAgents() }
    }

    private var picker: some View {
        Picker(
            selection: Binding {
                setup.provider?.id
            } set: { id in
                if let provider = ModelProvider.all.first(where: { $0.id == id }) { setup.choose(provider) }
            }
        ) {
            if setup.provider == nil { Text(ui: "model.none").tag(String?.none) }
            ForEach(ModelProvider.all) { Text(resource: item($0)).tag(Optional($0.id)) }
        } label: {
            RowLabel(title: .ui("voice.provider"), note: setup.provider?.caution)
        }
        .accessibilityIdentifier("model.provider")
    }

    /// The name, and for the ones not chosen what is missing. For the chosen one the status says it.
    private func item(_ provider: ModelProvider) -> LocalizedStringResource {
        guard provider.id != setup.provider?.id else { return provider.title }
        return switch setup.agents[provider.id] {
        case .signedOut: .ui("model.item.signedOut \(provider.name)")
        case .notInstalled: .ui("model.item.absent \(provider.name)")
        case .ready, nil: provider.title
        }
    }

    @ViewBuilder private func access(_ provider: ModelProvider) -> some View {
        if provider.id == ModelProvider.custom.id {
            LabeledContent {
                HStack {
                    TextField(text: $setup.address, prompt: Text(verbatim: "https://api.example.com/v1")) {
                        Text(ui: "model.address")
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(setup.useAddress)
                    .accessibilityIdentifier("model.address")
                    Button(action: setup.useAddress) { Text(ui: "model.address.check") }
                        .fixedSize()
                        .disabled(setup.address.isEmpty)
                }
            } label: {
                Text(ui: "model.address")
            }
            KeyRow(setup: setup, name: .customAPI, title: .ui("settings.key.optional"))
        } else if !provider.isAgent {
            openRouterKey
        }
    }

    private var openRouterKey: some View {
        KeyRow(setup: setup, name: .openRouter, title: .ui("settings.key \("OpenRouter")"))
    }

    @ViewBuilder private func name(_ provider: ModelProvider) -> some View {
        let chosen = setup.choices.model?.model
        if !setup.modelNames.isEmpty {
            Picker(selection: Binding(get: { chosen }, set: setup.chooseModel)) {
                Text(ui: "model.default \(provider.defaultModel ?? "-")").tag(String?.none)
                if let chosen, !setup.modelNames.contains(chosen) { Text(verbatim: chosen).tag(Optional(chosen)) }
                ForEach(setup.modelNames, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
            } label: {
                Text(ui: "model.name")
            }
            .accessibilityIdentifier("model.name")
        } else if let name = chosen ?? provider.defaultModel {
            LabeledContent {
                Text(verbatim: name)
            } label: {
                Text(ui: "model.name")
            }
        }
    }

    @ViewBuilder private var status: some View {
        let status = ModelStatus(
            provider: setup.provider, agent: setup.provider.flatMap { setup.agents[$0.id] }, check: setup.modelCheck,
            isLooking: isLooking)
        if status != .open {
            LabeledContent {
                HStack {
                    if status == .checking {
                        WaitingLabel(text: .ui("check.running"))
                    } else {
                        StatusLabel(text: status.text, isGood: status.isReady)
                    }
                    if status.canCheckAgain {
                        Button(action: lookAgain) { Text(ui: "model.checkAgain") }
                            .accessibilityIdentifier("model.checkAgain")
                    }
                }
            } label: {
                Text(ui: "model.status")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("model.status")
        }
        // The next step, or why an address or key does not work.
        if status.canCheckAgain, case .failed(let reason) = setup.modelCheck { NoteRow(text: reason) }
    }

    private func lookAgain() {
        isLooking = true
        Task {
            await setup.findAgents()
            isLooking = false
        }
    }
}

/// What the page says about the chosen provider.
enum ModelStatus: Equatable {
    /// Nothing to say yet: no provider, address or key.
    case open
    case checking
    case ready(Billing)
    case signedOut, notInstalled
    /// The address or the service did not accept the check.
    case failed

    init(provider: ModelProvider?, agent: AgentStatus?, check: SetupModel.Check, isLooking: Bool = false) {
        guard let provider else {
            self = .open
            return
        }
        if isLooking {
            self = .checking
        } else if provider.isAgent {
            self =
                switch agent {
                case nil: .checking
                case .ready(let billing): .ready(billing)
                case .signedOut: .signedOut
                case .notInstalled: .notInstalled
                }
        } else {
            self =
                switch check {
                case .open: .open
                case .checking: .checking
                case .ready(let billing): .ready(billing)
                case .failed: .failed
                }
        }
    }

    var isReady: Bool { if case .ready = self { true } else { false } }
    var canCheckAgain: Bool { [.signedOut, .notInstalled, .failed].contains(self) }

    var text: LocalizedStringResource {
        switch self {
        case .open: .ui("model.none")
        case .checking: .ui("check.running")
        case .ready(.plan): .ui("model.ready.plan")
        case .ready(.metered): .ui("model.ready.metered")
        case .ready(.free): .ui("model.ready.free")
        case .signedOut: .ui("model.signedOut")
        case .notInstalled: .ui("model.absent")
        case .failed: .ui("model.failed")
        }
    }
}
