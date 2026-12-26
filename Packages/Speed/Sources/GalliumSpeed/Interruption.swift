import Core
import Foundation
import Session
import Synchronization

/// Somebody speaks while Gallium talks or works. Without the echo of the speaker: Hearing has its own test for that.
struct Interruption {
    let request: String
    /// Whether to speak over the answer and not into a task.
    let isAnswer: Bool
    let words: String
    let voice: String

    static let all = [
        Interruption(
            request: "Erkläre mir in fünf langen Sätzen, was Kupfer ist.", isAnswer: true, words: "Stopp!",
            voice: "Anna"),
        Interruption(
            request: "Explain in five long sentences what copper is.", isAnswer: true, words: "Stop!", voice: "Samantha"
        ),
        Interruption(
            request: "Erkläre mir in fünf langen Sätzen, was Kupfer ist.", isAnswer: true,
            words: "Nein, öffne bitte den Kalender.", voice: "Anna"),
        Interruption(
            request:
                "Öffne die Notizen und schreib eine Notiz mit dem Titel Einkauf und den Zutaten Mehl, Zucker und Eier.",
            isAnswer: false,
            words: "Stopp!", voice: "Anna"),
        Interruption(
            request:
                "Open the notes and write a note with the title shopping and the ingredients flour, sugar and eggs.",
            isAnswer: false,
            words: "Wait, stop!", voice: "Samantha"),
    ]

    func run(_ parts: LastingParts) async throws -> String {
        let world = try World(Case(group: .task, text: words, voice: voice, first: []), parts)
        let seen = Mutex<[(snapshot: SessionSnapshot, at: ContinuousClock.Instant)]>([])
        let watcher = Task {
            for await snapshot in world.session.snapshots() { seen.withLock { $0.append((snapshot, .now)) } }
        }
        await world.session.start()
        try await world.wait(.seconds(60)) { seen.withLock { $0.last?.snapshot.hearing == .ready } }
        await world.session.send(.submit(request))
        do {
            try await world.wait(.seconds(30)) {
                isAnswer ? world.speaker.firstSound != nil : !world.mac.deeds.isEmpty
            }
        } catch {
            let last = seen.withLock { $0.last?.snapshot }
            await world.session.send(.stop)
            await world.hearing.stop()
            watcher.cancel()
            return "nothing to interrupt, \(last?.state.rawValue ?? "?") | \(last?.question ?? "no question") | "
                + "\(last?.entries.last?.text ?? "")"
        }
        try await Task.sleep(for: .milliseconds(800))
        world.microphone.speak(world.sentence)
        try await world.wait(.seconds(20)) { world.microphone.ended != nil }
        try await Task.sleep(for: .seconds(5))
        guard let began = world.microphone.began, let end = world.microphone.ended else { throw CancellationError() }
        let onset = began + .seconds(Double(world.sentence.onset) / Double(SpokenSentence.rate))
        await world.session.send(.stop)
        await world.hearing.stop()
        watcher.cancel()

        func text(_ time: ContinuousClock.Instant?, after start: ContinuousClock.Instant) -> String {
            time.map { "\(Int(($0 - start) / .milliseconds(1)))" } ?? "-"
        }
        // The first silence of 150 ms, longer than between two words, and any sound after it.
        let loud = world.speaker.loud.filter { $0 > onset }
        let last = zip(loud, loud.dropFirst() + [.now]).first { $1 - $0 > .milliseconds(150) }?.0
        let ended = seen.withLock { $0 }.first { $0.at > onset && $0.snapshot.outcome == .stopped }?.at
        let late = world.mac.deeds.filter { $0.at > end }.map { "\($0.deed) @\(text($0.at, after: end))" }
        return
            "\(isAnswer ? "answer" : "task  ") silent \(text(last ?? onset, after: onset)) ms after the first sound, "
            + "sound again \(last.map { last in loud.count { $0 > last } * 10 } ?? 0) ms, "
            + "stopped \(text(ended, after: end)) ms after the last word | \(words) | then: \(late.joined(separator: ", "))"
    }
}
