import Foundation
import Hearing
import HearingLive
import Synchronization

/// The live test of ADR 0002: real microphone, real speakers. Prints numbers only, never what was said, keeps no
/// audio and deletes its voiceprint at the end.
@main
final class HearingCheck: Sendable {
    private static let german =
        "Öffne bitte den Browser und suche nach dem Wetter für morgen. Danach schreibst du eine "
        + "kurze Notiz mit dem Titel Einkauf und liest mir die Liste noch einmal vor."
    private static let english =
        "Please open the calendar and show me the next week. Then move the meeting on Tuesday "
        + "to the afternoon and tell everyone about the change."
    private static let story =
        "The library opens at nine in the morning. Many people come to read the newspaper, and "
        + "some stay until the evening. On the second floor there is a small cafe with a view over the river. "

    static func main() async throws {
        print(
            """
            Live hearing test, about six minutes. Built-in speakers and microphone, normal volume, no headphones.
            It opens the microphone and records the sound of the Mac, on this Mac only. Nothing is saved or uploaded.
            Allow Microphone when asked. For system audio, add your terminal app under System Settings, Privacy &
            Security, Screen & System Audio Recording, and start it again.
            """)
        let check = HearingCheck()
        do {
            try await check.enroll()
            try await check.steps()
        } catch {
            print("Stopped: \(error)")
        }
        await check.hearing.stop()
        try await check.hearing.forgetVoice(for: nil)
        print("\nThe microphone is released: the orange dot in the menu bar must be gone. The voiceprint is deleted.")
    }

    private let hearing = LiveHearing(mode: .always, voiceprintService: "app.getgallium.hearing-check")
    private let events = Mutex<[HearingEvent]>([])

    private func enroll() async throws {
        wait("Enrollment", "Read six sentences aloud, one after the other: three in German, three in English.")
        let began = ContinuousClock.now
        for try await event in hearing.enroll(in: Locale.Language(identifier: "de")) {
            switch event {
            case .preparing(let progress): print("\rDownloading models: \(Int(progress * 100)) %", terminator: "")
            case .read(let sentence, let number, let count): print("\n\(number)/\(count)  \(sentence)")
            case .language, .hearing: break
            case .tryAgain(let hint): print("  Again: \(String(localized: hint.text))")
            case .finished: print("Enrolled in \(ContinuousClock.now - began). Goal: under a minute.")
            }
        }
    }

    private func steps() async throws {
        listen()
        await step("German", "Read: \(Self.german)", 20, said: Self.german, goal: "word errors at most 10 %")
        await step("English", "Read: \(Self.english)", 18, said: Self.english, goal: "word errors at most 10 %")
        await step("Quiet", "Say nothing. Type on the keyboard.", 15, goal: "0 detections, processor under 5 %")

        wait("Timing", "Say nothing. A voice plays for ten seconds.")
        await hearing.stop()
        let voice = play(Self.story)
        let timing = try await LoopbackTiming.measure(seconds: 8)
        voice.terminate()
        print(
            "  Echo \(Int(timing.delay)) ms after the loopback, clarity \(timing.clarity), microphone "
                + "\(Int(timing.level)) dBFS. Goal: 0 ms or more; below -40 ms cancelling fails.")
        if !timing.heardSystemAudio { print("  There was no system audio: the permission is missing.") }
        listen()

        await step(
            "Own voice", "Say nothing. A voice plays.", 25, plays: Self.story, goal: "at most 1 detection, 0 accepted")
        await step(
            "Interrupting", "Read while the voice plays: \(Self.german)", 22, said: Self.german, plays: Self.story,
            goal: "word errors at most 25 %")
        await step("Video", "Start a video with speech, then say nothing.", 30, goal: "at most 1 detection, 0 accepted")
        await step(
            "Someone else", "Stop the video. Someone else talks near the Mac.", 30, goal: "at most 1 in 10 accepted")
        await step(
            "Dictation app", "Start your dictation app so that it records, then read: \(Self.english)", 25,
            said: Self.english, goal: "not paused, word errors at most 10 %")
        await step(
            "Call", "Stop dictating. Start a FaceTime call or a call in the browser now.", 25, goal: "paused: call")
        await step("After the call", "Hang up.", 10, goal: "not paused, microphone open")
        await step(
            "Other microphone", "Connect or choose another microphone, then read: \(Self.german)", 30,
            said: Self.german, goal: "the new microphone, word errors at most 10 %")
    }

    private func listen() {
        let stream = hearing.start()
        Task {
            do {
                for try await event in stream { events.withLock { $0.append(event) } }
            } catch {
                print("Hearing failed: \(error)")
            }
        }
    }

    /// Runs one step and prints what was heard, in numbers.
    private func step(
        _ name: String, _ instruction: String, _ seconds: Int, said: String? = nil, plays: String? = nil, goal: String
    ) async {
        wait(name, instruction)
        events.withLock { $0 = [] }
        let processor = Self.processorSeconds()
        let voice = plays.map { play(String(repeating: $0, count: 6)) }
        await hearing.ownVoice(isAudible: voice != nil)
        try? await Task.sleep(for: .seconds(seconds))
        voice?.terminate()
        await hearing.ownVoice(isAudible: false)
        let load = (Self.processorSeconds() - processor) / Double(seconds) * 100

        let heard = events.withLock { $0 }
        let finals = heard.compactMap { event in
            if case .utterance(let utterance) = event, utterance.isFinal { utterance } else { nil }
        }
        var line = "  \(heard.count { $0 == .speechStarted }) detections, \(finals.count) accepted ("
        line += finals.map(\.voice.rawValue).joined(separator: ", ") + ")"
        if let said {
            let errors = WordErrors.rate(finals.map(\.text).joined(separator: " "), said)
            line += ", word errors \(Int(errors * 100)) %"
        }
        print(line + ", processor \(Int(load)) %")
        for await now in hearing.snapshots() {
            let pause = now.pause.map { "\($0)" } ?? "no"
            print(
                "  \(now.microphone?.name ?? "no microphone"), open: \(now.isMicrophoneOpen), paused: \(pause), echo: \(now.echo)"
            )
            break
        }
        print("  Goal: \(goal)")
    }

    private func wait(_ name: String, _ instruction: String) {
        print("\n--- \(name) ---\n\(instruction)\nPress Return to begin.", terminator: " ")
        _ = readLine()
    }

    private func play(_ text: String) -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", "Daniel", text]
        try? process.run()
        return process
    }

    private static func processorSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }
}
