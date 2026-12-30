import Core
import Foundation

/// The chosen option and how likely it is.
struct Choice: Sendable, Equatable {
    let option: String
    let probability: Double
}

/// The model's answers to all questions about a request.
struct RequestAnswers: Sendable, Equatable {
    var addressed: Double
    var otherAssistant: Double
    var task: Double
    var simple: Double
    var risky: Double
    var action: Choice
    /// Nil if there was nothing to choose from.
    var app: Choice?
    var target: Choice?
}

/// A reply that does not answer what was asked. Holds no content.
struct MalformedReply: Error {}

/// One reply, taken apart strictly: a missing, unknown or impossible answer spoils all of it.
struct Reply: Sendable {
    let usage: Usage
    private let answers: [String: Answer]

    private struct Answer: Decodable {
        let type: String
        let noul: Double?
        let choice: String?
        let probabilities: [String: Double]?
    }

    private struct Body: Decodable {
        struct Usage: Decodable {
            let inputTokens: Int?
            let outputTokens: Int?
            let cost: Decimal?

            enum CodingKeys: String, CodingKey {
                case inputTokens = "input_tokens"
                case outputTokens = "output_tokens"
                case cost
            }
        }
        let model: String
        let answers: [String: Answer]
        let usage: Usage?
    }

    /// Accepts only answers of `model`, since the thresholds fit no other version.
    init(_ data: Data, model: String) throws(MalformedReply) {
        guard let body = try? JSONDecoder().decode(Body.self, from: data),
            body.model == model || body.model.hasPrefix(model + "-")
        else { throw MalformedReply() }
        answers = body.answers
        usage = Usage(
            inputTokens: body.usage?.inputTokens ?? 0, outputTokens: body.usage?.outputTokens ?? 0,
            costInUSD: body.usage?.cost)
    }

    /// The probability of yes.
    func probability(_ question: String) throws(MalformedReply) -> Double {
        guard let answer = answers[question], answer.type == "noul", let value = answer.noul, 0...1 ~= value
        else { throw MalformedReply() }
        return value
    }

    func choice(_ question: String, from options: some Collection<String>) throws(MalformedReply) -> Choice {
        guard let answer = answers[question], answer.type == "choice", let option = answer.choice,
            options.contains(option), let value = answer.probabilities?[option], 0...1 ~= value
        else { throw MalformedReply() }
        return Choice(option: option, probability: value)
    }
}
