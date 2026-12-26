import Core
import Foundation
import Synchronization
import Voice

/// Speaks through ElevenLabs, and through the system voice without a key, without network or when ElevenLabs fails.
/// One object for the whole app: it owns the sound that Gallium makes.
public final class LiveVoice: SpeechOutput, VoiceCatalog, PlayedAudioSource {
    /// Why ElevenLabs is left alone for a while.
    private struct Outage {
        let key: String
        let problem: Problem
        let until: ContinuousClock.Instant
    }

    private let key: @Sendable () throws -> String?
    private let choice: @Sendable () -> VoiceChoice
    private let report: @Sendable (Problem) -> Void
    private let player: SpeechPlayer
    private let elevenLabs: ElevenLabsSpeech
    private let library: ElevenLabsVoices
    private let system: SystemSpeech

    /// How long ElevenLabs is left alone after a problem that may pass, and after one that needs the user.
    private let pauses: (short: Duration, long: Duration)
    private let current = Mutex<Task<Void, Never>?>(nil)
    private let outage = Mutex<Outage?>(nil)

    /// - Parameters:
    ///   - key: Reads the ElevenLabs key for every answer, so that a changed key counts at once. Nil without one.
    ///   - choice: The voice the user picked, read for every answer.
    ///   - report: Gets a problem with ElevenLabs once, when the system voice takes over. Speaking goes on.
    public convenience init(
        key: @escaping @Sendable () throws -> String?,
        choice: @escaping @Sendable () -> VoiceChoice = { .preselected },
        report: @escaping @Sendable (Problem) -> Void
    ) {
        self.init(
            key: key, choice: choice, report: report, output: DeviceOutput(), elevenLabs: ElevenLabsSpeech(),
            transport: HTTPTransport())
    }

    init(
        key: @escaping @Sendable () throws -> String?, choice: @escaping @Sendable () -> VoiceChoice,
        report: @escaping @Sendable (Problem) -> Void, output: any AudioOutput, elevenLabs: ElevenLabsSpeech,
        transport: any Transport, system: SystemSpeech = SystemSpeech(),
        pauses: (short: Duration, long: Duration) = (.seconds(30), .seconds(600))
    ) {
        self.key = key
        self.choice = choice
        self.report = report
        self.elevenLabs = elevenLabs
        self.system = system
        self.pauses = pauses
        player = SpeechPlayer(output: output)
        library = ElevenLabsVoices(transport: transport)
    }

    public func playedAudio() -> AsyncStream<PlayedAudio> { player.playedAudio() }

    // MARK: Speaking

    public func speak(
        _ text: AsyncStream<String>, language: Locale.Language?
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        let choice = choice()
        return start(text) { [self] transcript, track in
            try await narrate(transcript, on: track, choice: choice, language: language)
        }
    }

    public func prepare(language: Locale.Language?) async {
        guard case .elevenLabs(let voice) = choice(), let key = try? key(), !key.isEmpty, !isOut(key) else { return }
        elevenLabs.prepare(voice: voice, key: key, language: language)
    }

    public func hold(_ isHeld: Bool) { player.hold(isHeld) }

    public func stop() async {
        let task = current.withLock { current in
            player.silence()
            defer { current = nil }
            current?.cancel()
            return current
        }
        await task?.value
    }

