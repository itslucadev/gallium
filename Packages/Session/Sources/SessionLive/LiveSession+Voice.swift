import Core
import Foundation

/// What is being spoken. An answer is spoken in segments, one after the other.
struct VoiceState {
    struct Segment {
        let id: UUID
        let run: UUID
        let text: AsyncStream<String>.Continuation
        var isOpen = true
        var task: Task<Void, Never>?
    }

    /// The first one is playing or about to; the rest wait.
    var segments: [Segment] = []
    var isAudible = false
    var endedAt: ContinuousClock.Instant?
    /// The user spoke over this part of the answer or began to dictate; the rest of it is text only.
    var isMuted = false
    /// The voice waits since then, because someone began to speak.
    var heldSince: ContinuousClock.Instant?
    /// The user wants to hear nothing more about this request.
    var quietRun: UUID?
    /// Everything the voice was given since it was last silent, to recognize its echo.
    var script = ""
    /// The sentences spoken to their end for the last request.
    var spoken: (run: UUID, sentences: [String])?
    /// The last segment or stop; the next one waits for it.
    var last: Task<Void, Never>?

    var isBusy: Bool { !segments.isEmpty }
}

extension LiveSession {
    func speak(_ piece: String, for run: UUID, in language: Locale.Language) {
        guard maySpeak, !output.isMuted, output.quietRun != run else { return }
        if output.segments.last?.isOpen != true {
            guard !piece.isBlank else { return }
            openSegment(for: run, in: language)
        }
        output.script = String((output.script + " " + piece).suffix(4_000))
        output.segments.last?.text.yield(piece)
    }

    /// Nothing more follows for now, so the voice need not wait for the end of the sentence.
    func flushVoice() {
        guard let index = output.segments.indices.last else { return }
        output.segments[index].text.finish()
        output.segments[index].isOpen = false
    }

    /// Silent at once. What was not spoken yet stays readable as text.
    func silence() {
        guard output.isBusy else { return releaseVoice() }
        // While somebody speaks, whatever is said next waits as well.
        if ears.speech == nil { output.heldSince = nil }
        let segments = output.segments
        output.segments = []
        for segment in segments {
            segment.text.finish()
            segment.task?.cancel()
        }
        let previous = output.last
        output.last = Task { [voice = parts.voice] in
            await voice.stop()
            // Unless someone speaks again already.
            if output.heldSince == nil { voice.hold(false) }
            await previous?.value
        }
        becameSilent()
        voiceChanged()
    }

    private func openSegment(for run: UUID, in language: Locale.Language) {
        if !output.isBusy, !mayBeEcho { output.script = "" }
        if output.spoken?.run != run { output.spoken = (run, []) }
        let (text, continuation) = AsyncStream<String>.makeStream()
        let id = UUID()
        let previous = output.last
        let task = Task {
            await previous?.value
            await play(id, text, language)
        }
        output.segments.append(VoiceState.Segment(id: id, run: run, text: continuation, task: task))
        output.last = task
    }

    private func play(_ id: UUID, _ text: AsyncStream<String>, _ language: Locale.Language) async {
        guard isPlaying(id) else { return }
        do {
            for try await event in parts.voice.speak(text, language: language) {
                guard isPlaying(id) else { return }
                switch event {
                case .started:
                    output.isAudible = true
                    tellHearing(isAudible: true)
                    machine.handle(.answerStarted)
                    voiceChanged()
                case .spoke(let sentence):
                    output.spoken?.sentences.append(sentence)
                }
                publish()
            }
        } catch {
            guard isPlaying(id) else { return }
            // The answer is there as text; the user learns why it is silent.
            notice = error as? Problem ?? .unexpected(detail: String(describing: type(of: error)))
        }
        guard isPlaying(id) else { return }
        output.segments.removeFirst()
        becameSilent()
        voiceChanged()
        publish()
    }

    private func isPlaying(_ id: UUID) -> Bool { output.segments.first?.id == id }

    private func becameSilent() {
        if output.isAudible {
            output.endedAt = clock.now()
            tellHearing(isAudible: false)
        }
        output.isAudible = false
        machine.handle(.answerEnded)
    }

    /// One after the other, so that the last word is the right one.
    private func tellHearing(isAudible: Bool) {
        let previous = ears.told
        ears.told = Task { [hearing = parts.hearing] in
            await previous?.value
            await hearing.ownVoice(isAudible: isAudible)
        }
    }

    /// Whether something heard now could be Gallium itself. A voice about to begin counts too.
    var mayBeEcho: Bool {
        output.isBusy || output.endedAt.map { clock.now() - $0 < rules.echoTail } ?? false
    }

    /// Someone speaks, and nobody knows yet whether it is for Gallium: silent, but nothing is lost.
    func holdVoice() {
        output.heldSince = output.heldSince ?? clock.now()
        parts.voice.hold(true)
    }

    /// Nobody speaks any more. After a long time nobody remembers what the answer was about, so it stays text.
    func releaseVoice() {
        guard ears.speech == nil, let since = output.heldSince else { return }
        if clock.now() - since > rules.voiceWaits, output.isBusy { return interruptVoice() }
        output.heldSince = nil
        guard !output.isBusy else { return parts.voice.hold(false) }
        // What was just silenced must not be heard for another moment.
        let previous = output.last
        output.last = Task { [voice = parts.voice] in
            await previous?.value
            if output.heldSince == nil { voice.hold(false) }
        }
    }

    /// The user spoke over the answer or dictates: silent at once, and the main model learns how far it got.
    func interruptVoice() {
        guard let segment = output.segments.first else { return }
        output.isMuted = true
        let heard = output.spoken?.sentences.joined(separator: " ") ?? ""
        if run?.id == segment.run { run?.exchange.heard = heard }
        conversation.wasInterrupted(segment.run, heard: heard)
        machine.handle(.answerInterrupted)
        silence()
    }
}
