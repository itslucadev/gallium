import Core
import Foundation
import Models
import ModelsLive
import Testing

@Test func everyStringIsTranslated() throws {
    struct Catalog: Decodable {
        struct Entry: Decodable { let localizations: [String: Localization] }
        struct Localization: Decodable { let stringUnit: Unit }
        struct Unit: Decodable { let state, value: String }
        let strings: [String: Entry]
    }
    let file = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Sources/Models/Resources/Localizable.xcstrings").standardized
    let strings = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file)).strings
    for (key, entry) in strings {
        for language in ["en", "de"] {
            #expect(entry.localizations[language]?.stringUnit.state == "translated", "\(key) in \(language)")
        }
    }
    // Every text the interface hands out exists.
    let used =
        ModelProvider.all.flatMap { [$0.dataUse, $0.signInHelp, $0.caution].compactMap(\.self) }
        + Billing.allCases.map(\.label) + AddressProblem.allCases.map(\.message) + [ModelProvider.custom.title]
    for text in used { #expect(strings[text.key] != nil, "\(text.key)") }
    #expect(Set(strings.keys).isSubset(of: used.map(\.key)))
}

@Test func theDefaultIsClaudeCodeAndExperimentsAreOff() throws {
    #expect(ModelChoice() == ModelChoice(provider: "claude-code"))
    #expect(ModelProvider.all.first?.id == ModelChoice().provider)
    #expect(ModelProvider.all.filter(\.isExperimental).map(\.id) == ["antigravity"])
    #expect(Set(ModelProvider.all.map(\.id)).count == ModelProvider.all.count)
}

@Test func everyProviderHasARoute() throws {
    let models = LiveModels { _, _ in nil }
    for provider in ModelProvider.all {
        let address = URL(string: "http://localhost:1/v1")
        switch try models.route(for: ModelChoice(provider: provider.id, address: address)) {
        case .agent: #expect(provider.isAgent)
        case .api: #expect(!provider.isAgent)
        }
    }
    #expect(throws: AddressProblem.invalid) { try models.route(for: ModelChoice(provider: "custom")) }
    #expect(throws: Problem.self) { try models.route(for: ModelChoice(provider: "gone")) }
}

@Test func planUsageIsKeptApartFromCharges() {
    var cost = SessionCost()
    cost.add(Usage(inputTokens: 10, outputTokens: 1, costInUSD: 0.5), billing: .plan)
    cost.add(Usage(inputTokens: 20, outputTokens: 2, costInUSD: 0.25), billing: .metered)
    cost.add(Usage(inputTokens: 20, outputTokens: 2, costInUSD: 0.25), billing: .metered)
    cost.add(Usage(inputTokens: 99, outputTokens: 9), billing: .free)
    #expect(cost.plan == Usage(inputTokens: 10, outputTokens: 1, costInUSD: 0.5))
    #expect(cost.metered == Usage(inputTokens: 40, outputTokens: 4, costInUSD: 0.5))
    #expect(!cost.isIncomplete)
    cost.add(Usage(inputTokens: 1), billing: .metered)
    #expect(cost.isIncomplete)
}