    /// Replaces what is being spoken. `narrate` puts the sound of the sentences on the track.
    private func start(
        _ text: AsyncStream<String>, narrate: @escaping @Sendable (Transcript, Track) async throws -> Void
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
        current.withLock { current in
            current?.cancel()
            let (turn, events) = player.begin()
            let track = Track(player: player, turn: turn)
            let task = Task {
                do {
                    try await Self.run(text, on: track, events: events, narrate: narrate) { continuation.yield($0) }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    player.silence(turn)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { [player] end in
                guard case .cancelled = end else { return }
                player.silence(turn)
                task.cancel()
            }
            current = task
        }
        return stream
    }

    private static func run(
        _ text: AsyncStream<String>, on track: Track, events: AsyncStream<SpeechPlayer.Event>,
        narrate: @escaping @Sendable (Transcript, Track) async throws -> Void,
        yield: @escaping @Sendable (SpeechEvent) -> Void
    ) async throws {
        let transcript = Transcript()
        try await withThrowingTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask { await transcript.read(text) }
            group.addTask {
                // What was rendered before a failure is still heard.
                defer { track.player.end(turn: track.turn) }
                try await narrate(transcript, track)
            }
            // Not cancelled with the others: after `stop()` the last sentence that was heard still counts.
            for await event in events {
                switch event {
                case .started: yield(.started)
                case .reached(let index): yield(.spoke(transcript[index].written))
                case .failed(let problem): throw problem
                }
            }
            group.cancelAll()
            while let result = await group.nextResult() {
                if case .failure(let error) = result, !(error is CancellationError) { throw error }
            }
        }
    }

    // MARK: Choosing who speaks

    private func narrate(
        _ transcript: Transcript, on track: Track, choice: VoiceChoice, language: Locale.Language?
    ) async throws {
        var progress = Progress()
        var systemVoice: String?
        switch choice {
        case .system(let id): systemVoice = id
        case .elevenLabs(let voice):
            let key: String
            do {
                key = try self.key() ?? ""
            } catch {
                // The answer matters more, but the user learns why another voice speaks.
                note(Self.unreadableKey, key: "")
                break
            }
            guard !key.isEmpty, !isOut(key) else { break }
            var retried: Int?
            while true {
                do {
                    return try await elevenLabs.speak(
                        transcript, on: track, voice: voice, key: key, language: language, progress: &progress,
                        onSound: { outage.withLock { $0 = nil } })
                } catch let problem as Problem {
                    // A connection lost between two sentences is replaced, once for each sentence.
                    if progress.isWorthReconnecting, retried != progress.sentence, problem.mayPass {
                        retried = progress.sentence
                        guard await transcript.has(progress.sentence) else { return try Task.checkCancellation() }
                        continue
                    }
                    note(problem, key: key)
                    break
                }
            }
        }
        try await system.speak(transcript, on: track, voice: systemVoice, language: language, from: progress)
    }

    private func isOut(_ key: String) -> Bool {
        outage.withLock { $0.map { $0.key == key && $0.until > .now } ?? false }
    }

    /// Tells the user once, until ElevenLabs works again, the key changes or something else goes wrong.
    private func note(_ problem: Problem, key: String) {
        let isNew = outage.withLock { outage in
            defer {
                outage = Outage(
                    key: key, problem: problem, until: .now + (problem.mayPass ? pauses.short : pauses.long))
            }
            return outage?.key != key || outage?.problem != problem
        }
        if isNew { report(problem) }
    }

    // MARK: Voices

    public func voices(from provider: VoiceProvider) async throws -> [SpokenVoice] {
        switch provider {
        case .system:
            return await SystemSpeech.findVoices()
        case .elevenLabs:
            let key = try requireKey()
            return try await problems { try await self.library.list(key: key) }
        }
    }

    public func preview(
        _ voice: SpokenVoice, in language: Locale.Language
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        let code = language.languageCode?.identifier ?? "en"
        let (text, writer) = AsyncStream<String>.makeStream()
        writer.yield(Self.sampleText[code] ?? Self.sampleText["en"] ?? "")
        writer.finish()
        return start(text) { [self] transcript, track in
            switch voice.id {
            case .system(let id):
                try await system.speak(transcript, on: track, voice: id, language: language)
            case .elevenLabs(let id):
                if let address = voice.samples[code] {
                    track.play(try await problems { try await self.library.sample(at: address) })
                    if await transcript.has(0) { track.mark(0) }
                } else {
                    // No recording in this language: say something short.
                    var progress = Progress()
                    try await elevenLabs.speak(
                        transcript, on: track, voice: id, key: try requireKey(), language: language,
                        progress: &progress, onSound: {})
                }
            }
        }
    }

    /// Spoken in the language of the preview, whatever the language of the app.
    private static let sampleText = [
        "en": "Hi, I'm Gallium. This is how I sound.",
        "de": "Hallo, ich bin Gallium. So klinge ich.",
    ]

    private func requireKey() throws -> String {
        let stored: String?
        do { stored = try key() } catch { throw Self.unreadableKey }
        guard let stored, !stored.isEmpty else { throw Problem.notSignedIn(service: ElevenLabsMessages.service) }
        return stored
    }

    /// Not the same as having no key.
    private static let unreadableKey = Problem.unexpected(detail: "key not readable")

    private func problems<Value: Sendable>(_ work: @Sendable () async throws -> Value) async throws -> Value {
        do { return try await work() } catch {
            try Task.checkCancellation()
            throw ElevenLabsMessages.problem(error)
        }
    }
}

extension Problem {
    /// Trying again soon can help.
    fileprivate var mayPass: Bool {
        switch self {
        case .offline, .unavailable: true
        default: false
        }
    }
}
