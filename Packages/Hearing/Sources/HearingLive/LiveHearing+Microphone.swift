import Foundation
import Hearing

extension LiveHearing {
    private var wantsMicrophone: Bool {
        guard run != nil, toolkit != nil, !isEnrolling, let situation, !situation.isAsleep, situation.microphone != nil
        else { return false }
        return isKeyDown || speech?.isHeld == true || (isAlwaysOn && (pause == nil || pause == .dictation))
    }

    private var wantsReference: Bool {
        guard isAlwaysOn, canTap, toolkit?.canceller != nil, let situation, let lastPlayed,
            situation.output?.isHeadphones == false
        else { return false }
        return situation.playsOnSpeakers || lastPlayed.duration(to: situation.time) < rules.referenceStaysFor
    }

    /// Opens, changes or closes the microphone, whatever the situation asks for. While nothing works it is tried
    /// again with every situation, so at least once a second.
    func updateMicrophone() {
        defer { publish() }
        followDictation()
        guard wantsMicrophone, let situation else { return closeMicrophones() }
        if let current = microphone {
            if current.microphone != situation.microphone || isStuck(current, at: situation) { changeMicrophone() }
            // It was open only for the end of the last word.
            guard wantsMicrophone else { return }
        }
        // The next one is taking over.
        if nextMicrophone?.waiting.isEmpty == false { return }
        if microphone == nil {
            microphone = open(withReference: wantsReference)
        } else if microphone?.hasReference == wantsReference {
            nextMicrophone?.capture.close()
            nextMicrophone = nil
        } else if let next = nextMicrophone {
            guard isStuck(next, at: situation) else { return }
            // The microphone in use still works, so it stays.
            next.capture.close()
            nextMicrophone = nil
            canTap = false
        } else {
            nextMicrophone = open(withReference: wantsReference)
        }
        if microphone != nil, isKeyDown, speech == nil { beginHeldSpeech() }
    }

    private func isStuck(_ microphone: OpenMicrophone, at situation: AudioSituation) -> Bool {
        microphone.lastAudio.duration(to: situation.time) > rules.microphoneIsStuckAfter
    }

    private func open(withReference: Bool) -> OpenMicrophone? {
        do {
            let capture = try audio.open(withReference: withReference)
            let opened = OpenMicrophone(
                capture: capture, microphone: situation?.microphone, hasReference: withReference,
                lastAudio: situation?.time ?? .now)
            Task { [inbox] in
                for await piece in capture.audio { inbox.yield(.audio(opened.id, piece)) }
                inbox.yield(.captureEnded(opened.id))
            }
            return opened
        } catch {
            guard withReference else { return nil }
            // Without the sound of the Mac, but not deaf.
            canTap = false
            return microphone == nil ? open(withReference: false) : nil
        }
    }

    /// What was said into the old one is still recognized.
    private func changeMicrophone() {
        if let speech { finish(speech) }
        closeMicrophones()
        // Another device may allow it.
        canTap = true
    }

    func closeMicrophones() {
        microphone?.capture.close()
        nextMicrophone?.capture.close()
        microphone = nil
        nextMicrophone = nil
        if let speech { discard(speech) }
        speech = nil
        chain = nil
        recent = []
        dictation?.hasVoice = false
        segmenter = SpeechSegmenter(rules: rules)
        level.send(0)
    }

    func captureEnded(_ id: UUID) async {
        if nextMicrophone?.id == id, nextMicrophone?.waiting.isEmpty == true { nextMicrophone = nil }
        guard microphone?.id == id else { return }
        if var next = nextMicrophone, !next.waiting.isEmpty {
            let waiting = next.waiting
            next.waiting = []
            microphone = next
            nextMicrophone = nil
            publish()
            for piece in waiting { await take(piece, from: next.id) }
            return
        }
        changeMicrophone()
        // Opened again with the next situation, when the system knows the new device.
        publish()
    }

    func take(_ piece: CapturedAudio, from id: UUID) async {
        if nextMicrophone?.id == id {
            microphone?.capture.close()
            nextMicrophone?.lastAudio = piece.time
            nextMicrophone?.waiting.append(piece)
            return
        }
        guard microphone?.id == id, let toolkit, let run else { return }
        microphone?.lastAudio = piece.time
        checkReference(piece)
        let chain = chain ?? ListeningChain(rules: rules, toolkit: toolkit) { [level] in level.send($0) }
        self.chain = chain
        do {
            for block in try await chain.take(piece) {
                // It may have been closed meanwhile.
                guard self.chain === chain else { return }
                hear(block)
            }
            guard speech != nil else { return }
            let rest = await chain.rest
            guard self.chain === chain else { return }
            speech?.rest = rest
            follow()
        } catch {
            fail(error, run.id)
        }
    }

    /// macOS does not say whether system audio may be recorded; without permission there is only silence.
    /// So the test is Gallium's own voice, which must be in there.
    private func checkReference(_ piece: CapturedAudio) {
        guard let reference = piece.reference else { return }
        let wasMissing = isReferenceMissing
        if reference.contains(where: { $0 != 0 }) {
            silentReference = 0
            isReferenceMissing = false
            hasHeardMac = true
        } else if isOwnVoiceAudible, situation?.playsOnSpeakers == true {
            silentReference += Int(Double(reference.count) / piece.sampleRate * Double(HearingRules.sampleRate))
            if silentReference >= rules.referenceIsMissingAfter {
                isReferenceMissing = true
                hasHeardMac = false
            }
        }
        if wasMissing != isReferenceMissing { publish() }
    }
}
