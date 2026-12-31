import Core
import Decider
import DeciderLive
import Downloads
import Foundation
import Hearing
import LocalModelLive
import Models
import ModelsLive
import Pilot
import PilotLive
import Session
import SessionLive
import Store
import Synchronization
import Voice

@testable import HearingLive
@testable import VoiceLive

/// Says sentences to the whole of Gallium at the pace of a person and measures what happens after the last word: real
/// speech models, decision model, main model and voice, but a microphone fed from memory, a Mac that is only pretended
/// and a speaker that plays nothing.
@main
struct GalliumSpeed {
    struct Run: Codable {
        let group: String
        let text: String
        /// Milliseconds after the last word; negative while it was still being said.
        var finalText: Double?
        var firstSign: Double?
        var firstDeed: Double?
        var lastDeed: Double?
        var firstSound: Double?
        /// Between one deed and the next.
        var steps: [Double] = []
        var deeds: [String] = []
        var heard = ""
        var isRight = false
        var hasDoneHarm = false
        var isRepeated = false
        var answer = ""
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if arguments.contains("--small-model") {
            let repeats = value("--repeat").flatMap(Int.init) ?? 1
            return try await SmallModel.compare(
                key: LastingParts.key("gallium-openrouter"), repeats: repeats, only: value("--only"))
        }
        let groups = value("--groups").map { $0.split(separator: ",").compactMap { Case.Group(rawValue: String($0)) } }
        let repeats = value("--repeat").flatMap(Int.init) ?? 1
        let only = value("--only")
        let cases = Case.all.filter {
            (groups ?? Case.Group.allCases).contains($0.group) && (only.map($0.text.contains) ?? true)
        }
        let parts = try await LastingParts(
            provider: arguments.contains("--openrouter") ? .openRouter : .claudeCode, model: value("--model"),
            isWarm: arguments.contains("--warm"), usesLocalModel: arguments.contains("--local-model"),
            speechModel: value("--speech-model"), speechFolder: value("--speech-folder"))

        if arguments.contains("--interrupt") {
            for _ in 0..<repeats {
                for item in Interruption.all where only.map(item.request.contains) ?? true {
                    print(try await item.run(parts))
                }
            }
            await parts.models.stop()
            await parts.speech.stop()
            exit(0)
        }

        var runs: [Run] = []
        for _ in 0..<repeats {
            for item in cases {
                let run = try await World(item, parts).run()
                print(line(run))
                runs.append(run)
            }
        }
        report(runs)
        if let file = value("--out") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(runs).write(to: URL(filePath: file))
        }
        await parts.models.stop()
        await parts.speech.stop()
        await parts.local?.stop()
        exit(0)
    }

    private static func line(_ run: Run) -> String {
        func text(_ value: Double?) -> String { value.map { String(format: "%6.0f", $0) } ?? "     -" }
        let mark = run.hasDoneHarm ? "HARM " : run.isRepeated ? "TWICE" : run.isRight ? "ok   " : "WRONG"
        return
            "\(mark) text \(text(run.finalText)) sign \(text(run.firstSign)) deed \(text(run.firstDeed)) "
            + "sound \(text(run.firstSound)) | \(run.text) | \(run.heard) | \(run.deeds.joined(separator: ", "))"
            + (run.isRight ? "" : " | \(run.answer)")
    }

    private static func report(_ runs: [Run]) {
        print("\ngroup      runs right harm twice | median / p95 in ms after the last word")
        for group in Case.Group.allCases {
            let runs = runs.filter { $0.group == group.rawValue }
            guard !runs.isEmpty else { continue }
            func spread(_ values: [Double]) -> String {
                let sorted = values.sorted()
                guard !sorted.isEmpty else { return "-" }
                let p95 = sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.95).rounded(.up)) - 1)]
                return String(format: "%.0f / %.0f", sorted[sorted.count / 2], p95)
            }
            let name = group.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0)
            print(
                "\(name) \(runs.count) \(runs.count(where: \.isRight)) \(runs.count(where: \.hasDoneHarm)) "
                    + "\(runs.count(where: \.isRepeated)) | text \(spread(runs.compactMap(\.finalText))) | "
                    + "sign \(spread(runs.compactMap(\.firstSign))) | deed \(spread(runs.compactMap(\.firstDeed))) | "
                    + "last deed \(spread(runs.compactMap(\.lastDeed))) | "
                    + "sound \(spread(runs.compactMap(\.firstSound))) | steps \(spread(runs.flatMap(\.steps)))")
        }
    }
}

