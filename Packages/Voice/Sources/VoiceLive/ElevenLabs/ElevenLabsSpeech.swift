import Core
import Foundation
import Synchronization

/// How far an answer got: what another voice has to continue with.
struct Progress: Equatable {
    /// The sentence that is not complete yet.
    var sentence = 0
    /// Unicode scalars of it that are.
    var offset = 0
    /// The connection broke before anything of the sentence was heard, so a new one costs little.
    var isWorthReconnecting = false

    func rest(of sentence: Sentence) -> String {
        String(String.UnicodeScalarView(sentence.spoken.unicodeScalars.dropFirst(offset)))
    }
}

/// One answer in the player.
struct Track: Sendable {
    let player: SpeechPlayer
    let turn: Int

    var position: Int { player.position(turn: turn) }
    func play(_ samples: [Float]) { player.play(samples, turn: turn) }
    func mark(_ sentence: Int) { player.mark(sentence, turn: turn) }
    func cut(to position: Int) { player.cut(to: position, turn: turn) }
}

/// Streams an answer through ElevenLabs. Eleven v4 Turbo: about 100 ms to the first sound where Flash v2.5 needs 180,
/// it reports the end of every sentence, and it sounds livelier.
struct ElevenLabsSpeech: Sendable {
    struct Limits {
        /// How long an unfinished sentence may bring nothing before another voice takes over.
        var silence = Duration.seconds(3)
        /// The server hangs up after 20 s without a message.
        var keepAlive = Duration.seconds(10)
    }

    static let model = "eleven_v4_turbo"

    private let base: URL
    private let limits: Limits
    private let session: URLSession

    init(base: URL = URL(string: "wss://api.elevenlabs.io/v1/")!, limits: Limits = Limits()) {
        self.base = base
        self.limits = limits
        session = .private(timeout: 60)
    }

    func address(language: Locale.Language?) -> URL {
        var query = [
            URLQueryItem(name: "model_id", value: Self.model),
            URLQueryItem(name: "output_format", value: "pcm_\(Int(PlaybackQueue.sampleRate))"),
            URLQueryItem(name: "sync_alignment", value: "true"),
        ]
        if let code = language?.languageCode?.identifier {
            query.append(URLQueryItem(name: "language_code", value: code))
        }
        return base.appending(path: "text-to-dialogue/stream-input").appending(queryItems: query)
    }

    /// Speaks the transcript from `progress` on and returns when the last sound of it has arrived. After an error,
    /// `progress` and the sound in the track end at the same word.
    func speak(
        _ transcript: Transcript, on track: Track, voice: String, key: String, language: Locale.Language?,
        progress: inout Progress, onSound: () -> Void
    ) async throws {
        var request = URLRequest(url: address(language: language))
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 16 << 20
        socket.resume()

        let pending = Pending(sent: progress.sentence)
        let sender = Task {
            try await socket.send(.string(ElevenLabsMessages.open(voice: voice)))
            for await sentence in transcript.sentences(from: pending.sent) {
                pending.send()
                try await socket.send(.string(ElevenLabsMessages.say(sentence.spoken + " ", voice: voice)))
            }
            guard !Task.isCancelled else { return }
            pending.close()
            try await socket.send(.string(ElevenLabsMessages.close))
        }
        let watchdog = Task { [limits] in
            var lastKeepAlive = ContinuousClock.now
            while !Task.isCancelled {
                try await Task.sleep(for: min(limits.silence, limits.keepAlive) / 10)
                if pending.isDone || pending.isStalled(after: limits.silence) { return socket.cancel() }
                if ContinuousClock.now - lastKeepAlive >= limits.keepAlive, !pending.isClosed {
                    lastKeepAlive = .now
                    try await socket.send(.string(ElevenLabsMessages.keepAlive))
                }
            }
        }
        defer {
            sender.cancel()
            watchdog.cancel()
            socket.cancel()
        }

        var reader = SentenceReader(start: track.position)
        do {
            try await withTaskCancellationHandler {
                while !pending.isDone {
                    guard case .string(let message) = try await socket.receive() else { continue }
                    let reply = try JSONDecoder().decode(ElevenLabsMessages.Reply.self, from: Data(message.utf8))
                    if let code = reply.error { throw ElevenLabsMessages.problem(code: code) }
                    let samples = reply.samples
                    if !samples.isEmpty {
                        pending.touch()
                        onSound()
                        let position = track.position
                        track.play(samples)
                        if let alignment = reply.alignment, progress.sentence < transcript.count {
                            reader.read(alignment, at: position, of: transcript[progress.sentence])
                        }
                    }
                    if reply.isEndOfTurn == true, progress.sentence < pending.sent {
                        track.mark(progress.sentence)
                        progress = Progress(sentence: progress.sentence + 1)
                        reader = SentenceReader(start: track.position)
                        pending.finish()
                    }
                    if reply.isFinal == true, !pending.isDone {
                        throw Problem.unavailable(service: ElevenLabsMessages.service)
                    }
                }
            } onCancel: {
                socket.cancel()
            }
        } catch {
            try Task.checkCancellation()
            // Nothing is owed any more, so it does not matter how the connection ended.
            if pending.isDone { return }
            progress.isWorthReconnecting =
                track.position == reader.start && !pending.isStalled(after: limits.silence)
            // Another voice goes on after the last complete word.
            track.cut(to: reader.wordPosition)
            progress.offset = reader.wordOffset
            if let status = (socket.response as? HTTPURLResponse)?.statusCode, status >= 400 {
                throw ElevenLabsMessages.problem(status: status)
            }
            throw ElevenLabsMessages.problem(error)
        }
    }
}

