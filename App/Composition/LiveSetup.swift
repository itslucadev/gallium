import Core
import Models
import ModelsLive
import Store
import UI
import VoiceLive

/// Checks agents, addresses and keys for onboarding and settings.
struct LiveSetup: SetupServices {
    let models: LiveModels

    func status(of provider: ModelProvider) async -> AgentStatus? { await models.agent(provider)?.status() }

    func check(_ choice: ModelChoice, newKey: Secret?) async throws -> Billing {
        let api = try models.api(for: choice, newKey: newKey?.reveal())
        try await api.check()
        return api.billing
    }

    func storedForm(of key: Secret, for choice: ModelChoice) throws -> Secret {
        let api = try models.api(for: choice, newKey: key.reveal())
        return Secret(BoundKey(key.reveal(), for: api.origin).stored)
    }

    func models(for choice: ModelChoice) async throws -> [String] {
        if case .agent(let agent) = try models.route(for: choice) { return await agent.models() }
        return try await models.api(for: choice).models()
    }

    /// Lists the voices of the account, which costs nothing.
    func checkVoiceKey(_ key: Secret) async throws {
        _ = try await LiveVoice(key: { key.reveal() }, report: { _ in }).voices(from: .elevenLabs)
    }
}
