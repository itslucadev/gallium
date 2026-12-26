import Core
import Foundation

/// Who pays for what a model uses.
public enum Billing: String, Sendable, Codable, CaseIterable {
    /// Part of the plan behind the user's sign-in. A price beside it is only the list price, never a charge.
    case plan
    /// Charged by use.
    case metered
    /// Runs on this Mac.
    case free

    public var label: LocalizedStringResource {
        switch self {
        case .plan: .models("billing.plan")
        case .metered: .models("billing.metered")
        case .free: .models("billing.free")
        }
    }
}

/// A way to the main model as settings and onboarding show it.
public struct ModelProvider: Sendable, Identifiable {
    /// Stable, kept in the settings.
    public let id: String
    /// Product name; also the `service` in a `Problem`.
    public let name: String
    /// An agent installed on this Mac; otherwise an API.
    public let isAgent: Bool
    /// Works, but is off until the user turns it on.
    public let isExperimental: Bool
    /// The provider's name for the model used unless the user picks one; nil if there is no sensible default.
    public let defaultModel: String?
    /// What the user has to type in Terminal to sign in; nil if a key is used.
    public let signInCommand: String?
    /// Which data goes where, in one or two sentences.
    public let dataUse: LocalizedStringResource

    public static let claudeCode = ModelProvider(
        id: "claude-code", name: "Claude Code", isAgent: true, defaultModel: "claude-haiku-5-5",
        signInCommand: "claude auth login", dataUse: .models("data.claude-code"))
    public static let codex = ModelProvider(
        id: "codex", name: "Codex", isAgent: true, defaultModel: "gpt-6-luna", signInCommand: "codex login",
        dataUse: .models("data.codex"))
    public static let antigravity = ModelProvider(
        id: "antigravity", name: "Antigravity", isAgent: true, isExperimental: true,
        defaultModel: "gemini-4-carbon-low", signInCommand: "agy login", dataUse: .models("data.antigravity"))
    public static let openRouter = ModelProvider(
        id: "openrouter", name: "OpenRouter", isAgent: false, defaultModel: "anthropic/claude-haiku-5.5",
        dataUse: .models("data.openrouter"))
    /// Any OpenAI-compatible address, also a local server without a key.
    public static let custom = ModelProvider(
        id: "custom", name: "API", isAgent: false, dataUse: .models("data.custom"))

    /// Everything Gallium offers, the default first.
    public static let all = [claudeCode, codex, openRouter, custom, antigravity]

    public init(
        id: String, name: String, isAgent: Bool, isExperimental: Bool = false, defaultModel: String? = nil,
        signInCommand: String? = nil, dataUse: LocalizedStringResource
    ) {
        self.id = id
        self.name = name
        self.isAgent = isAgent
        self.isExperimental = isExperimental
        self.defaultModel = defaultModel
        self.signInCommand = signInCommand
        self.dataUse = dataUse
    }

    /// The name to show.
    public var title: LocalizedStringResource {
        id == Self.custom.id ? .models("provider.custom") : LocalizedStringResource(stringLiteral: name)
    }

    /// The next step when the sign-in or key is missing.
    public var signInHelp: LocalizedStringResource {
        if let signInCommand { .models("signin.command \(signInCommand)") } else { .models("signin.key") }
    }

    /// What to know before turning on an experimental provider.
    public var caution: LocalizedStringResource? { isExperimental ? .models("note.experimental") : nil }
}

/// Which main model the user picked. Kept in the settings; a key is never part of it.
public struct ModelChoice: Sendable, Codable, Equatable {
    /// `ModelProvider.id`
    public var provider: String
    /// The provider's name for the model; nil for its default.
    public var model: String?
    /// Only for `ModelProvider.custom`.
    public var address: URL?

    public init(provider: String = ModelProvider.claudeCode.id, model: String? = nil, address: URL? = nil) {
        self.provider = provider
        self.model = model
        self.address = address
    }
}

/// An address the user typed that cannot be used.
public enum AddressProblem: Error, Sendable, Equatable, CaseIterable {
    case invalid
    /// Key and screen content would travel unencrypted.
    case insecure

    public var message: LocalizedStringResource {
        switch self {
        case .invalid: .models("address.invalid")
        case .insecure: .models("address.insecure")
        }
    }
}

/// Roughly what a session used. Usage within a plan is kept apart, because it costs nothing extra.
public struct SessionCost: Sendable, Equatable {
    /// Within the user's plan. Its price is only the list price.
    public private(set) var plan = Usage()
    /// Charged by use. Its price is what the provider reported.
    public private(set) var metered = Usage()
    /// Some metered usage came without a price, so the sum is too low.
    public private(set) var isIncomplete = false

    public init() {}

    public mutating func add(_ usage: Usage, billing: Billing) {
        switch billing {
        case .plan: plan.add(usage)
        case .metered:
            metered.add(usage)
            if usage.costInUSD == nil { isIncomplete = true }
        case .free: break
        }
    }
}

extension Usage {
    fileprivate mutating func add(_ other: Usage) {
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        if let cost = other.costInUSD { costInUSD = (costInUSD ?? 0) + cost }
    }
}

extension LocalizedStringResource {
    fileprivate static func models(_ key: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(key, bundle: .atURL(Bundle.module.bundleURL))
    }
}
