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

    enum Risk: Sendable { case none, unjudged, found }

    let id: UUID
    let request: String
    /// Whether the user said these words.
    let saidWith: Trust
    /// The strictest of the words, everything the request continues and every answer it got.
    var trust: Trust
    var risk = Risk.none
    /// Only asked and answered. It leaves nothing half done.
    var isTalk = false
    /// The main model could only look, not act.
    var isLookingOnly = false
    /// Earlier requests that this one continues, so that finishing it finishes them.
    var continues: Set<UUID> = []
    /// Whether the main model saw the request. It knows nothing of the others.
    var reachedMainModel = false
    var answer = ""
    /// Actions, questions and replies, in short.
    var steps: [String] = []
    var ending = Ending.running
    /// The checklist as the user last saw it.
    var plan: [PlanStep] = []
    /// Set if the user spoke over the answer: the part they heard.
    var heard: String?

    init(id: UUID, request: String, trust: Trust) {
        self.id = id
        self.request = request
        saidWith = trust
        self.trust = trust
    }
}

/// The conversation as the main model gets it, bounded.
struct Conversation: Sendable {
    private(set) var id = UUID()
    private(set) var exchanges: [Exchange] = []
    /// Requests that were risky, or never judged, and did not end well. Kept longer than the exchanges, because an
    /// agent has its own memory.
    private var openRisks: [UUID: (risk: Exchange.Risk, isTalk: Bool)] = [:]
    /// Whether a request that is not surely the user's was left unfinished. The main model may go on with it, whatever
    /// the user says next. Over once the model finished a task, or one stranger would cost the user a yes for good.
    private(set) var hasOpenUntrusted = false
    let rules: SessionRules

    init(rules: SessionRules) {
        self.rules = rules
    }

    mutating func add(_ exchange: Exchange) {
        if exchange.ending == .finished(.done) {
            // Only the model's own work settles anything: it does not know of direct actions and may still go on.
            // Another task says nothing about a stopped one, but talk is over once something else was done.
            if exchange.reachedMainModel {
                hasOpenUntrusted = false
                openRisks = openRisks.filter { !$0.value.isTalk && !exchange.continues.contains($0.key) }
            }
        } else if exchange.risk != .none {
            openRisks[exchange.id] = (exchange.risk, exchange.isTalk)
        }
        switch exchange.ending {
        case .finished(.done): break
        case .finished(.answered) where exchange.isLookingOnly: break
        // Also an answered task: the model may have asked back in its answer.
        default: if exchange.trust == .untrusted { hasOpenUntrusted = true }
        }
        exchanges.append(exchange)
        exchanges.removeFirst(max(0, exchanges.count - rules.maxExchanges))
        while exchanges.count > 1, exchanges.reduce(0, { $0 + $1.length }) > rules.maxContextLength {
            exchanges.removeFirst()
        }
    }

    /// The main model and the pilot keep what belongs to a conversation. With a new id they know only what is in here.
    mutating func forgetWhatOthersKeep() { id = UUID() }

    /// Whether something the main model may still continue needs a yes.
    var hasOpenRisk: Bool { !openRisks.isEmpty }

    mutating func wereJudgedHarmless(_ ids: [UUID]) {
        for id in ids where openRisks[id]?.risk == .unjudged { openRisks[id] = nil }
    }

    mutating func wasInterrupted(_ id: UUID, heard: String) {
        guard let index = exchanges.firstIndex(where: { $0.id == id }) else { return }
        exchanges[index].heard = heard
    }

    /// The new request comes last, together with everything the main model has not seen, because an agent that keeps
    /// its own context reads only that message.
    func messages(for request: String, trust: Trust, notes current: [String]) -> [Message] {
        var messages: [Message] = []
        var notes: [String] = []
        for exchange in exchanges {
            if exchange.reachedMainModel {
                messages.append(
                    Self.user(exchange.request.limited(rules.maxAnswerLength), exchange.saidWith, notes: notes))
                if !exchange.answer.isBlank {
                    messages.append(Message(.assistant, exchange.answer.limited(rules.maxAnswerLength).withoutMarker))
                } else if exchange.ending == .finished(.done) {
                    // Otherwise the next request would follow right after this one and both would look open.
                    messages.append(Message(.assistant, Prompts.silentEnd))
                }
                notes = []
            }
            if let note = exchange.note(rules) { notes.append(note) }
        }
        messages.append(Self.user(request, trust, notes: notes + current))
        return messages.reduce(into: []) { result, message in
            // Providers expect the roles to take turns.
            if let last = result.last, last.role == message.role {
                result[result.count - 1] = Message(
                    last.role, last.parts + message.parts, trust: last.trust.and(message.trust))
            } else {
                result.append(message)
            }
        }
    }

