import Core
import Foundation
import Session

/// One request and what became of it. In memory only.
struct Exchange: Sendable, Equatable {
    enum Ending: Sendable, Equatable {
        case running
        case finished(RequestOutcome)
        /// A new message came while Gallium was still busy.
        case interrupted
        case stopped
        case failed
    }

    let id: UUID
    let request: String
    /// Whether the main model saw the request. It knows nothing of the others.
    var reachedMainModel = false
    var answer = ""
    /// Actions, questions and replies, in short.
    var steps: [String] = []
    var ending = Ending.running
    /// Set if the user spoke over the answer: the part they heard.
    var heard: String?
}

/// The conversation as the main model gets it, bounded.
struct Conversation: Sendable {
    private(set) var id = UUID()
    private(set) var exchanges: [Exchange] = []
    let rules: SessionRules

    init(rules: SessionRules) {
        self.rules = rules
    }

    mutating func add(_ exchange: Exchange) {
        exchanges.append(exchange)
        exchanges.removeFirst(max(0, exchanges.count - rules.maxExchanges))
        while exchanges.count > 1, exchanges.reduce(0, { $0 + $1.length }) > rules.maxContextLength {
            exchanges.removeFirst()
        }
    }

    mutating func wasInterrupted(_ id: UUID, heard: String) {
        guard let index = exchanges.firstIndex(where: { $0.id == id }) else { return }
        exchanges[index].heard = heard
    }

    /// The new request comes last, together with everything the main model has not seen, because an agent that keeps
    /// its own context reads only that message.
    func messages(for request: String, notes current: [String]) -> [Message] {
        var messages: [Message] = []
        var notes: [String] = []
        for exchange in exchanges {
            if exchange.reachedMainModel {
                messages.append(Self.user(exchange.request.limited(rules.maxAnswerLength), notes: notes))
                if !exchange.answer.isBlank {
                    messages.append(Message(.assistant, exchange.answer.limited(rules.maxAnswerLength)))
                }
                notes = []
            }
            if let note = exchange.note(rules) { notes.append(note) }
        }
        messages.append(Self.user(request, notes: notes + current))
        return messages.reduce(into: []) { result, message in
            // Providers expect the roles to take turns.
            if let last = result.last, last.role == message.role {
                result[result.count - 1] = Message(last.role, last.parts + message.parts)
            } else {
                result.append(message)
            }
        }
    }

    private static func user(_ request: String, notes: [String]) -> Message {
        let note = notes.isEmpty ? [] : [Message.Part.text("[Note from Gallium] " + notes.joined(separator: "\n"))]
        return Message(.user, note + [.text(request)])
    }
}

extension Exchange {
    fileprivate var length: Int {
        request.count + answer.count + steps.reduce(0) { $0 + $1.count }
    }

    /// Nil if the main model knows everything already.
    fileprivate func note(_ rules: SessionRules) -> String? {
        let request = request.limited(rules.maxAnswerLength)
        var parts: [String] = []
        switch ending {
        case .running, .finished(.answered), .finished(.done):
            if !reachedMainModel { parts.append("Gallium handled the request \"\(request)\" without you.") }
        case .finished(.unconfirmed):
            parts.append("Nobody could confirm that the request \"\(request)\" worked.")
        case .finished(.notDone):
            parts.append("The last step of the request \"\(request)\" was not done.")
        case .interrupted:
            parts.append("The request \"\(request)\" was interrupted before it was finished.")
        case .stopped, .finished(.stopped):
            parts.append("The user stopped the request \"\(request)\". Do not continue it unless asked.")
        case .failed:
            parts.append("The request \"\(request)\" failed before it was finished.")
        }
        if !parts.isEmpty, !steps.isEmpty {
            parts.append("Steps so far: " + steps.suffix(rules.maxActions).joined(separator: "; ") + ".")
        }
        if !reachedMainModel, !answer.isBlank {
            parts.append("Gallium told the user: \"\(answer.limited(rules.maxAnswerLength))\"")
        }
        if let heard {
            parts.append(
                heard.isBlank
                    ? "The user spoke over your last answer and heard none of it."
                    : "The user spoke over your last answer and heard only this: \"\(heard)\"")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

extension ToolCall {
    /// For the main model, not for the user.
    func summary(on screen: ScreenView?, maxLength: Int) -> String {
        func at(_ target: ScreenTarget?) -> String {
            screen?.label(of: target).map { " at \"\($0.limited(maxLength))\"" } ?? ""
        }
        return switch self {
        case .look: "look"
        case .openApp(let app): "open_app \(app)"
        case .openURL(let url): "open_url \(url.absoluteString.limited(maxLength))"
        case .click(let target, let kind): "\(kind.rawValue) click\(at(target))"
        case .type(let text, let target): "type \"\(text.limited(maxLength))\"\(at(target))"
        case .press(let keys): "press \(keys)"
        case .scroll(let direction, let target): "scroll \(direction.rawValue)\(at(target))"
        case .ask(let question): "ask \"\(question.limited(maxLength))\""
        }
    }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }

    func limited(_ length: Int) -> String {
        count > length ? prefix(length) + "..." : self
    }
}
