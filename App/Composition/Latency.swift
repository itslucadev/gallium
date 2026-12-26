import DeciderLive
import Foundation
import Hearing
import OSLog
import SessionLive
import Synchronization
import Voice

/// How long each step takes, as signposts for Instruments and in the system log, which keeps it for some days. Steps are
/// fixed names and there is no room for anything that was said or seen.
///
/// How to read it: docs/first-run.md.
final class Latency: Sendable {
    enum Step: String, Sendable {
        /// From the last word to its final text.
        case hearing
        /// One question to the decision model.
        case decisionModel
        // From the acceptance of the request.
        case decided, firstText, firstSound, firstAction, finished, failed, cancelled
        /// A harmless step that was done while the user was still speaking.
        case firstStep
        /// A request that began in a pause, although the user went on.
        case withdrawn
    }

    private static let logger = Logger(subsystem: "app.getgallium.Gallium", category: "latency")
    private static let signposter = OSSignposter(logger: logger)

    private let record: @Sendable (Step, Duration) -> Void
    /// When the current request was accepted, until its first sound.
    private let accepted = Mutex<ContinuousClock.Instant?>(nil)

    init(record: @escaping @Sendable (Step, Duration) -> Void = Latency.log) {
        self.record = record
    }

    @Sendable static func log(_ step: Step, _ duration: Duration) {
        let time = duration / .milliseconds(1)
        logger.notice("\(step.rawValue, privacy: .public) \(time, format: .fixed(precision: 1), privacy: .public) ms")
        signposter.emitEvent("step", "\(step.rawValue, privacy: .public) \(time, privacy: .public) ms")
    }

    @Sendable func session(_ timing: SessionTiming) {
        let step: Step
        switch timing.step {
        case .decided:
            step = .decided
            accepted.withLock { $0 = .now - timing.elapsed }
        case .firstText: step = .firstText
        case .firstAction: step = .firstAction
        // The voice may still be about to begin.
        case .finished: step = .finished
        case .failed: step = .failed
        case .cancelled: step = .cancelled
        case .firstStep: step = .firstStep
        case .withdrawn: step = .withdrawn
        }
        if [.failed, .cancelled, .withdrawn].contains(step) { accepted.withLock { $0 = nil } }
        record(step, timing.elapsed)
    }

    @Sendable func decider(_ timing: StepTiming) {
        // Its own log keeps the details, such as the purpose and why there was no answer.
        StepTiming.log(timing)
        if timing.step == .ask { record(.decisionModel, timing.duration) }
    }

    func heard(_ event: HearingEvent) {
        guard case .utterance(let utterance) = event, utterance.isFinal, let ended = utterance.ended else { return }
        record(.hearing, .now - ended)
    }

    func spoke(_ event: SpeechEvent) {
        guard event == .started else { return }
        let start = accepted.withLock { accepted in
            defer { accepted = nil }
            return accepted
        }
        if let start { record(.firstSound, .now - start) }
    }
}

/// Hearing that tells how long recognition takes.
struct MeasuredHearing: ListeningControl {
    let hearing: any ListeningControl
    let latency: Latency

    func start() -> AsyncThrowingStream<HearingEvent, any Error> { hearing.start().watched(by: latency.heard) }
    func stop() async { await hearing.stop() }
    func snapshots() -> AsyncStream<ListeningSnapshot> { hearing.snapshots() }
    func levels() -> AsyncStream<Float> { hearing.levels() }
    func setMode(_ mode: ListeningMode) async { await hearing.setMode(mode) }
    func setMicrophone(isOff: Bool) async { await hearing.setMicrophone(isOff: isOff) }
    func talk(_ isDown: Bool) async { await hearing.talk(isDown) }
    func ownVoice(isAudible: Bool) async { await hearing.ownVoice(isAudible: isAudible) }
    func listenDuringCall() async { await hearing.listenDuringCall() }
}

/// A voice that tells when the first sound is audible.
struct MeasuredVoice: SpeechOutput {
    let voice: any SpeechOutput
    let latency: Latency

    func speak(
        _ text: AsyncStream<String>, language: Locale.Language?
    ) -> AsyncThrowingStream<SpeechEvent, any Error> {
        voice.speak(text, language: language).watched(by: latency.spoke)
    }

    func prepare(language: Locale.Language?) async { await voice.prepare(language: language) }
    func hold(_ isHeld: Bool) { voice.hold(isHeld) }
    func stop() async { await voice.stop() }
}

extension AsyncThrowingStream where Element: Sendable, Failure == any Error {
    /// The same stream. `look` sees every element first; ending one ends the other.
    fileprivate func watched(by look: @escaping @Sendable (Element) -> Void) -> Self {
        let (stream, continuation) = Self.makeStream()
        let task = Task {
            do {
                for try await element in self {
                    look(element)
                    continuation.yield(element)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}
