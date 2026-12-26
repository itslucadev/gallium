import Testing

@testable import VoiceLive

struct PlaybackTests {
    private func play(_ queue: inout PlaybackQueue, _ count: Int) -> [Float] {
        var samples = [Float](repeating: 9, count: count)
        samples.withUnsafeMutableBufferPointer { queue.play(into: $0, hostTime: 0, ticksPerSample: 1) }
        return samples
    }

    @Test func waitsForALead() {
        var queue = PlaybackQueue()
        queue.add([Float](repeating: 1, count: 2_000))
        #expect(play(&queue, 100).allSatisfy { $0 == 0 })
        queue.add([Float](repeating: 1, count: 400))
        #expect(play(&queue, 100).allSatisfy { $0 == 1 })
    }

    @Test func playsShortSentencesAtOnceAndReportsTheirEnd() {
        var queue = PlaybackQueue()
        queue.add([1, 1, 1])
        queue.addMark(7)
        queue.isEnded = true
        #expect(play(&queue, 5) == [1, 1, 1, 0, 0])
        #expect(!queue.isFinished)
        let marks = queue.takeRecords().records.compactMap { if case .reached(let id) = $0 { id } else { nil } }
        #expect(marks == [7])
        #expect(queue.isFinished)
    }

    @Test func takesBackOnlyWhatWasNotPlayed() {
        var queue = PlaybackQueue()
        for _ in 0..<3 { queue.add([Float](repeating: 1, count: 1_000)) }
        queue.cut(to: 2_500)
        #expect(queue.added == 2_500)
        _ = play(&queue, 1_200)
        queue.cut(to: 100)
        #expect(queue.added == 1_200)
        queue.add([Float](repeating: 0.5, count: 10))
        queue.isEnded = true
        #expect(play(&queue, 12) == [Float](repeating: 0.5, count: 10) + [0, 0])
    }

    @Test func aPauseLosesNothing() {
        var queue = PlaybackQueue()
        queue.add((0..<4_800).map { Float($0 + 1) })
        queue.addMark(1)
        queue.isEnded = true
        _ = play(&queue, 1_000)
        queue.pause()
        let silent = play(&queue, 1_000)
        #expect(silent[..<120].contains { $0 > 0 } && silent[120...].allSatisfy { $0 == 0 })
        #expect(!queue.isWaitingForOutput, "a paused voice is not a broken speaker")
        #expect(!queue.isFinished)
        // Goes on with what was played last.
        queue.resume(after: [998, 999, 1_000])
        #expect(play(&queue, 5)[...] == [998, 999, 1_000, 1_001, 1_002])
        _ = play(&queue, 4_800)
        #expect(queue.played == 4_800)
        _ = queue.takeRecords()
        #expect(queue.isFinished)
    }

    @Test func goesOnFromTheLastPauseBetweenWords() {
        let word = [Float](repeating: 0.5, count: 9_600)
        let played = word + [Float](repeating: 0, count: 960) + word
        let again = SpeechPlayer.lastWords(of: played)
        #expect(again.startIndex == 9_600)
        #expect(SpeechPlayer.lastWords(of: []).isEmpty)
    }

    @Test func fadesOutWithinFiveMilliseconds() {
        var queue = PlaybackQueue()
        queue.add([Float](repeating: 1, count: 5_000))
        _ = play(&queue, 10)
        var next = PlaybackQueue(after: queue)
        let samples = play(&next, 240)
        #expect(samples[0] > 0.9)
        #expect(samples[119...].allSatisfy { $0 == 0 })
    }
}
