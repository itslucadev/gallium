import Core
import Session
import SwiftUI

/// The first window: the orb on the left stays the whole way, the steps change beside it.
struct OnboardingView: View {
    static let size = CGSize(width: 820, height: 580)

    let model: OnboardingModel
    let talkKeys: String
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            side
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(resource: model.step.title)
                            .font(.system(size: model.step == .welcome ? 44 : 28, weight: .semibold))
                            .tracking(-0.4)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityFocused($isTitleFocused)
                        Text(resource: model.step.text)
                            .font(.system(size: 14))
                            .lineSpacing(3)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Space.small)
                            .padding(.bottom, 20)
                        OnboardingContent(model: model, talkKeys: talkKeys)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 36)
                    .padding(.top, model.step == .welcome ? 132 : 44)
                    .padding(.bottom, Space.large)
                    .id(model.step)
                    .transition(reducesMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
                }
                .scrollBounceBehavior(.basedOnSize)
                bar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: model.step)
        .onChange(of: model.step) { isTitleFocused = true }
    }

    private var side: some View {
        VStack(spacing: 0) {
            Spacer()
            OrbView(state: orbState, level: model.session.level, size: 148)
            Spacer()
            VStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(1...OnboardingStep.allCases.count, id: \.self) { index in
                        Capsule()
                            .fill(index <= model.number ? Color.amber : .primary.opacity(0.14))
                            .frame(width: index == model.number ? 18 : 6, height: 6)
                    }
                }
                Text(ui: "onboarding.progress \(model.number) \(OnboardingStep.allCases.count)")
                    .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 26)
        }
        .frame(width: 260)
        .frame(maxHeight: .infinity)
        .background(Color.amber.opacity(0.08))
        .overlay(alignment: .trailing) { Rectangle().fill(.primary.opacity(0.07)).frame(width: 1) }
    }

    /// In the last step it is the real one.
    private var orbState: AppState {
        model.step == .firstRequest ? model.session.snapshot.state : model.step.orb
    }

    private var bar: some View {
        HStack(spacing: Space.small) {
            if !model.isFirst {
                Button(action: model.goBack) { Text(ui: "onboarding.back") }
                    .buttonStyle(.quiet)
                    .keyboardShortcut("[", modifiers: .command)
                    .accessibilityIdentifier("onboarding.back")
            }
            Spacer()
            if model.isDone {
                Button(action: model.goOn) { Text(ui: nextLabel) }
                    .buttonStyle(.primary)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("onboarding.next")
            } else if model.canSkip {
                Button(action: model.goOn) {
                    Text(ui: model.step == .firstRequest ? "onboarding.later" : "onboarding.skip")
                }
                .buttonStyle(.secondary)
                .accessibilityIdentifier("onboarding.skip")
            } else {
                Text(ui: "onboarding.model.needed").font(.system(size: 12)).foregroundStyle(.secondary)
                Button(action: model.goOn) { Text(ui: "onboarding.next") }.buttonStyle(.primary).disabled(true)
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 64)
        .overlay(alignment: .top) { Rectangle().fill(.primary.opacity(0.07)).frame(height: 1) }
    }

    private var nextLabel: String.LocalizationValue {
        switch model.step {
        case .welcome: "onboarding.start"
        case .firstRequest: "onboarding.finish"
        default: "onboarding.next"
        }
    }
}

/// What there is to do in a step.
private struct OnboardingContent: View {
    let model: OnboardingModel
    let talkKeys: String

    var body: some View {
        switch model.step {
        case .welcome: WelcomePoints()
        case .dryRun: DryRunView()
        case .permissions: PermissionList(model: model.permissions)
        case .voice: EnrollmentView(model: model.enrollment)
        case .model: ModelPicker(model: model.setup)
        case .keys: OptionalKeys(model: model.setup)
        case .data: DataUse(model: model.setup)
        case .firstRequest: FirstRequest(model: model, talkKeys: talkKeys)
        }
    }
}

private struct WelcomePoints: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            point("eye", "onboarding.welcome.sees")
            point("cursorarrow.click.2", "onboarding.welcome.acts")
            point("hand.raised", "onboarding.welcome.asks")
        }
        .padding(.top, Space.hair)
    }

    private func point(_ symbol: String, _ text: String.LocalizationValue) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.amberInk)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(ui: text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Faster simple requests and a natural voice. Both work without, too.
private struct OptionalKeys: View {
    let model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: Space.small) {
                Text(ui: "keys.decision.title").font(.system(size: 13, weight: .semibold))
                Text(ui: "keys.decision.text")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                KeyField(model: model, name: .openRouter, prompt: .ui("key.prompt \("OpenRouter")"))
            }
            VStack(alignment: .leading, spacing: Space.small) {
                Text(ui: "keys.voice.title").font(.system(size: 13, weight: .semibold))
                Text(ui: "keys.voice.text")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                KeyField(model: model, name: .elevenLabs, prompt: .ui("key.prompt \("ElevenLabs")"))
                VoicePicker(model: model, height: 132).padding(.top, Space.hair)
            }
        }
    }
}

/// The first real request, with Gallium's answer.
private struct FirstRequest: View {
    let model: OnboardingModel
    let talkKeys: String
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var session = model.session
        let snapshot = session.snapshot
        VStack(alignment: .leading, spacing: Space.medium) {
            if !model.permissions.canAct {
                Label {
                    Text(ui: "first.noPermission").fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle.fill").foregroundStyle(Color.amberInk)
                }
                .font(.system(size: 12, weight: .medium))
            }
            HStack(spacing: Space.small) {
                TextField(text: $session.draft) { Text(ui: "first.prompt") }
                    .focused($isFocused)
                    .modifier(FieldFrame(isFocused: isFocused))
                    .onSubmit { session.submitDraft() }
                    .accessibilityIdentifier("onboarding.request")
                Button {
                    session.submitDraft()
                } label: {
                    Text(ui: "pill.send")
                }
                .buttonStyle(.secondary)
                .disabled(session.draft.isEmpty)
            }
            HStack(spacing: Space.small) {
                ForEach([LocalizedStringResource.ui("first.example.1"), .ui("first.example.2")], id: \.key) { example in
                    Button {
                        session.send(.submit(example.string))
                    } label: {
                        Text(resource: example)
                    }
                    .buttonStyle(.secondary)
                }
            }
            if model.permissions.statuses[.microphone] == .granted {
                Text(ui: "first.speak \(talkKeys)").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if !snapshot.entries.isEmpty || snapshot.state != .idle { answer(snapshot) }
        }
        .onAppear { isFocused = true }
    }

    private func answer(_ snapshot: SessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: Space.small) {
            let status = PillStatus(snapshot)
            if status.tone != .invitation {
                Text(verbatim: status.text).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.amberInk)
            }
            if snapshot.confirmation != nil {
                Text(ui: "first.confirm").font(.system(size: 13))
            } else if let problem = snapshot.problem {
                Text(resource: problem.message).font(.system(size: 13))
            } else if let answer = model.session.latestAnswer {
                MarkdownText(answer)
            }
        }
        .padding(Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
    }
}
