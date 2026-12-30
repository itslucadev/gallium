import Foundation
import LocalModel

/// The words the model was trained with.
enum StepPrompt {
    private static let longestLine = 100

    /// Up to where the request begins. Read in advance, it counts for every request on the same screen.
    static func beginning(_ list: [String]) -> String {
        let lines = list.enumerated().map { String(format: "%03d ", $0 + 1) + plain($1) }
        return "<|im_start|>system\nYou control the computer. Answer only with actions.<|im_end|>\n"
            + "<|im_start|>user\nOn screen:\n" + lines.joined(separator: "\n") + "\n\nThe person said: "
    }

    static func whole(_ request: String, on list: [String]) -> String {
        beginning(list) + plain(request) + "<|im_end|>\n<|im_start|>assistant\n<think></think>\n"
    }

    /// Names come from the screen, so from anybody. None may end its line or look like a mark of the prompt.
    private static func plain(_ text: String) -> String {
        String(text.map { $0.isNewline || "<|>".contains($0) ? " " : $0 }.prefix(longestLine))
    }
}

struct StepQuestion: Encodable {
    let prompt: String
    let length: Int
    let temperature = 0
    let isCached = true
    let probabilities = 1

    enum CodingKeys: String, CodingKey {
        case prompt, temperature
        case length = "n_predict"
        case isCached = "cache_prompt"
        case probabilities = "n_probs"
    }
}

struct StepReply: Decodable {
    struct Token: Decodable { let logprob: Double? }

    let content: String
    let tokens: [Token]?
    let isCutOff: Bool?

    enum CodingKeys: String, CodingKey {
        case content
        case tokens = "completion_probabilities"
        case isCutOff = "truncated"
    }

    var answer: StepAnswer? {
        guard let tokens, !tokens.isEmpty, isCutOff != true else { return nil }
        // A missing one counts as impossible, not as certain.
        let probability = exp(tokens.reduce(0) { $0 + ($1.logprob ?? -.infinity) })
        return StepAnswer(content.trimmingCharacters(in: .whitespacesAndNewlines), probability: min(1, probability))
    }
}
