import Core
import Foundation
import Hearing
import Models
import Observation
import Store
import Voice

/// Main model, keys, voice and listening, for onboarding and settings alike.
@MainActor
@Observable
final class SetupModel {
    enum Check: Equatable {
        case open, checking
        case ready(Billing)
        case failed(LocalizedStringResource)

        var isReady: Bool { if case .ready = self { true } else { false } }
    }

    enum VoiceList: Equatable {
        case loading
        case loaded([SpokenVoice])
        case failed(LocalizedStringResource)
    }

    private(set) var choices: SetupChoices
    /// Status of every installed agent, by provider.
    private(set) var agents: [String: AgentStatus] = [:]
    /// Whether the chosen main model answers.
    private(set) var modelCheck = Check.open
    /// Models the chosen provider offers.
    private(set) var modelNames: [String] = []
    private(set) var savedKeys: Set<SecretName> = []
    /// Keys being checked, and why one was not accepted.
    private(set) var keyChecks: [SecretName: Check] = [:]
    private(set) var voices: [VoiceProvider: VoiceList] = [:]
    /// The voice that is being played.
    private(set) var previewed: VoiceChoice?
    private(set) var previewProblem: LocalizedStringResource?
    /// What the user types for an own address.
    var address = ""

    @ObservationIgnored let store: any SetupStore
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let services: any SetupServices
    @ObservationIgnored private let catalog: any VoiceCatalog
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var previewing: Task<Void, Never>?
    // Owned here and shared: a view that goes away cancels its own task, and must not leave its failure behind.
    @ObservationIgnored private var finding: Task<Void, Never>?
    @ObservationIgnored private var loading: [VoiceProvider: Task<Void, Never>] = [:]

    init(store: any SetupStore, secrets: any SecretStore, services: any SetupServices, catalog: any VoiceCatalog) {
        self.store = store
        self.secrets = secrets
        self.services = services
        self.catalog = catalog
        choices = store.current
        address = choices.customAddress?.absoluteString ?? ""
        readKeys()
    }

    func change(_ change: @Sendable (inout SetupChoices) -> Void) {
        store.update(change)
        choices = store.current
    }

    private func readKeys() {
        savedKeys = Set(
            SecretName.allCases.filter { name in
                // One that cannot be read is there. Its check then says what is wrong.
                do { return try secrets.secret(name) != nil } catch { return true }
            })
    }

    // MARK: Main model

    var provider: ModelProvider? { ModelProvider.all.first { $0.id == choices.model?.provider } }

    /// Looks for installed agents and takes the first that is ready, if nothing was chosen yet.
    func findAgents() async {
        let task = finding ?? Task { await lookForAgents() }
        finding = task
        await task.value
    }

    private func lookForAgents() async {
        await withTaskGroup(of: (String, AgentStatus?).self) { [services] group in
            for provider in ModelProvider.all where provider.isAgent {
                group.addTask { (provider.id, await services.status(of: provider)) }
            }
            for await (id, status) in group { agents[id] = status }
        }
        if choices.model == nil,
            let ready = ModelProvider.all.first(where: { !$0.isExperimental && isReady(agents[$0.id]) })
        {
            change { $0.model = ModelChoice(provider: ready.id) }
        }
        finding = nil
        checkModelSoon()
        await checking?.value
    }

    private func isReady(_ status: AgentStatus?) -> Bool { if case .ready = status { true } else { false } }

    func choose(_ provider: ModelProvider) {
        guard provider.id != choices.model?.provider else { return }
        let address = provider.id == ModelProvider.custom.id ? choices.customAddress : nil
        change { $0.model = ModelChoice(provider: provider.id, address: address) }
        modelNames = []
        checkModelSoon()
    }

    func chooseModel(_ name: String?) {
        change { $0.model?.model = name }
    }

    func checkModelSoon() {
        checking?.cancel()
        checking = Task { await checkModel() }
    }

    /// Takes over the typed address and checks it. The key belongs to the old address and must never reach a new one.
    func useAddress() {
        let url = typedAddress
        if url != choices.customAddress, savedKeys.contains(.customAPI) { remove(.customAPI) }
        guard !savedKeys.contains(.customAPI) || url == choices.customAddress else { return }
        let model = ModelChoice(provider: ModelProvider.custom.id, model: customModel(at: url), address: url)
        change {
            $0.model = model
            $0.customAddress = url
        }
        modelNames = []
        checkModelSoon()
    }

    /// The model chosen so far, which only this address knows.
    private func customModel(at address: URL?) -> String? {
        guard let model = choices.model, model.provider == ModelProvider.custom.id, model.address == address else {
            return nil
        }
        return model.model
    }

    private var typedAddress: URL? { URL(string: address.trimmingCharacters(in: .whitespaces)) }

