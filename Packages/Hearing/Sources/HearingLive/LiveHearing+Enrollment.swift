import Core
import Foundation
import Hearing

extension LiveHearing {
    public nonisolated func enroll(
        in language: Locale.Language
    ) -> AsyncThrowingStream<EnrollmentEvent, any Error> {
        let (stream, events) = AsyncThrowingStream<EnrollmentEvent, any Error>.makeStream()
        let task = Task {
            do {
                try await enroll(EnrollmentPlan(first: language), events)
                events.finish()
            } catch {
                events.finish(throwing: error is Problem ? error : Problem.unexpected(detail: "enrollment"))
            }
        }
        events.onTermination = { _ in task.cancel() }
        return stream
    }

    public func skipSentences(in language: Locale.Language) {
        if isEnrolling { languageToSkip = language }
    }

    public func enrolledMicrophones() throws -> [Microphone] { try voiceprints.load().map(\.microphone) }

    public func outdatedMicrophones() throws -> [Microphone] {
        try voiceprints.load().filter { $0.sentences < EnrollmentSentences.version }.map(\.microphone)
    }

    public func forgetVoice(for microphone: Microphone?) throws {
        let kept = try microphone.map { prints(try voiceprints.load(), without: $0) } ?? []
        try voiceprints.save(kept)
        voiceprintsChanged(to: kept)
    }

    private func prints(_ all: [Voiceprint], without microphone: Microphone) -> [Voiceprint] {
        all.filter { $0.microphone.id != microphone.id }
    }

    private func voiceprintsChanged(to new: [Voiceprint]) {
        prints = new
        // The model for voice ID may not be loaded yet.
        if run != nil, mode == .always, !new.isEmpty, toolkit?.embedder == nil { prepare() }
        publish()
    }

    private func enroll(
        _ plan: EnrollmentPlan, _ events: AsyncThrowingStream<EnrollmentEvent, any Error>.Continuation
    ) async throws {
        guard !isEnrolling else { throw Problem.unexpected(detail: "enrollment is already running") }
        isEnrolling = true
        languageToSkip = nil
        updateMicrophone()
        defer {
            enrollment?.close()
            enrollment = nil
            isEnrolling = false
            updateMicrophone()
        }
        guard await audio.mayUseMicrophone() else { throw Problem.permissionMissing(.microphone) }
        let toolkit = try await models.load([.detector, .embedder]) { events.yield(.preparing(progress: $0)) }
        guard let embedder = toolkit.embedder else { throw Problem.unavailable(service: ModelStore.service) }
        guard let microphone = await currentMicrophone() else { throw Problem.unavailable(service: "microphone") }
        try Task.checkCancellation()

        let capture = try audio.open(withReference: false)
        enrollment = capture
        publish()
        let embeddings = try await withTaskCancellationHandler {
            try await read(plan, from: capture, toolkit, embedder, events)
        } onCancel: {
            capture.close()
        }
        // Closed before the end, by the user, by `stop` or because the device is gone.
        guard let embeddings, !Task.isCancelled else { return }
        guard let print = Voiceprint(microphone: microphone, embeddings: embeddings) else { return }
        let all = prints(try voiceprints.load(), without: microphone) + [print]
        try voiceprints.save(all)
        voiceprintsChanged(to: all)
        events.yield(.finished(microphone))
    }

    private func currentMicrophone() async -> Microphone? {
        if let situation { return situation.microphone }
        for await situation in audio.situations() { return situation.microphone }
        return nil
    }

    /// Nil if the microphone was closed before the end.
    private func read(
        _ plan: EnrollmentPlan, from capture: any AudioCapture, _ toolkit: HearingToolkit,
        _ embedder: any VoiceEmbedder, _ events: AsyncThrowingStream<EnrollmentEvent, any Error>.Continuation
    ) async throws -> [[Float]]? {
        let chain = ListeningChain(rules: rules, toolkit: toolkit) { [level] in level.send($0) }
        defer { level.send(0) }
        var plan = plan
        var language: Locale.Language?
        var embeddings: [[Float]] = []
        var strangers = 0
        var check = SentenceCheck(rules: rules)
        var follower: SentenceFollower?
        defer { follower?.stop() }
        func ask() {
            check = SentenceCheck(rules: rules)
            follower?.stop()
            let sentence = plan.sentences[embeddings.count]
            follower = SentenceFollower(sentence.text, recognizer: toolkit.recognizer, rules: rules, events)
            if language != sentence.language {
                language = sentence.language
                events.yield(.language(sentence.language, canSkip: plan.canSkip))
            }
            events.yield(.read(sentence: sentence.text, number: embeddings.count + 1, of: plan.sentences.count))
        }
        ask()
        for await piece in capture.audio {
            if let unspoken = languageToSkip {
                languageToSkip = nil
                if plan.skip(unspoken, read: embeddings.count) {
                    if embeddings.count == plan.sentences.count { return embeddings }
                    strangers = 0
                    ask()
                }
            }
            for block in try await chain.take(piece) {
                await follower?.add(block)
                guard let outcome = check.add(block) else { continue }
                switch outcome {
                case .failed(let hint): events.yield(.tryAgain(hint))
                case .spoken(let speech):
                    let embedding = try await embedder.embedding(of: Array(speech.suffix(rules.mostForVoice)))
                    if let voice = Voiceprint.mean(embeddings),
                        Voiceprint.similarity(voice, embedding) < rules.voiceThreshold
                    {
                        events.yield(.tryAgain(.anotherVoice))
                        strangers += 1
                        // Then rather the sentences before were the wrong ones.
                        if strangers == 2 { (embeddings, strangers) = ([], 0) }
                    } else {
                        embeddings.append(embedding)
                        strangers = 0
                        if embeddings.count == plan.sentences.count { return embeddings }
                    }
                }
                ask()
            }
        }
        return nil
    }
}