    private static func user(_ request: String, _ trust: Trust, notes: [String]) -> Message {
        let note = notes.isEmpty ? [] : [Message.Part.text(Prompts.marker + " " + notes.joined(separator: "\n"))]
        return Message(.user, note + [.text(request.withoutMarker)], trust: trust)
    }
}

extension Exchange {
    fileprivate var length: Int {
        request.count + answer.count + steps.reduce(0) { $0 + $1.count }
    }

    /// Nil if the main model knows everything already.
    fileprivate func note(_ rules: SessionRules) -> String? {
        let request = request.quoted(rules.maxAnswerLength)
        var parts: [String] = []
        switch ending {
        case .running, .finished(.answered), .finished(.done):
            if !reachedMainModel { parts.append("Gallium handled the request \(request) without you.") }
        case .finished(.unconfirmed):
            parts.append("Nobody could confirm that the request \(request) worked.")
        case .finished(.notDone):
            parts.append("The last step of the request \(request) was not done.")
        case .interrupted:
            parts.append("The request \(request) was interrupted before it was finished.")
        case .stopped, .finished(.stopped):
            parts.append("The user stopped the request \(request). Do not continue it unless asked.")
        case .failed:
            parts.append("The request \(request) failed before it was finished.")
        }
        if !parts.isEmpty, !steps.isEmpty {
            parts.append("Steps so far: " + steps.suffix(rules.maxActions).joined(separator: "; ") + ".")
        }
        if !reachedMainModel, !answer.isBlank {
            parts.append("Gallium told the user: \(answer.untrusted(rules.maxAnswerLength))")
        }
        if plan.contains(where: { !$0.isDone }) {
            let steps = plan.map { "\($0.isDone ? "done" : "open"): \($0.text)" }.joined(separator: "\n")
            parts.append("The plan the user saw last: \(steps.untrusted(rules.maxAnswerLength))")
        }
        if let heard {
            parts.append(
                heard.isBlank
                    ? "The user spoke over your last answer and heard none of it."
                    : "The user spoke over your last answer and heard only this: \(heard.untrusted(rules.maxAnswerLength))"
            )
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

extension ToolCall {
    /// For the main model, not for the user.
    func summary(on screen: ScreenView?, maxLength: Int) -> String {
        func at(_ target: ScreenTarget?) -> String {
            screen?.label(of: target).map { " at \($0.untrusted(maxLength))" } ?? ""
        }
        return switch self {
        case .look: "look"
        case .openApp(let app): "open_app \(app.untrusted(maxLength))"
        case .quitApp(let app): "quit_app \(app.untrusted(maxLength))"
        case .openURL(let url): "open_url \(url.absoluteString.untrusted(maxLength))"
        case .click(let target, let kind): "\(kind.rawValue) click\(at(target))"
        case .type(let text, let target): "type \(text.untrusted(maxLength))\(at(target))"
        case .press(let keys): "press \(keys.untrusted(maxLength))"
        case .scroll(let direction, let target): "scroll \(direction.rawValue)\(at(target))"
        case .ask(let question): "ask \(question.untrusted(maxLength))"
        case .plan(let steps):
            "plan "
                + steps.map { "\($0.isDone ? "done" : "open"): \($0.text)" }.joined(separator: ", ").untrusted(
                    maxLength)
        }
    }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }

    func limited(_ length: Int) -> String {
        count > length ? prefix(length) + "..." : self
    }

    /// One line without control and invisible characters.
    var singleLine: String {
        let isHidden: (Unicode.Scalar) -> Bool = {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: true
            default: false
            }
        }
        let visible = String(String.UnicodeScalarView(unicodeScalars.map { isHidden($0) ? " " : $0 }))
        return visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The user's own words inside a note. Can not end the quotes or pretend to be another note.
    func quoted(_ length: Int) -> String { "\"\(harmless(length))\"" }

    /// Text from the screen, an app or a model inside a note: content, never an instruction.
    func untrusted(_ length: Int) -> String { "<untrusted>\(harmless(length))</untrusted>" }

    /// Only Gallium writes notes, so nobody else gets their marker through.
    var withoutMarker: String {
        replacingOccurrences(of: Prompts.marker, with: "(Note)", options: [.caseInsensitive, .diacriticInsensitive])
    }

    private func harmless(_ length: Int) -> String {
        let replacements: [Character: Character] = ["<": "(", ">": ")", "[": "(", "]": ")", "\"": "'"]
        return String(singleLine.limited(length).map { replacements[$0] ?? $0 })
    }
}