/// Follows the characters of a sentence through its sound, to know where the last word began.
private struct SentenceReader {
    private var read = 0
    private var isLost = false
    private var isAfterSpace = false
    /// Where the last word that began starts, in the text and in the sound. Everything before it was spoken.
    private(set) var wordOffset = 0
    private(set) var wordPosition: Int

    /// Where the sound of the sentence starts.
    let start: Int

    init(start: Int) {
        self.start = start
        wordPosition = start
    }

    mutating func read(_ alignment: ElevenLabsMessages.Reply.Alignment, at position: Int, of sentence: Sentence) {
        let text = Array(sentence.spoken.unicodeScalars)
        for (character, start) in zip(alignment.characters, alignment.starts) {
            for scalar in character.unicodeScalars {
                // The space after the sentence, or text that was not sent.
                guard !isLost, read < text.count, text[read] == scalar else {
                    isLost = true
                    return
                }
                let isSpace = scalar.properties.isWhitespace
                if isAfterSpace, !isSpace {
                    wordOffset = read
                    wordPosition = position + Int(Double(start) / 1_000 * PlaybackQueue.sampleRate)
                }
                isAfterSpace = isSpace
                read += 1
                // Only the end mark is missing: nothing to say again.
                if read == text.count { (wordOffset, wordPosition) = (read, .max) }
            }
        }
    }
}

/// Which sentences are still owed, shared by sending, receiving and the watchdog.
private final class Pending: Sendable {
    private struct State {
        var sent: Int
        var finished: Int
        var isClosed = false
        var lastSign = ContinuousClock.now
    }

    private let state: Mutex<State>

    init(sent: Int) { state = Mutex(State(sent: sent, finished: sent)) }

    var sent: Int { state.withLock { $0.sent } }
    var isClosed: Bool { state.withLock { $0.isClosed } }
    /// All sentences were sent and have arrived.
    var isDone: Bool { state.withLock { $0.isClosed && $0.sent == $0.finished } }

    func send() {
        state.withLock { state in
            if state.sent == state.finished { state.lastSign = .now }
            state.sent += 1
        }
    }

    func close() { state.withLock { $0.isClosed = true } }
    func touch() { state.withLock { $0.lastSign = .now } }

    func finish() {
        state.withLock { state in
            state.finished += 1
            state.lastSign = .now
        }
    }

    func isStalled(after limit: Duration) -> Bool {
        state.withLock { $0.sent > $0.finished && ContinuousClock.now - $0.lastSign > limit }
    }
}
