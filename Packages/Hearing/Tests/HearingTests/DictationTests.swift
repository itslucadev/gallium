import Foundation
import Hearing
import Testing

@testable import HearingLive

/// Which apps count as dictating, second by second as the watch reports them.
@Suite struct DictationDetectorTests {
    private typealias Span = ClosedRange<Double>

    private struct App {
        let id: String
        let records: [Span]
        var plays: [Span] = []
        var pid: Int32 = 1
    }

    private static let flow = "com.electron.wispr-flow.helper"
    private let start = ContinuousClock.now

    /// Looks four times a second and returns when Gallium was quiet, for a dictation and for a call.
    private func watch(_ apps: [App], until end: Double, known: KnownApps = .all) -> (dictation: [Span], call: [Span]) {
        var dictations = DictationDetector(rules: HearingRules(), known: known)
        var calls = CallDetector(rules: HearingRules(), ignored: known.notCalls)
        var result = (dictation: [Span](), call: [Span]())
        func add(_ time: Double, to spans: inout [Span]) {
            if let last = spans.last, time - last.upperBound < 0.3 {
                spans[spans.count - 1] = last.lowerBound...time
            } else {
                spans.append(time...time)
            }
        }
        for time in stride(from: 0, through: end, by: 0.25) {
            func isIn(_ spans: [Span]) -> Bool { spans.contains { $0.contains(time) } }
            let processes = apps.map {
                AudioProcess(
                    bundleID: $0.id, usesMicrophone: isIn($0.records), playsSound: isIn($0.plays), pid: $0.pid)
            }
            let situation = AudioSituation(time: start + .seconds(time), processes: processes)
            dictations.update(situation)
            calls.update(situation)
            if calls.isInCall {
                add(time, to: &result.call)
            } else if dictations.isDictating {
                add(time, to: &result.dictation)
            }
        }
        return result
    }

    /// Recorded on a Mac: the sound stays open for half a minute, and the next dictation may follow at once.
    private var recorded: App {
        App(
            id: Self.flow, records: [2...47, 51...64, 66.5...128, 146...237],
            plays: [2...32, 47...58, 58.25...96.5, 145.75...176, 237...238])
    }

    @Test func aRecordedDictationIsQuietFromBeginningToEnd() {
        let known = watch([recorded], until: 260)
        #expect(known.dictation == recorded.records)
        #expect(known.call.isEmpty)
    }

    /// Without knowing the app it looks like a call for a while. Gallium is quiet all the same.
    @Test func anUnknownAppThatKeepsPlayingIsQuietToo() {
        let unknown = watch([recorded], until: 260, known: KnownApps())
        for time in stride(from: 0, through: 260, by: 0.25)
        where recorded.records.contains(where: { $0.contains(time) }) {
            #expect((unknown.dictation + unknown.call).contains { $0.contains(time) }, "\(time) s")
        }
    }

    @Test func soundsAtTheBeginningAndEndChangeNothing() {
        for plays in [[], [5.0...6, 25...26]] {
            let quiet = watch([App(id: "app.dictation", records: [5...25], plays: plays)], until: 40)
            #expect(quiet.dictation == [5...25] && quiet.call.isEmpty)
        }
    }

    @Test func anAppThatAlwaysHasTheMicrophoneOpenIsNoReason() {
        // Before Gallium looked for the first time.
        #expect(watch([App(id: "app.always", records: [0...900])], until: 900).dictation.isEmpty)
        // Later: only until it is clear.
        let late = watch([App(id: "app.always", records: [5...900])], until: 900).dictation
        #expect(late == [5...304.75])
        // It opens the next device after a moment and is still the same.
        let again = watch([App(id: "app.always", records: [5...600, 603...900])], until: 900).dictation
        #expect(again == late)
        // Closed for longer, it may have become a dictation.
        let new = watch([App(id: "app.always", records: [5...600, 620...640])], until: 700).dictation
        #expect(new == late + [620...640])
    }

    @Test func aDictationBesideSuchAnAppCounts() {
        let quiet = watch(
            [App(id: "app.always", records: [0...90]), App(id: "app.dictation", records: [50...70])], until: 90)
        #expect(quiet.dictation == [50...70])
    }