    private func checkModel() async {
        guard let choice = choices.model, let provider else {
            modelCheck = .open
            return
        }
        if provider.isAgent {
            switch agents[provider.id] {
            case .ready(let billing): modelCheck = .ready(billing)
            case .signedOut: modelCheck = .failed(provider.signInHelp)
            case .notInstalled, nil: modelCheck = .failed(.ui("model.notInstalled \(provider.name)"))
            }
            if modelCheck.isReady { await loadModels(for: choice) }
            return
        }
        let isCustom = provider.id == ModelProvider.custom.id
        // Without an address or key there is nothing to check and nothing to complain about yet.
        guard isCustom ? choice.address != nil : savedKeys.contains(.openRouter) else {
            modelCheck = .open
            return
        }
        modelCheck = .checking
        let result: Check
        do { result = .ready(try await services.check(choice, newKey: nil)) } catch { result = .failed(text(error)) }
        guard !Task.isCancelled, choices.model?.provider == choice.provider else { return }
        modelCheck = result
        guard result.isReady else { return }
        await loadModels(for: choice)
    }

    private func loadModels(for choice: ModelChoice) async {
        let names = (try? await services.models(for: choice)) ?? []
        // Another provider may be chosen by now. A list that is there is better than none.
        guard !Task.isCancelled, choices.model?.provider == choice.provider, !names.isEmpty else { return }
        modelNames = names
    }

    // MARK: Keys

    /// Checks a key with its service and saves it in the Keychain only if it works.
    func save(_ text: String, as name: SecretName) async -> Bool {
        let key = Secret(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !key.reveal().isEmpty else { return false }
        keyChecks[name] = .checking
        do {
            var billing = Billing.metered
            var stored = key
            switch name {
            case .elevenLabs: try await services.checkVoiceKey(key)
            case .openRouter:
                let choice = ModelChoice(provider: ModelProvider.openRouter.id)
                billing = try await services.check(choice, newKey: key)
                stored = try services.storedForm(of: key, for: choice)
            case .customAPI:
                let address = typedAddress
                let choice = ModelChoice(
                    provider: ModelProvider.custom.id, model: customModel(at: address), address: address)
                billing = try await services.check(choice, newKey: key)
                stored = try services.storedForm(of: key, for: choice)
                change {
                    $0.customAddress = choice.address
                    $0.model = choice
                }
            // Not offered in the interface; the decision model is reached through OpenRouter (ADR 0003).
            case .typeSafe: break
            }
            try secrets.save(stored, as: name)
            keyChecks[name] = .ready(billing)
        } catch is KeychainError {
            keyChecks[name] = .failed(.ui("key.notSaved"))
            return false
        } catch {
            keyChecks[name] = .failed(self.text(error))
            return false
        }
        readKeys()
        keyChanged(name)
        return true
    }

    func remove(_ name: SecretName) {
        do {
            try secrets.remove(name)
            keyChecks[name] = nil
        } catch {
            keyChecks[name] = .failed(.ui("key.notRemoved"))
        }
        readKeys()
        keyChanged(name)
    }

    private func keyChanged(_ name: SecretName) {
        switch name {
        case .elevenLabs:
            loading.removeValue(forKey: .elevenLabs)?.cancel()
            voices[.elevenLabs] = nil
            if savedKeys.contains(.elevenLabs) { Task { await loadVoices(from: .elevenLabs) } }
        case .openRouter, .customAPI: checkModelSoon()
        case .typeSafe: break
        }
    }

    // MARK: Voice

    /// ElevenLabs needs a key; without one the voices of macOS speak.
    var voiceProvider: VoiceProvider { savedKeys.contains(.elevenLabs) ? choices.voice.provider : .system }

    func loadVoices(from provider: VoiceProvider) async {
        if case .loaded = voices[provider] { return }
        let task =
            loading[provider]
            ?? Task {
                voices[provider] = .loading
                let list: VoiceList
                do { list = .loaded(try await catalog.voices(from: provider)) } catch { list = .failed(text(error)) }
                // The key changed meanwhile.
                guard !Task.isCancelled else { return }
                voices[provider] = list
                loading[provider] = nil
            }
        loading[provider] = task
        await task.value
    }

    func choose(_ voice: VoiceChoice) { change { $0.voice = voice } }

    func preview(_ voice: SpokenVoice, in language: Locale.Language) {
        let isStopping = previewed == voice.id
        previewing?.cancel()
        previewed = nil
        previewProblem = nil
        guard !isStopping else { return }
        previewed = voice.id
        previewing = Task { [catalog] in
            do { for try await _ in catalog.preview(voice, in: language) {} } catch {
                if !Task.isCancelled { previewProblem = text(error) }
            }
            if !Task.isCancelled { previewed = nil }
        }
    }

    func stopPreview() {
        previewing?.cancel()
        previewed = nil
    }

    private func text(_ error: any Error) -> LocalizedStringResource {
        switch error {
        case let problem as AddressProblem: problem.message
        case let problem as Problem: problem.message
        default: Problem.unexpected(detail: "").message
        }
    }
}
