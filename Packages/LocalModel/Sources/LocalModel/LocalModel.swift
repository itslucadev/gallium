import Core

/// What the small model proposes for one request. Only a proposal: it knows nothing about who was spoken to or about
/// risk, and it is wrong now and then.
public struct StepAnswer: Sendable, Equatable {
    /// One action per line, in the words of the model.
    public let text: String
    /// How likely the model found the whole answer, from 0 to 1.
    public let probability: Double

    public init(_ text: String, probability: Double) {
        self.text = text
        self.probability = probability
    }
}

/// A small model on this Mac that knows single steps: it reads the names of what is on the screen and a request, and
/// names the action. See docs/adr/0011-local-model.md.
public protocol StepModel: Sendable {
    /// Reads the list in advance, so that the answer comes sooner, and gets the model ready if it is not. Call it when
    /// somebody begins to speak, without waiting for it. If nobody meant Gallium the last time, it stays unloaded.
    func read(_ list: [String]) async
    /// Nil if the model is switched off, not ready yet, too slow or failing.
    func answer(_ request: String, on list: [String]) async -> StepAnswer?
    /// Somebody asked Gallium for something, so the model stays in memory for a while or gets there.
    func wasNeeded() async
}

public enum LocalModelState: Sendable, Equatable {
    case absent
    /// From 0 to 1.
    case downloading(Double)
    /// The files are here and were checked.
    case ready
    case failed(Problem)

    /// The files do not fit on the disk.
    public static let diskFull = Problem.unexpected(detail: "disk full")
}

/// Switches the model on and off and keeps its files.
public protocol LocalModelControl: Sendable {
    /// The current state first, then every change. Each caller gets its own stream.
    func states() async -> AsyncStream<LocalModelState>
    /// Switching it on downloads what is missing, also once more after a failure. Switching it off ends a download and
    /// frees the memory; the files stay.
    func setOn(_ isOn: Bool) async
    /// Switches it off and deletes the files.
    func remove() async
    /// Ends everything it started.
    func stop() async
}
