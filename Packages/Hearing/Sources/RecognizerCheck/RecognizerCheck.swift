import Foundation
import Hearing

@testable import Downloads
@testable import HearingLive

/// Compares recognizers on the same audio. Nothing is audible, nothing is recorded.
///
///     recognizer-check voices               only makes the voices, once
///     recognizer-check <parakeet|folder of Parakeet Ultra> [--groups shortGerman,names] [--noise 10]
///     recognizer-check --program <path> [its arguments] -- [...]   a recognizer outside of Gallium, see `ProgramRecognizer`
///     recognizer-check --address <address on Hugging Face> [folder for the download]
///     recognizer-check <...> --nothing      audio without speech
///     recognizer-check <...> --length       time against length
///     recognizer-check <...> --patience <ms>  what the clips for short speech may take, else as in the app
///     recognizer-check <...> --recordings   a JSON object {"text", "wave" (base64), "group"} per line from the input;
///                                           prints numbers only
@main
struct RecognizerCheck {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else { return print("usage: see the source") }
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if arguments[1] == "voices" { return try await voices() }
        if arguments[1] == "--address" { return try await address(arguments[2], arguments.dropFirst(3).first) }
        var subject =
            if arguments[1] == "--program" {
                Subject(
                    name: "program",
                    recognizer: try ProgramRecognizer(Array(arguments[2...].prefix { $0 != "--" })))
            } else { try await Subject.load(arguments[1]) }
        if let patience = value("--patience").flatMap(Int.init) { subject.patience = .milliseconds(patience) }
        if arguments.contains("--nothing") {
            try await nothing(subject)
        } else if arguments.contains("--length") {
            try await length(subject)
        } else if arguments.contains("--recordings") {
            try await recordings(subject)
        } else {
            let groups = value("--groups").map {
                $0.split(separator: ",").compactMap { SpokenCase.Group(rawValue: String($0)) }
            }
            try await spoken(subject, groups ?? SpokenCase.Group.allCases, value("--noise").flatMap(Float.init))
        }
    }

    /// What Gallium finds at an address. With a folder it is downloaded there, tried and used, as in the app.
    private static func address(_ address: String, _ folder: String?) async throws {
        let models = LiveSpeechModels(folder: folder.map { URL(filePath: $0) } ?? .temporaryDirectory)
        let offer: SpeechModelOffer
        do { offer = try await models.look(at: address) } catch {
            let refusal = error as? SpeechModelRefusal
            return print("REFUSED \(refusal?.message.map { String(localized: $0) } ?? "\(error)")")
        }
        print("FOUND \(offer.repository) \(offer.commit), \(offer.license ?? "no license"), \(offer.format)")
        for variant in offer.variants { print("  \(variant.name), \(variant.size / 1_000_000) MB") }
        guard folder != nil else { return }
        let recognizer = try await models.loaded()
        let id = try await models.add(offer.variants[0], of: offer)
        await models.use(id)
        for await snapshot in await models.snapshots() {
            let state = snapshot[id]?.state
            if snapshot.inUse == id || state == .broken { print("\(state!), in use: \(snapshot.inUse ?? "-")") }
            if case .failed = state { print("\(state!)") } else if snapshot.inUse != id, state != .broken { continue }
            break
        }
        for item in SpokenCase.all.prefix(6) {
            let audio = Audio.silence(0.5) + (try Audio.say(item.text, item.voices[0])) + Audio.silence(0.3)
            print("  \(item.text) -> \(try await recognizer.text(of: audio, speech: UUID()))")
        }
        await models.stop()
    }

    private static func voices() async throws {
        let all = SpokenCase.all.flatMap { item in item.voices.map { (item.text, $0) } }
        try await withThrowingTaskGroup { group in
            for part in 0..<4 {
                group.addTask {
                    for index in stride(from: part, to: all.count, by: 4) {
                        _ = try Audio.say(all[index].0, all[index].1)
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    private static func spoken(_ subject: Subject, _ groups: [SpokenCase.Group], _ noise: Float?) async throws {
        var all: [String: Tally] = [:]
        var seed: UInt64 = 1
        for item in SpokenCase.all where groups.contains(item.group) {
            for voice in item.voices {
                var speech = Audio.silence(0.5) + (try Audio.say(item.text, voice)) + Audio.silence(0.3)
                seed += 1
                if let noise { speech = Audio.mixed(speech, decibels: noise, seed: seed) }
                let (heard, took) = try await subject.hear(speech)
                let isRight = Tally.isRight(heard, item.text)
                all["\(item.group)", default: Tally()].add(heard, item.text, took)
                if !isRight { print("  \(voice.prefix(5)): \(item.text) -> \(heard)") }
            }
        }
        report(all)
    }

    private static func recordings(_ subject: Subject) async throws {
        struct Line: Decodable {
            let text: String
            let wave: Data
            let group: String
        }
        var all: [String: Tally] = [:]
        var row = ""
        while let line = readLine() {
            let item = try JSONDecoder().decode(Line.self, from: Data(line.utf8))
            let audio = item.wave.dropFirst(44).withUnsafeBytes { bytes in
                (0..<bytes.count / 2).map {
                    Float(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32_768
                }
            }
            let (heard, took) = try await subject.hear(audio)
            all[item.group, default: Tally()].add(heard, item.text, took)
            row += Tally.isRight(heard, item.text) ? "1" : "0"
        }
        // To compare two recognizers recording by recording.
        print("ROW \(row)")
        report(all)
    }

    private static func nothing(_ subject: Subject) async throws {
        var clips: [(String, [Float])] = []
        for seconds in [1.0, 2.0, 4.0] {
            let count = Int(seconds * 16_000)
            clips += [
                ("silence", Audio.silence(seconds)), ("hum", Audio.hum(count)), ("melody", Audio.melody(count)),
            ]
            for seed in 1...4 as ClosedRange<UInt64> {
                clips += [
                    ("fan", Audio.fan(count, level: 0.003 * Float(seed * seed), seed: seed)),
                    ("typing", Audio.typing(count, seed: seed)),
                ]
            }
        }
        // Real noise and music, if there is a folder with it.
        if let folder = ProcessInfo.processInfo.environment["GALLIUM_NOISES"] {
            for file in try FileManager.default.contentsOfDirectory(
                at: URL(filePath: folder), includingPropertiesForKeys: nil)
            where file.pathExtension == "wav" {
                let audio = try Audio.read(file)
                for index in 0..<12 where audio.count > (index + 1) * 48_000 {
                    clips.append(
                        (
                            file.deletingPathExtension().lastPathComponent,
                            Array(audio[index * 48_000..<index * 48_000 + 32_000])
                        ))
                }
            }
        }
        var (words, counts): ([String: Int], [String: Int]) = ([:], [:])
        for (name, audio) in clips {
            let (heard, _) = try await subject.hear(audio)
            counts[name, default: 0] += 1
            if heard.contains(where: { $0.isLetter || $0.isNumber }) {
                words[name, default: 0] += 1
                print("  \(name): \(heard.prefix(80))")
            }
        }
        for name in counts.keys.sorted() {
            print("NOTHING \(subject.name) \(name): words in \(words[name] ?? 0) of \(counts[name]!)")
        }
    }

    private static func length(_ subject: Subject) async throws {
        let speech = try Audio.say(SpokenCase.all.filter { $0.isGerman }.map(\.text).joined(separator: ". "), "Anna")
        for seconds in [1, 2, 3, 5, 8, 12, 20] {
            var all: [Double] = []
            for _ in 0..<8 {
                let took = try await ContinuousClock().measure {
                    _ = try await subject.recognizer.text(of: Array(speech.prefix(seconds * 16_000)), speech: UUID())
                }
                all.append(took / .milliseconds(1))
            }
            print("LENGTH \(subject.name) \(seconds) s: median \(Tally.ms(all, 0.5)), p90 \(Tally.ms(all, 0.9)) ms")
        }
    }

    private static func report(_ all: [String: Tally]) {
        var sum = Tally()
        for (name, tally) in all.sorted(by: { $0.key < $1.key }) {
            print("RESULT \(name): \(tally.text)")
            sum.add(tally)
        }
        print("RESULT all: \(sum.text)")
    }
}

/// A recognizer the way the app uses it.
struct Subject {
    let name: String
    let recognizer: any SpeechRecognizer
    var clips: [[Float]] = []
    var patience = HearingRules().patienceForClips

    static func load(_ name: String) async throws -> Subject {
        let models = URL.applicationSupportDirectory.appending(path: "Gallium/Models")
        let start = ContinuousClock.now
        if name == "parakeet" {
            let source = FluidModels(folder: models, speech: LiveSpeechModels(folder: models))
            let toolkit = try await source.load([.recognizer]) { _ in }
            var clips: [[Float]] = []
            while clips.isEmpty {
                clips = await toolkit.clips.ready()
                try await Task.sleep(for: .milliseconds(100))
            }
            print("LOADED \(name) in \(ContinuousClock.now - start)")
            return Subject(name: name, recognizer: toolkit.recognizer, clips: clips)
        }
        let source = SystemVoiceClips()
        var clips: [[Float]] = []
        while clips.isEmpty {
            clips = await source.ready()
            try await Task.sleep(for: .milliseconds(100))
        }
        let recognizer = try await ParakeetRecognizer(folder: URL(filePath: name), version: .ultra)
        return Subject(name: "ultra", recognizer: recognizer, clips: clips)
    }

    func hear(_ audio: [Float]) async throws -> (String, Double) {
        let start = ContinuousClock.now
        // The app does this only for speech under 1.5 s; the audio here has 0.8 s of silence around it.
        let isShort = audio.count < HearingRules().shortSpeech + 12_800
        let text =
            isShort && !clips.isEmpty
            ? try await ShortSpeech.text(
                of: audio, after: clips, with: recognizer, patience: patience)
            : try await recognizer.text(of: audio, speech: UUID())
        return (text, (ContinuousClock.now - start) / .milliseconds(1))
    }
}

struct Tally {
    var (count, right, errors, words) = (0, 0, 0.0, 0)
    var times: [Double] = []

    mutating func add(_ heard: String, _ said: String, _ took: Double) {
        let length = said.split(separator: " ").count
        count += 1
        if Self.isRight(heard, said) { right += 1 } else { errors += WordErrors.rate(heard, said) * Double(length) }
        words += length
        times.append(took)
    }

    mutating func add(_ other: Tally) {
        count += other.count
        right += other.right
        errors += other.errors
        words += other.words
        times += other.times
    }

    /// Where a word is split does not matter: "Git Hub" is GitHub.
    static func isRight(_ heard: String, _ said: String) -> Bool {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return plain(heard) == plain(said)
    }

    static func ms(_ all: [Double], _ part: Double) -> Int {
        all.isEmpty ? 0 : Int(all.sorted()[min(all.count - 1, Int(Double(all.count) * part))])
    }

    var text: String {
        "right \(right)/\(count) (\(100 * right / max(count, 1)) %), word errors \(Int((100 * errors / Double(max(words, 1))).rounded())) %, "
            + "median \(Self.ms(times, 0.5)) ms, p90 \(Self.ms(times, 0.9)) ms"
    }
}
