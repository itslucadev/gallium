import Core
import Foundation
import Hearing
import Observation

/// Teaching Gallium the user's voice.
@MainActor
@Observable
final class EnrollmentModel {
    enum Phase: Equatable {
        case idle
        case preparing(Double)
        case reading(sentence: String, number: Int, count: Int, hint: EnrollmentHint?)
        case finished(Microphone)
        case failed(Problem)
    }

    private(set) var phase = Phase.idle
    /// Those of them that would profit from the newer sentences.
    private(set) var outdated: Set<Microphone> = []
    /// Whether the voice is heard right now, and how many words of the sentence were understood.
    private(set) var isSpeaking = false
    private(set) var words = 0
    /// The language of the sentences that the user may leave out now.
    private(set) var skippable: Locale.Language?
    /// Set for a moment after a sentence was good.
    private(set) var isPraised = false
    @ObservationIgnored private var praising: Task<Void, Never>?
    private(set) var microphones: [Microphone] = []
    @ObservationIgnored private let enrollment: any VoiceEnrollment
    @ObservationIgnored private var running: Task<Void, Never>?

    init(
        enrollment: any VoiceEnrollment, phase: Phase = .idle, microphones: [Microphone] = [],
        isSpeaking: Bool = false, words: Int = 0, skippable: Locale.Language? = nil
    ) {
        self.enrollment = enrollment
        self.isSpeaking = isSpeaking
        self.words = words
        self.skippable = skippable
        self.phase = phase
        self.microphones = microphones
    }

    var isRunning: Bool {
        switch phase {
        case .preparing, .reading: true
        case .idle, .finished, .failed: false
        }
    }

    /// The orb shows how the learning goes.
    var orb: AppState {
        switch phase {
        case .idle: .idle
        case .preparing: .thinking
        case .reading: .listening
        case .finished: .done
        case .failed: .error
        }
    }

    private func praise() {
        praising?.cancel()
        isPraised = true
        praising = Task {
            guard (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            isPraised = false
        }
    }

    func load() async {
        // A view that went away cancels this; what is known stays.
        if let enrolled = try? await enrollment.enrolledMicrophones() { microphones = enrolled }
        if let old = try? await enrollment.outdatedMicrophones() { outdated = Set(old) }
    }

    /// - Parameter language: Its sentences come first, then those of the other language.
    func start(in language: Locale.Language) {
        running?.cancel()
        skippable = nil
        phase = .preparing(0)
        running = Task { [enrollment] in
            var hint: EnrollmentHint?
            do {
                for try await event in enrollment.enroll(in: language) {
                    guard !Task.isCancelled else { return }
                    switch event {
                    case .preparing(let progress): phase = .preparing(progress)
                    case .language(let language, let canSkip): skippable = canSkip ? language : nil
                    case .read(let sentence, let number, let count):
                        if case .reading(_, let last, _, _) = phase, number > last { praise() }
                        (isSpeaking, words) = (false, 0)
                        phase = .reading(sentence: sentence, number: number, count: count, hint: hint)
                        hint = nil
                    case .hearing(let isSpeaking, let words):
                        (self.isSpeaking, self.words) = (isSpeaking, words)
                    case .tryAgain(let reason): hint = reason
                    case .finished(let microphone): phase = .finished(microphone)
                    }
                }
                if isRunning, !Task.isCancelled { phase = .idle }
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error as? Problem ?? .unexpected(detail: "enrollment"))
            }
            await load()
        }
    }

    func skipLanguage() {
        guard let language = skippable else { return }
        skippable = nil
        Task { await enrollment.skipSentences(in: language) }
    }

    func cancel() {
        running?.cancel()
        phase = .idle
    }

    func forget(_ microphone: Microphone?) async {
        do { try await enrollment.forgetVoice(for: microphone) } catch {
            phase = .failed(error as? Problem ?? .unexpected(detail: "voiceprint"))
        }
        if case .finished = phase { phase = .idle }
        await load()
    }
}

/// Enrollment for tests and previews.
public final class FakeVoiceEnrollment: VoiceEnrollment {
    private let events: [EnrollmentEvent]
    private let problem: Problem?
    private let outdated: [Microphone]

    public init(events: [EnrollmentEvent] = [], problem: Problem? = nil, outdated: [Microphone] = []) {
        self.events = events
        self.outdated = outdated
        self.problem = problem
    }

    public func enroll(in language: Locale.Language) -> AsyncThrowingStream<EnrollmentEvent, any Error> {
        AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: problem)
        }
    }

    public func skipSentences(in language: Locale.Language) async {}

    public func outdatedMicrophones() async throws -> [Microphone] { outdated }

    public func enrolledMicrophones() async throws -> [Microphone] {
        events.compactMap { if case .finished(let microphone) = $0 { microphone } else { nil } }
    }

    public func forgetVoice(for microphone: Microphone?) async throws {}
}
