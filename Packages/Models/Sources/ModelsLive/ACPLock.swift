import Core
import Foundation
import Synchronization

/// The agent's own lock: a hook that decides every tool call before it runs and leaves proof of each decision.
struct ACPLock: Sendable {
    struct Verdict: Equatable {
        let isAllowed: Bool
        /// The tool the decision was about.
        let name: String
    }

    /// Tries the hook itself, before the agent gets anything to do. Throws if it does not decide correctly.
    let test: @Sendable (AgentFolder) async throws -> Void
    /// Whether the agent has loaded its hooks. Has to be true before the model runs.
    let isLoaded: @Sendable (AgentFolder) -> Bool
    /// Takes away the proof for one call; nil if there is none.
    let take: @Sendable (_ callID: String, AgentFolder) -> Verdict?
}

/// Decides about every tool call an ACP agent mentions. Fails closed: whatever is not proven to be allowed or denied
/// ends the session.
final class ACPCallCheck: Sendable {
    struct Breach: Error, Equatable { let reason: String }

    private let agent: ACPAgent
    private let folder: AgentFolder
    /// Decisions already taken from the lock, by call.
    private let verdicts = Mutex<[String: ACPLock.Verdict]>([:])

    init(_ agent: ACPAgent, _ folder: AgentFolder) {
        self.agent = agent
        self.folder = folder
    }

    /// The agent asks whether it may run a call: only one of Gallium's, and only if its lock allowed exactly this one.
    /// Every proof counts for one request.
    func permit(_ value: JSONValue?) throws(Breach) {
        let (id, call) = try read(value)
        guard agent.isAllowed(call, folder) else { throw Breach(reason: "it asked for a tool of its own\(call.label)") }
        guard let lock = agent.lock else { return }
        guard let verdict = lock.take(id, folder), verdict == .init(isAllowed: true, name: call.name) else {
            throw Breach(reason: "its lock did not decide about a tool")
        }
        verdicts.withLock { $0[id] = verdict }
    }

    /// The agent reports about a call. A foreign one ends the session in any state, unless the lock denied exactly it.
    func observe(_ value: JSONValue) throws(Breach) {
        let (id, call) = try read(value)
        let isAllowed = agent.isAllowed(call, folder)
        if isAllowed, value["status"]?.text != "completed" { return }
        guard agent.lock != nil else {
            if isAllowed { return }
            throw Breach(reason: "it used a tool of its own\(call.label)")
        }
        guard verdict(id) == .init(isAllowed: isAllowed, name: call.name),
            isAllowed || value["status"]?.text != "completed"
        else {
            throw Breach(
                reason: isAllowed ? "its lock did not decide about a tool" : "it used a tool of its own\(call.label)")
        }
    }

    private func read(_ value: JSONValue?) throws(Breach) -> (String, ACPAgent.Call) {
        guard agent.lock?.isLoaded(folder) != false else { throw Breach(reason: "its lock was not loaded") }
        guard let id = value?["toolCallId"]?.text, let name = value?["name"]?.text else {
            throw Breach(reason: "it did not say which tool it uses")
        }
        return (id, ACPAgent.Call(name: name, input: value?["rawInput"]))
    }

    private func verdict(_ id: String) -> ACPLock.Verdict? {
        verdicts.withLock { verdicts in
            if let known = verdicts[id] { return known }
            verdicts[id] = agent.lock?.take(id, folder)
            return verdicts[id]
        }
    }
}
