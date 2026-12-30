import Core
import Foundation
import Session

/// A confirmation or question of the pilot. The first one in the list is on the screen.
struct Inquiry {
    enum Subject {
        case confirmation(Confirmation)
        case question(String)
    }

    enum Reply {
        case yes, no
        case text(String, Trust)
        case none
    }

    let id: UUID
    let subject: Subject
    let answer: CheckedContinuation<Reply, Never>
    /// Nil until it is on the screen.
    var shownAt: ContinuousClock.Instant?
    var answerBy: Date?
    var wasYesIgnored = false
    var wasAnswerIgnored = false
    /// Why, if it was the voice.
    var voiceDoubt: VoiceDoubt?
    var timer: Task<Void, Never>?

    var confirmation: Confirmation? { if case .confirmation(let it) = subject { it } else { nil } }
    var question: String? { if case .question(let it) = subject { it } else { nil } }
}

extension LiveSession {
    // MARK: From the pilot

    func confirm(_ confirmation: Confirmation) async -> Bool {
        guard let asking = askingRun else { return false }
        guard case .yes = await put(.confirmation(confirmation)) else { return false }
        // The user may have stopped everything between the yes and this moment.
        return run?.id == asking && !Task.isCancelled
    }

    func ask(_ question: String) async -> UserAnswer? {
        guard let asking = askingRun, !question.isBlank else { return nil }
        guard case .text(let answer, let trust) = await put(.question(question)), run?.id == asking, !Task.isCancelled
        else { return nil }
        run?.exchange.steps.append("the user answered \(answer.quoted(rules.maxTypedLength))")
        return UserAnswer(answer, trust: trust)
    }

    /// Nil if the question does not come from the running request.
    private var askingRun: UUID? {
        guard let run, !Task.isCancelled, RunScope.run == nil || RunScope.run == run.id else { return nil }
        return run.id
    }

    private func put(_ subject: Inquiry.Subject) async -> Inquiry.Reply {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                inquiries.append(Inquiry(id: id, subject: subject, answer: continuation))
                showNextInquiry()
                publish()
            }
        } onCancel: {
            Task { await self.answer(id, .none) }
        }
    }

    // MARK: On the screen

    private func showNextInquiry() {
        guard let inquiry = inquiries.first, inquiry.shownAt == nil, let run else { return }
        let limit: Duration
        // The pilot may end a question earlier, so there is no deadline to show for it.
        var answerBy: Date?
        output.isMuted = false
        // Whatever is being said ends first; the question is a piece of its own.
        flushVoice()
        switch inquiry.subject {
        case .confirmation(let confirmation):
            limit = rules.confirmationWaits
            answerBy = clock.date().addingTimeInterval(limit / .seconds(1))
            speak(phrases.question(for: confirmation, in: run.request.language), for: run.id, in: run.request.language)
        case .question(let question):
            limit = rules.questionWaits
            show(question, from: .assistant)
            // The answer goes on below the question.
            self.run?.entry = nil
            self.run?.exchange.steps.append("asked \(question.untrusted(rules.maxTypedLength))")
            speak(question, for: run.id, in: run.request.language)
        }
        flushVoice()
        inquiries[0].shownAt = clock.now()
        inquiries[0].answerBy = answerBy
        inquiries[0].timer = Task { [clock, weak self] in
            guard (try? await clock.sleep(limit)) != nil else { return }
            await self?.answer(inquiry.id, .none)
        }
    }

    /// Whether the user had the chance to see this before they began to answer.
    func isAnswerable(_ inquiry: Inquiry, at moment: ContinuousClock.Instant? = nil) -> Bool {
        inquiry.shownAt.map { (moment ?? clock.now()) - $0 >= rules.reactionTime } ?? false
    }

    func answer(_ id: UUID, _ reply: Inquiry.Reply) {
        guard let index = inquiries.firstIndex(where: { $0.id == id }) else { return }
        let inquiry = inquiries.remove(at: index)
        inquiry.timer?.cancel()
        if index == 0 {
            silence()
            if case .text(let text, _) = reply { show(text, from: .user) }
        }
        // The task goes on with these words, so it is only as trusted as they are.
        if case .text(_, let trust) = reply, let run { self.run?.exchange.trust = run.trust.and(trust) }
        inquiry.answer.resume(returning: reply)
        showNextInquiry()
        publish()
    }

    func dropInquiries() {
        let dropped = inquiries
        inquiries = []
        for inquiry in dropped {
            inquiry.timer?.cancel()
            inquiry.answer.resume(returning: .none)
        }
    }

    // MARK: From the user

    /// A click or key; it names the confirmation, so it can never hit another one.
    func confirm(_ id: UUID, _ isYes: Bool) {
        guard let inquiry = inquiries.first, inquiry.confirmation?.id == id else { return }
        answer(inquiry.id, isYes ? .yes : .no)
    }

    /// Whether the typed text was used up as an answer.
    func answerInquiry(typed text: String) -> Bool {
        guard let inquiry = inquiries.first else { return false }
        guard let confirmation = inquiry.confirmation else {
            answer(inquiry.id, .text(text, .trusted))
            return true
        }
        switch SpokenWords.consent(text, to: confirmation.kind) {
        case .yes:
            // Any program can fill in a text field. A yes comes from the button, or from a voice.
            inquiries[0].wasYesIgnored = true
            inquiries[0].voiceDoubt = nil
            publish()
            return true
        case .no:
            answer(inquiry.id, .no)
            return true
        case .unclear:
            // Counts as no, and is a correction of the task.
            answer(inquiry.id, .no)
            return false
        }
    }
}