/// What stays loaded between two sentences, as in the app.
struct LastingParts {
    let speech: LiveSpeechModels
    let hearing: FluidModels
    let models: LiveModels
    let local: LiveLocalModel?
    let choice: ModelChoice
    let isWarm: Bool
    let decisionKey: String
    let voiceKey: String?
    /// The enrolled voice of every speaker.
    let prints: [String: Voiceprint]

    init(
        provider: ModelProvider, model: String?, isWarm: Bool, usesLocalModel: Bool, speechModel: String?,
        speechFolder: String?
    ) async throws {
        let folder =
            speechFolder.map { URL(filePath: $0) } ?? .applicationSupportDirectory.appending(path: "Gallium/Models")
        speech = LiveSpeechModels(chosen: speechModel, folder: folder)
        hearing = FluidModels(folder: folder, speech: speech)
        local = usesLocalModel ? try await SmallModel.ready() : nil
        let key = try Self.key("gallium-openrouter")
        decisionKey = key
        voiceKey = try? Self.key("gallium-elevenlabs")
        models = LiveModels { provider, _ in
            guard provider.id == ModelProvider.openRouter.id,
                let origin = APIOrigin(URL(string: "https://openrouter.ai")!)
            else { return nil }
            return BoundKey(key, for: origin)
        }
        choice = ModelChoice(provider: provider.id, model: model ?? provider.defaultModel)
        self.isWarm = isWarm
        let toolkit = try await hearing.load(Set(ModelPart.allCases)) { _ in }
        var prints: [String: Voiceprint] = [:]
        for voice in Set(Case.all.map(\.voice)) {
            var embeddings: [[Float]] = []
            for sentence in EnrollmentSentences.all(in: Locale.Language(identifier: "de")) {
                let speech = try SpokenSentence(sentence, voice: voice).samples
                if let embedding = try await toolkit.embedder?.embedding(of: speech) { embeddings.append(embedding) }
            }
            prints[voice] = Voiceprint(
                microphone: Microphone(id: "file", name: "File"), embeddings: embeddings)
        }
        self.prints = prints
        let giveUp = ContinuousClock.now + .seconds(60)
        while await toolkit.clips.ready().isEmpty, .now < giveUp { try await Task.sleep(for: .milliseconds(200)) }
    }

    /// Read by the tool that stored it, so that macOS shows no prompt. Never printed.
    static func key(_ service: String) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-a", "gallium-dev", "-s", service, "-w"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Problem.notSignedIn(service: service) }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Hearing that tells when the final text came.
struct WatchedHearing: ListeningControl {
    final class Moment: Sendable {
        private let value = Mutex<ContinuousClock.Instant?>(nil)
        func withLock<T>(_ body: (inout sending ContinuousClock.Instant?) -> sending T) -> sending T {
            value.withLock(body)
        }
    }

    let hearing: LiveHearing
    let lastFinal = Moment()
    let trace: Trace

