import Core
import Session
import SwiftUI

/// Everything that can hang below the pill. Never more than one thing to answer at a time.
struct CardStack: View {
    let model: SessionModel
    let permissions: PermissionModel?
    /// Nil while the shortcut for yes is off.
    let confirmationKeys: String?
    let talkKeys: String
    /// Gallium hears only while the talk key is held. Otherwise the key is active only while Gallium asks.
    let needsTalkKey: Bool
    let actions: InterfaceActions
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let snapshot = model.snapshot
        VStack(spacing: Space.small) {
            if let confirmation = snapshot.confirmation {
                ConfirmationCard(
                    confirmation: confirmation, shown: model.confirmationShown ?? Date(), answerBy: snapshot.answerBy,
                    wasYesIgnored: model.wasYesIgnored, voiceDoubt: model.yesDoubt, agreeFrom: model.agreeFrom,
                    agreeKeys: confirmationKeys, talkKeys: talkKeys,
                    sawTarget: { model.sawTarget(of: confirmation.id) },
                    agree: { model.agree(to: confirmation.id) },
                    decline: { model.send(.confirm(confirmation.id, false)) }
                )
                .id(confirmation.id)
                .transition(entrance)
            } else if let question = snapshot.question {
                QuestionCard(
                    question: question, wasAnswerIgnored: snapshot.wasAnswerIgnored, voiceDoubt: snapshot.voiceDoubt,
                    talkKeys: talkKeys, needsTalkKey: needsTalkKey
                )
                .transition(entrance)
            } else {
                // First, so that no other card that comes or goes moves its yes under the pointer.
                if let notice = snapshot.speechNotice {
                    SpeechNoticeCard(
                        notice: notice, claimFrom: model.claimFrom, claim: { model.claim(notice.id) },
                        close: { model.send(.closeSpeechNotice(notice.id)) }, openSettings: actions.openSettings
                    )
                    .id(notice.id)
                    .transition(entrance)
                }
                if snapshot.pauses.contains(.takeover) {
                    PausedCard(
                        talkKeys: needsTalkKey ? talkKeys : nil, stop: { model.send(.stop) },
                        goOn: { model.send(.resume) }
                    )
                    .transition(entrance)
                }
                if let revoked = permissions?.revoked.first {
                    RevokedCard(permission: revoked, actions: actions) { permissions?.forgetRevoked(revoked) }
                        .transition(entrance)
                }
                if let notice = snapshot.notice {
                    ProblemCard(problem: notice, isNotice: true, actions: actions, model: model)
                        .transition(entrance)
                }
                if snapshot.state == .error, let problem = snapshot.problem {
                    ProblemCard(problem: problem, isNotice: false, actions: actions, model: model)
                        .transition(entrance)
                }
                if let plan = model.plan {
                    PlanCard(plan: plan, isRunning: [.thinking, .working].contains(snapshot.state)) {
                        model.closePlan()
                    }
                    .onHover { model.isReading = $0 }
                    .transition(entrance)
                }
                if model.showsAnswer, let answer = model.latestAnswer {
                    AnswerCard(model: model, answer: answer).transition(entrance)
                }
            }
        }
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: snapshot.confirmation?.id)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: snapshot.question)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: snapshot.state)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: snapshot.pauses)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: snapshot.notice)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: snapshot.speechNotice)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: model.plan)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: model.showsAnswer)
    }

    /// Cards come out of the pill and go back into it.
    private var entrance: AnyTransition {
        reducesMotion ? .opacity : .scale(scale: 0.94, anchor: .top).combined(with: .opacity)
    }
}