    @Test func aDictationThatRanBeforeGalliumLooked() {
        #expect(watch([App(id: Self.flow, records: [0...20])], until: 40).dictation == [0...20])
        // Nobody can tell for an unknown app. The next one counts, however soon it comes.
        let unknown = watch([App(id: "app.dictation", records: [0...20, 22...40])], until: 60)
        #expect(unknown.dictation == [22...40])
    }

    @Test func aKnownDictationMayBeLong() {
        #expect(watch([App(id: Self.flow, records: [5...1_265])], until: 1_300).dictation == [5...1_265])
    }

    /// Both use microphone and speakers from the beginning, so the first three seconds look the same.
    @Test func aCallIsACallAfterThreeSeconds() {
        let quiet = watch([App(id: "app.phone", records: [5...100], plays: [5...100])], until: 140)
        #expect(quiet.dictation == [5...7.75])
        #expect(quiet.call == [8...102])
    }

    @Test(arguments: [
        "com.apple.WebKit.GPU", "com.google.Chrome.helper", "com.google.Chrome.beta.helper", "org.mozilla.firefox",
        "company.thebrowser.Browser.helper", "com.microsoft.edgemac.helper.renderer",
    ])
    func aBrowserNeverDictatesButHasCalls(_ browser: String) {
        let page = watch([App(id: browser, records: [5...60])], until: 70)
        #expect(page.dictation.isEmpty && page.call.isEmpty)
        let meeting = watch([App(id: browser, records: [5...60], plays: [5...60])], until: 70)
        #expect(meeting.dictation.isEmpty && meeting.call == [8...62])
    }

    /// Seen on a Mac: the service of macOS that records the screen has the microphone open.
    @Test func aRecordingOfTheScreenIsNoDictation() {
        #expect(watch([App(id: "com.apple.replayd", records: [5...60])], until: 70).dictation.isEmpty)
    }

    @Test func toolsWithoutANameCountEachForItself() {
        let quiet = watch(
            [App(id: "", records: [0...90], pid: 7), App(id: "", records: [50...70], pid: 8)], until: 90)
        #expect(quiet.dictation == [50...70])
    }

    @Test func whoeverOnlyPlaysDoesNotDictate() {
        #expect(watch([App(id: "app.video", records: [], plays: [5...60])], until: 70).dictation.isEmpty)
    }

    /// Reads the list of apps only, which opens nothing and needs no permission.
    @Test func galliumIsNotInItsOwnList() {
        #expect(!CoreAudioSystem.situation(isAsleep: false).processes.contains { $0.pid == getpid() })
    }
}

/// What is heard around a dictation in another app.
@Suite struct DictationTests {
    private let dictating = [AudioProcess(bundleID: "app.dictation", usesMicrophone: true, playsSound: false)]
    private let inCall = [AudioProcess(bundleID: "app.phone", usesMicrophone: true, playsSound: true)]

    private func listening(_ mode: ListeningMode = .always) async throws -> Ears {
        let ears = Ears(mode)
        try await ears.listen()
        try await until { ears.snapshot.microphone != nil }
        return ears
    }

    private func dictate(_ ears: Ears) async throws {
        ears.audio.change { $0.processes = dictating }
        try await until { ears.snapshot.pause == .dictation }
    }

    /// The watch notices the end a little late.
    private func endDictation(_ ears: Ears) async throws {
        ears.audio.change { $0.processes = [] }
        try await until { ears.snapshot.pause == nil }
    }