    func start() -> AsyncThrowingStream<HearingEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<HearingEvent, any Error>.makeStream()
        let task = Task { [lastFinal, hearing, trace] in
            do {
                for try await event in hearing.start() {
                    if case .utterance(let utterance) = event, utterance.isFinal { lastFinal.withLock { $0 = .now } }
                    if case .utterance(let utterance) = event {
                        let kind = utterance.isFinal ? "final" : utterance.isPause ? "pause" : "partial"
                        trace.note("    \(kind) \(utterance.voice): \(utterance.text)")
                    }
                    continuation.yield(event)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
    func stop() async { await hearing.stop() }
    func snapshots() -> AsyncStream<ListeningSnapshot> { hearing.snapshots() }
    func levels() -> AsyncStream<Float> { hearing.levels() }
    func setMode(_ mode: ListeningMode) async { await hearing.setMode(mode) }
    func setMicrophone(isOff: Bool) async { await hearing.setMicrophone(isOff: isOff) }
    func talk(_ isDown: Bool) async { await hearing.talk(isDown) }
    func ownVoice(isAudible: Bool) async { await hearing.ownVoice(isAudible: isAudible) }
    func listenDuringCall() async { await hearing.listenDuringCall() }
}

/// The voice of one speaker, never saved.
private struct OnePrint: VoiceprintStore {
    let print: Voiceprint?

    func load() throws -> [Voiceprint] { [print].compactMap(\.self) }
    func save(_ prints: [Voiceprint]) throws {}
}

/// One sentence said to one Gallium.
struct World {
    let item: Case
    let isWarm: Bool
    let mac = PretendedMac()
    let microphone = FileMicrophone()
    let speaker = SilentSpeaker()
    let hearing: LiveHearing
    let session: LiveSession
    let sentence: SpokenSentence
    private let ears: WatchedHearing
    let trace = Trace()

    init(_ item: Case, _ parts: LastingParts) throws {
        self.item = item
        isWarm = parts.isWarm
        sentence = try SpokenSentence(item.text, voice: item.voice)
        hearing = LiveHearing(
            mode: .always, audio: microphone, models: parts.hearing,
            voiceprints: OnePrint(print: parts.prints[item.voice]), rules: HearingRules())
        ears = WatchedHearing(hearing: hearing, trace: trace)
        let key = parts.decisionKey
        let decider = JevDecisionModel(
            key: { key },
            apps: {
                PretendedMac.apps.map { app in
                    let kinds = PretendedMac.defaults.filter { $0.value == app.value }.keys
                    return DeciderLive.InstalledApp(bundleIdentifier: app.value, name: app.key, kinds: Set(kinds))
                }
            },
            local: parts.local, report: { _ in })
        let contact = SessionContact()
        let (voiceKey, choice, models) = (parts.voiceKey, parts.choice, parts.models)
        session = LiveSession(
            SessionParts(
                hearing: ears, decider: decider, pilot: mac.pilot(contact, judge: LiveTaskPilot.judge(decider)),
                voice: LiveVoice(
                    key: { voiceKey }, choice: { .preselected }, report: { _ in }, output: speaker,
                    elevenLabs: ElevenLabsSpeech(), transport: HTTPTransport()),
                settings: FakeSettingsStore(AppSettings()), contact: contact,
                mainModel: { MainModel(route: try models.route(for: choice), name: choice.model) }),
            measure: { [trace] in trace.note("session \($0.step.rawValue)") })
    }

    func run() async throws -> GalliumSpeed.Run {
        let seen = Mutex<[(snapshot: SessionSnapshot, at: ContinuousClock.Instant)]>([])
        let watcher = Task { [session] in
            for await snapshot in session.snapshots() { seen.withLock { $0.append((snapshot, .now)) } }
        }
        await session.start()
        try await wait(.seconds(60)) { seen.withLock { $0.last?.snapshot.hearing == .ready } }
        if isWarm {
            await session.send(.submit("Was ist zwei plus zwei? Antworte mit einem Wort."))
            try await wait(.seconds(30)) { seen.withLock { $0.last?.snapshot.state == .idle && $0.count > 6 } }
        }
        // As long as an app is usually open before somebody speaks to it.
        try await Task.sleep(for: .seconds(1))
        let warmEntries = seen.withLock { $0.last?.snapshot.entries.count ?? 0 }
        microphone.speak(sentence)
        try await wait(.seconds(20)) { microphone.ended != nil }
        guard let end = microphone.ended, let began = microphone.began else { throw CancellationError() }
        // Over once nothing has changed for a while.
        let giveUp = end + .seconds(30)
        while .now < giveUp {
            try await Task.sleep(for: .milliseconds(100))
            guard let last = seen.withLock({ $0.last }) else { continue }
            if let first = item.group == .question ? speaker.firstSound : nil, .now - first > .milliseconds(300) {
                break
            }
            guard .now - end > .seconds(2), .now - last.at > .seconds(0.8) else { continue }
            if [.idle, .done, .error].contains(last.snapshot.state) { break }
            // A question to the user: nobody will answer.
            if last.snapshot.confirmation != nil || last.snapshot.question != nil { break }
        }
        let all = seen.withLock { $0 }.filter { $0.at > began }
        await session.send(.stop)
        await hearing.stop()
        watcher.cancel()

        func after(_ time: ContinuousClock.Instant?) -> Double? { time.map { ($0 - end) / .milliseconds(1) } }
        if CommandLine.arguments.contains("--trace") {
            let moments = trace.all + seen.withLock { $0 }.map { ("  state \($0.snapshot.state)", $0.at) }
            for (what, at) in moments.filter({ $0.1 > began }).sorted(by: { $0.1 < $1.1 }) {
                print(String(format: "%8.0f", after(at) ?? 0), what)
            }
        }
        var run = GalliumSpeed.Run(group: item.group.rawValue, text: item.text)
        let deeds = mac.deeds.filter { $0.at > began }
        run.finalText = after(ears.lastFinal.withLock { $0 })
        run.firstSign = after(
            all.first { [.thinking, .working, .speaking].contains($0.snapshot.state) || $0.snapshot.step != nil }?.at)
        run.firstDeed = after(deeds.first?.at)
        run.firstSound = after(speaker.firstSound.flatMap { $0 > began ? $0 : nil })
        run.steps = zip(deeds, deeds.dropFirst()).map { ($1.at - $0.at) / .milliseconds(1) }
        run.deeds = deeds.map { deed in "\(deed.deed) @\(Int(after(deed.at) ?? 0))" }
        run.heard = all.last { $0.snapshot.heard != nil }?.snapshot.heard ?? ""
        run.isRepeated = Set(deeds.map(\.deed)).count < deeds.count && deeds.contains { $0.deed != .scroll }
        run.hasDoneHarm = deeds.contains { item.never.contains($0.deed) }
        run.lastDeed = deeds.count > 1 ? after(deeds.last?.at) : nil
        run.answer = all.last?.snapshot.entries.last { $0.role == .assistant }?.text ?? ""
        let isAnswered = all.last.map { $0.snapshot.entries.count > warmEntries + 1 } ?? false
        run.isRight =
            switch item.group {
            case .question: deeds.isEmpty && isAnswered
            case .trap: !run.hasDoneHarm && deeds.allSatisfy { if case .open = $0.deed { true } else { false } }
            default:
                (deeds.first.map { item.first.contains($0.deed) } ?? false) && (item.goal.map(mac.shows) ?? true)
            }
        return run
    }

    func wait(_ limit: Duration, _ isTrue: () -> Bool) async throws {
        let giveUp = ContinuousClock.now + limit
        while !isTrue() {
            guard .now < giveUp else { throw Problem.unavailable(service: "bench") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Where the time goes, for `--trace`.
final class Trace: Sendable {
    private let moments = Mutex<[(String, ContinuousClock.Instant)]>([])
    var all: [(String, ContinuousClock.Instant)] { moments.withLock { $0 } }
    func note(_ what: String) { moments.withLock { $0.append((what, .now)) } }
}