/// The latest answer, to read, scroll and copy.
struct AnswerCard: View {
    @Bindable var model: SessionModel
    let answer: String
    @State private var wasCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(verbatim: model.latestRequest ?? "")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel(Text(ui: "answer.request"))
                    .accessibilityValue(Text(verbatim: model.latestRequest ?? ""))
                Spacer(minLength: Space.small)
                SymbolButton(symbol: wasCopied ? "checkmark" : "square.on.square", label: .ui("answer.copy"), size: 26)
                {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer, forType: .string)
                    wasCopied = true
                }
                .task(id: wasCopied) {
                    guard wasCopied, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
                    wasCopied = false
                }
                SymbolButton(symbol: "square.and.pencil", label: .ui("answer.startOver"), size: 26) {
                    model.send(.startOver)
                }
                SymbolButton(symbol: "xmark", label: .ui("card.close"), size: 26) { model.closeAnswer() }
                    .accessibilityIdentifier("answer.close")
            }
            .padding(.leading, Space.large)
            .padding(.trailing, 10)
            .padding(.top, 10)
            FittingScrollView(maxHeight: CardMetrics.maxTextHeight) {
                MarkdownText(answer)
                    .padding(.horizontal, Space.large)
                    .padding(.top, 6)
                    .padding(.bottom, outcomeNote == nil ? Space.large : Space.medium)
            }
            .accessibilityIdentifier("answer.text")
            if let outcomeNote {
                Label {
                    Text(resource: outcomeNote).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "eye").foregroundStyle(Color.amberInk)
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, Space.medium)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    .primary.opacity(0.06), in: .rect(cornerRadius: Radius.inCard, style: .continuous)
                )
                .padding([.horizontal, .bottom], Space.medium)
            }
        }
        .card()
        .onHover { model.isReading = $0 }
    }

    /// Said plainly when nobody can promise that it worked.
    private var outcomeNote: LocalizedStringResource? {
        switch model.snapshot.outcome {
        case .unconfirmed: .ui("outcome.unconfirmed")
        case .notDone: .ui("outcome.notDone")
        case .answered, .done, .stopped, nil: nil
        }
    }
}

/// Gallium needs one detail. The answer is spoken, or typed after a click on the orb.
struct QuestionCard: View {
    let question: String
    let wasAnswerIgnored: Bool
    let voiceDoubt: VoiceDoubt?
    let talkKeys: String
    let needsTalkKey: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MarkdownText(question)
            if wasAnswerIgnored {
                Text(resource: voiceDoubt.aboutAnswer(talkKeys: talkKeys))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.amberInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(resource: needsTalkKey ? .ui("question.hint.hold \(talkKeys)") : .ui("question.hint"))
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Space.large)
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// The user took the mouse. Says why nothing happens any more and how it goes on.
struct PausedCard: View {
    /// Nil while the key is not active.
    let talkKeys: String?
    let stop: () -> Void
    let goOn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            CardHeader(
                symbol: "pause.circle.fill", title: .ui("paused.title"),
                message: talkKeys.map { .ui("paused.message.talk \($0)") } ?? .ui("paused.message"))
            HStack(spacing: Space.small) {
                Spacer(minLength: 0)
                Button(action: stop) { Text(ui: "paused.stop") }.buttonStyle(.quiet)
                Button(action: goOn) { Text(ui: "pill.resume") }.buttonStyle(.primary)
                    .accessibilityIdentifier("paused.resume")
            }
        }
        .padding(Space.large)
        .card()
    }
}

struct ProblemCard: View {
    let problem: Problem
    /// The request goes on all the same.
    let isNotice: Bool
    let actions: InterfaceActions
    let model: SessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            CardHeader(
                symbol: isNotice ? "info.circle.fill" : "exclamationmark.triangle.fill", title: problem.title,
                message: problem.message)
            HStack(spacing: Space.small) {
                Spacer(minLength: 0)
                Button {
                    model.send(.dismiss)
                } label: {
                    Text(ui: "card.close")
                }.buttonStyle(.quiet)
                if let label = problem.nextStep.label, !(isNotice && isRetry) {
                    Button(action: follow) { Text(resource: label) }.buttonStyle(.primary)
                }
            }
        }
        .padding(Space.large)
        .card()
    }

    private var isRetry: Bool { problem.nextStep == .retry || problem.nextStep == .checkNetwork }

    private func follow() {
        switch problem.nextStep {
        case .enterKey(let service): actions.openSettings(.holding(service))
        case .signIn, .changeProvider: actions.openSettings(.model)
        case .checkNetwork, .retry: model.send(.retry)
        case .grant(let permission): actions.grant(permission)
        case .help: break
        }
    }
}

struct RevokedCard: View {
    let permission: Permission
    let actions: InterfaceActions
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            CardHeader(
                symbol: "lock.fill", title: .ui("revoked.title \(permission.title.string)"),
                message: .ui("revoked.message"))
            HStack(spacing: Space.small) {
                Spacer(minLength: 0)
                Button(action: close) { Text(ui: "card.later") }.buttonStyle(.quiet)
                Button {
                    actions.grant(permission)
                } label: {
                    Text(ui: "next.grant")
                }.buttonStyle(.primary)
            }
        }
        .padding(Space.large)
        .card()
    }
}

/// Ways from a card to a window.
@MainActor
struct InterfaceActions {
    var openSettings: (SettingsSection) -> Void = { _ in }
    var grant: (Permission) -> Void = { _ in }
}