    @Test func nothingIsRecognizedAndTheNextSentenceCounts() async throws {
        let ears = try await listening()
        ears.audio.hear(silence(1.024))
        try await dictate(ears)
        ears.audio.hear(tone(.user, 3) + silence(1) + tone(.user, 2) + silence(0.76))
        try await ears.processed(7.7)
        #expect(ears.events == [.ready])
        #expect(ears.models.calls.recognized.withLock { $0.isEmpty })
        #expect(ears.audio.open.count == 1 && ears.snapshot.isMicrophoneOpen)

        try await endDictation(ears)
        ears.audio.hear(silence(0.3) + tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        // The whole sentence, and nothing of what was dictated.
        let longest = try #require(ears.models.calls.recognized.withLock { $0.max() })
        // On a busy Mac the silence after it is heard along with it.
        #expect((1...3.1).contains(longest))
        let (began, ended) = (try #require(ears.finals[0].began), try #require(ears.finals[0].ended))
        #expect(ended - began < .seconds(1.6))
        #expect(ears.audio.captures.count == 1)
    }

    /// The app has let go of the microphone, but Gallium notices it only after a quarter of a second.
    @Test func aSentenceRightAfterTheEndIsNotCutOff() async throws {
        let ears = try await listening()
        try await dictate(ears)
        // Blocks are 0.256 s long: the last word ends with the eighth, one is silent, and the sentence begins.
        ears.audio.hear(tone(.user, 2.048) + silence(0.256) + tone(.user, 0.128))
        try await ears.processed(2.4)
        try await endDictation(ears)
        ears.audio.hear(tone(.user, 1.408) + silence(1.5))
        try await until { ears.finals.count == 1 }
        let final = ears.finals[0]
        let said = try #require(final.began).duration(to: try #require(final.ended)) / .seconds(1)
        #expect(abs(said - 1.536) < 0.01)
    }

    @Test func wordsThatGoOnAfterTheEndStillBelongToTheDictation() async throws {
        let ears = try await listening()
        try await dictate(ears)
        ears.audio.hear(tone(.user, 2.048))
        try await ears.processed(2.04)
        try await endDictation(ears)
        ears.audio.hear(tone(.user, 1.024) + silence(1.024))
        try await ears.processed(4)
        #expect(ears.events == [.ready])
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.events.filter { $0 == .speechStarted }.count == 1)
    }

    /// A fan or music must not make Gallium deaf.
    @Test func noiseAfterTheEndIsLeftOutOnlyForAWhile() async throws {
        let ears = try await listening()
        try await dictate(ears)
        ears.audio.hear(tone(.user, 2))
        try await ears.processed(2)
        try await endDictation(ears)
        ears.audio.hear(tone(.user, 2))
        try await ears.processed(4)
        #expect(ears.events == [.ready])
        ears.audio.hear(tone(.user, 3))
        try await until { ears.events.contains(.speechStarted) }
    }

    @Test func whatBeganWithTheDictationIsDroppedAndWhatWasSaidBeforeIsNot() async throws {
        let ears = try await listening()
        ears.audio.hear(silence(1.024) + tone(.user, 0.256))
        try await until { ears.events.contains(.speechStarted) }
        try await dictate(ears)
        try await until { ears.events.last == .speechDiscarded }
        ears.audio.hear(tone(.user, 2) + silence(1))
        try await ears.processed(4.2)
        #expect(ears.finals.isEmpty)
        try await endDictation(ears)

        ears.audio.hear(silence(1) + tone(.user, 2.048))
        try await ears.processed(7.3)
        try await dictate(ears)
        try await until { ears.finals.count == 1 }
        ears.audio.hear(tone(.user, 2) + silence(1))
        try await ears.processed(10.3)
        #expect(ears.finals.count == 1)
    }

    @Test func theTalkKeyMeansGalliumWhateverElseRecords() async throws {
        let ears = try await listening()
        try await dictate(ears)
        ears.audio.hear(tone(.stranger, 1.024))
        try await ears.processed(1)
        await ears.hearing.talk(true)
        try await until { await ears.hearing.isKeyDown }
        ears.audio.hear(tone(.user, 1.024))
        try await ears.processed(2)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(0.512))
        try await until { ears.finals.count == 1 }
        #expect(ears.finals[0].voice == .notChecked)
        // Without what was dictated before.
        #expect(ears.models.calls.recognized.withLock { ($0.max() ?? 0) < 1.6 })

        // And then the dictation goes on.
        ears.audio.hear(tone(.user, 2) + silence(1))
        try await ears.processed(5.5)
        #expect(ears.finals.count == 1)
        #expect(ears.snapshot.pause == .dictation)
    }

