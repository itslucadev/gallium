import Synchronization

/// The sentences of one answer, growing while it is written. Any number of readers can start anywhere.
final class Transcript: Sendable {
    private struct State {
        var sentences: [Sentence] = []
        var isComplete = false
        var readers: [AsyncStream<Sentence>.Continuation] = []
    }

    private let state = Mutex(State())

    var count: Int { state.withLock { $0.sentences.count } }

    /// What was written so far, to find out its language.
    var text: String { state.withLock { $0.sentences.map(\.spoken).joined(separator: " ") } }

    subscript(index: Int) -> Sentence { state.withLock { $0.sentences[index] } }

    func add(_ sentences: [Sentence]) {
        state.withLock { state in
            state.sentences += sentences
            for reader in state.readers { for sentence in sentences { reader.yield(sentence) } }
        }
    }

    func complete() {
        state.withLock { state in
            state.isComplete = true
            for reader in state.readers { reader.finish() }
            state.readers = []
        }
    }

    /// The sentences from this one on, as they come.
    func sentences(from index: Int) -> AsyncStream<Sentence> {
        let (stream, continuation) = AsyncStream<Sentence>.makeStream()
        state.withLock { state in
            for sentence in state.sentences.dropFirst(index) { continuation.yield(sentence) }
            if state.isComplete { continuation.finish() } else { state.readers.append(continuation) }
        }
        return stream
    }

    /// Waits for a sentence; false if the answer ends before it.
    func has(_ index: Int) async -> Bool {
        for await _ in sentences(from: index) { return true }
        return false
    }

    /// Fills itself from streamed text. A pause after a finished sentence counts as its end: the model may be busy
    /// with something else for a while.
    func read(_ text: AsyncStream<String>, pause: Duration = .milliseconds(300)) async {
        let splitter = Mutex(SentenceSplitter())
        var settling: Task<Void, Never>?
        for await piece in text {
            settling?.cancel()
            let isSettled = splitter.withLock { splitter in
                add(splitter.add(piece))
                return splitter.looksComplete
            }
            guard isSettled else { continue }
            settling = Task {
                try? await Task.sleep(for: pause)
                splitter.withLock { splitter in
                    if !Task.isCancelled { add(splitter.finish()) }
                }
            }
        }
        settling?.cancel()
        guard !Task.isCancelled else { return }
        splitter.withLock { add($0.finish()) }
        complete()
    }
}
