import Core
import Foundation
import Observation
import Session

enum OnboardingStep: String, CaseIterable, Sendable {
    case welcome, dryRun, permissions, model, keys, voice, data, firstRequest

    var title: LocalizedStringResource {
        switch self {
        case .welcome: .ui("onboarding.welcome.title")
        case .dryRun: .ui("onboarding.dryRun.title")
        case .permissions: .ui("onboarding.permissions.title")
        case .voice: .ui("onboarding.voice.title")
        case .model: .ui("onboarding.model.title")
        case .keys: .ui("onboarding.keys.title")
        case .data: .ui("onboarding.data.title")
        case .firstRequest: .ui("onboarding.firstRequest.title")
        }
    }

    var text: LocalizedStringResource {
        switch self {
        case .welcome: .ui("onboarding.welcome.text")
        case .dryRun: .ui("onboarding.dryRun.text")
        case .permissions: .ui("onboarding.permissions.text")
        case .voice: .ui("onboarding.voice.text")
        case .model: .ui("onboarding.model.text")
        case .keys: .ui("onboarding.keys.text")
        case .data: .ui("onboarding.data.text")
        case .firstRequest: .ui("onboarding.firstRequest.text")
        }
    }

    /// The orb takes part in what is being set up.
    var orb: AppState {
        switch self {
        case .welcome, .data, .firstRequest: .idle
        case .dryRun: .working
        case .permissions, .model: .thinking
        case .voice: .idle
        case .keys: .speaking
        }
    }
}

/// The way from the first launch to the first request. Saved after every step, because macOS may ask for a restart.
@MainActor
@Observable
final class OnboardingModel {
    private(set) var step: OnboardingStep
    /// The answers of the session before the first request do not count.
    @ObservationIgnored private var entriesBefore = 0

    let setup: SetupModel
    let permissions: PermissionModel
    let enrollment: EnrollmentModel
    let session: SessionModel
    @ObservationIgnored private let close: () -> Void

    init(
        setup: SetupModel, permissions: PermissionModel, enrollment: EnrollmentModel, session: SessionModel,
        step: OnboardingStep? = nil, close: @escaping () -> Void = {}
    ) {
        self.setup = setup
        self.permissions = permissions
        self.enrollment = enrollment
        self.session = session
        self.close = close
        self.step = step ?? setup.choices.onboardingStep.flatMap(OnboardingStep.init) ?? .welcome
        entriesBefore = session.snapshot.entries.count
    }

    var number: Int { (OnboardingStep.allCases.firstIndex(of: step) ?? 0) + 1 }
    var isFirst: Bool { step == OnboardingStep.allCases.first }

    /// Whether the step has reached what it is for. Only the main model has to be ready; the rest can wait.
    var isDone: Bool {
        switch step {
        case .welcome, .dryRun, .data: true
        case .permissions: permissions.next == nil
        case .model: setup.modelCheck.isReady
        case .keys: setup.savedKeys.contains(.openRouter) && setup.savedKeys.contains(.elevenLabs)
        case .voice: !enrollment.microphones.isEmpty
        case .firstRequest: hasAnswer
        }
    }

    /// A step that is not done can be skipped, except the main model: without one no request can succeed.
    var canSkip: Bool { step != .model }

    /// Whether a real request has come to an end.
    var hasAnswer: Bool {
        let snapshot = session.snapshot
        guard snapshot.entries.count > entriesBefore else { return false }
        // What was simply done, such as opening an app, stays without a word.
        if snapshot.outcome == .done || snapshot.state == .done { return true }
        return snapshot.outcome == .answered && session.latestAnswer != nil
    }

    func goOn() {
        guard isDone || canSkip else { return }
        let all = OnboardingStep.allCases
        guard number < all.count else { return finish() }
        go(to: all[number])
    }

    func goBack() {
        guard !isFirst else { return }
        go(to: OnboardingStep.allCases[number - 2])
    }

    private func go(to step: OnboardingStep) {
        permissions.stopHelping()
        setup.stopPreview()
        if step == .firstRequest { entriesBefore = session.snapshot.entries.count }
        self.step = step
        setup.change { $0.onboardingStep = step.rawValue }
    }

    private func finish() {
        setup.change {
            $0.isOnboardingFinished = true
            $0.onboardingStep = nil
        }
        close()
    }
}