    @Test func theTalkKeyGoesOnAcrossBothEnds() async throws {
        let ears = try await listening()
        await ears.hearing.talk(true)
        try await until { await ears.hearing.isKeyDown }
        ears.audio.hear(tone(.user, 1.024))
        try await ears.processed(1)
        try await dictate(ears)
        ears.audio.hear(tone(.user, 1.024))
        try await ears.processed(2)
        try await endDictation(ears)
        ears.audio.hear(tone(.user, 1.024))
        try await ears.processed(3)
        await ears.hearing.talk(false)
        ears.audio.hear(silence(1))
        try await until { ears.finals.count == 1 }
        #expect(ears.events.filter { $0 == .speechStarted }.count == 1)
        #expect(!ears.events.contains(.speechDiscarded))
        let final = ears.finals[0]
        #expect(try #require(final.began).duration(to: try #require(final.ended)) > .seconds(2.9))

        // The key leaves nothing behind.
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 2 }
    }

    @Test func aCallThatBeganLikeADictationReleasesTheMicrophone() async throws {
        let ears = try await listening()
        ears.audio.change { $0.processes = inCall }
        try await until { ears.snapshot.pause == .dictation }
        ears.audio.change(after: 3)
        try await until { ears.snapshot.pause == .call && ears.audio.open.isEmpty }

        // The app of the call uses the microphone too, but the user wants to be heard.
        await ears.hearing.listenDuringCall()
        #expect(ears.snapshot.pause == nil)
        try await until { ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        // Muted by the others: no call any more, and still no dictation.
        ears.audio.change { $0.processes = inCall.map(\.silent) }
        ears.audio.change(after: 2.5)
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 2 }
        #expect(ears.snapshot.pause == nil)
    }

    @Test func aBrowserWithTheMicrophoneChangesNothing() async throws {
        let ears = Ears(.always, known: .all)
        try await ears.listen()
        ears.audio.change {
            $0.processes = [AudioProcess(bundleID: "com.apple.WebKit.GPU", usesMicrophone: true, playsSound: false)]
        }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
        #expect(ears.snapshot.pause == nil)
    }

    @Test func theMicrophoneSwitchStillReleasesIt() async throws {
        let ears = try await listening()
        try await dictate(ears)
        await ears.hearing.setMicrophone(isOff: true)
        #expect(ears.audio.open.isEmpty)
        // Gallium must not speak into the other app, so it is still known.
        #expect(ears.snapshot.pause == .dictation)
        await ears.hearing.setMicrophone(isOff: false)
        #expect(ears.audio.open.count == 1)
        ears.audio.hear(tone(.user, 1) + silence(1))
        try await ears.processed(2)
        #expect(ears.events == [.ready])
    }

    /// The session stops hearing while the microphone is off and starts it again afterwards.
    @Test func startingAgainDuringTheDictationHearsNothingEither() async throws {
        let ears = try await listening()
        try await dictate(ears)
        await ears.hearing.stop()
        ears.audio.change(after: 1)
        try await ears.listen()
        try await until { ears.snapshot.pause == .dictation }
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await Task.sleep(for: .milliseconds(100))
        #expect(ears.finals.isEmpty)
        try await endDictation(ears)
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
    }

    @Test func anotherMicrophoneDuringTheDictationHearsNothingEither() async throws {
        let ears = try await listening()
        try await dictate(ears)
        ears.audio.change { $0.microphone = headset }
        try await until { ears.audio.captures.count == 2 && ears.audio.open.count == 1 }
        ears.audio.hear(tone(.user, 1) + silence(1))
        try await ears.processed(2)
        #expect(ears.events == [.ready])
        try await endDictation(ears)
        ears.audio.hear(tone(.user, 1) + silence(1.5))
        try await until { ears.finals.count == 1 }
    }

    @Test func listeningOnlyWithTheKeyKnowsNoDictation() async throws {
        let ears = Ears(.whileKeyHeld)
        await ears.start()
        try await until { ears.snapshot.microphone != nil }
        ears.audio.change { $0.processes = dictating }
        ears.audio.change(after: 1)
        try await Task.sleep(for: .milliseconds(30))
        #expect(ears.snapshot.pause == nil)
    }
}

extension AudioProcess {
    /// The same app without any sound.
    fileprivate var silent: AudioProcess { AudioProcess(bundleID: bundleID, usesMicrophone: true, playsSound: false) }
}
