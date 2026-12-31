import AppKit
import Core
import Foundation
import Session
import SwiftUI
import Testing

@testable import UI

@MainActor
struct ClaimingTests {
    private let card = SpeechNotice(.wasGalliumMeant)

    private let clock = TestClock()

    @Test func yesNeedsAMomentAndCountsOnce() async throws {
        let (controller, model) = await session(showing: SessionSnapshot(speechNotice: card), clock: clock)
        model.claim(card.id)  // meant for what was there before
        model.claim(UUID())
        clock.pass(SessionModel.settlingTime - 0.01)
        model.claim(card.id)
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        clock.pass(0.02)
        model.claim(UUID())
        model.claim(card.id)
        model.claim(card.id)
        #expect(await eventually { !controller.commands.isEmpty })
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands == [.claimSpeech(card.id)])
    }

    @Test func aCardThatComesBackStartsAnew() async throws {
        let (controller, model) = await session(showing: SessionSnapshot(speechNotice: card), clock: clock)
        clock.settle()
        controller.show(SessionSnapshot())
        #expect(await eventually { model.snapshot.speechNotice == nil })
        #expect(model.claimFrom == nil)
        let next = SpeechNotice(.wasGalliumMeant)
        controller.show(SessionSnapshot(speechNotice: next))
        #expect(await eventually { model.snapshot.speechNotice == next })
        model.claim(card.id)
        model.claim(next.id)
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
    }

    @Test func noOtherPartOfTheInterfaceCanClaim() async throws {
        let (controller, model) = await session(showing: SessionSnapshot(speechNotice: card), clock: clock)
        clock.settle()
        model.send(.claimSpeech(card.id))
        model.send(.closeSpeechNotice(card.id))
        #expect(await eventually { controller.commands == [.closeSpeechNotice(card.id)] })
    }

    /// The reason belongs to the last yes.
    @Test func aTypedYesHasNoVoiceToDoubt() async {
        let confirmation = Core.Confirmation(kind: .send, target: "Send")
        func asking(_ doubt: VoiceDoubt?) -> SessionSnapshot {
            SessionSnapshot(
                state: .working, confirmation: confirmation, wasYesIgnored: doubt != nil, voiceDoubt: doubt)
        }
        let (controller, model) = await session(showing: asking(nil))
        controller.show(asking(.tooShort))
        #expect(await eventually { model.yesDoubt == .tooShort })
        model.draft = "yes"
        model.submitDraft()
        #expect(model.wasYesIgnored && model.yesDoubt == nil)
        controller.show(asking(.unknown))
        #expect(await eventually { model.yesDoubt == .unknown })
    }
}

/// The real card in a window that is never on a screen.
@MainActor
@Suite(.serialized)
struct SpeechNoticeCardTests {
    private func deviceButtons(in view: NSView?) -> [DeviceButtonView] {
        guard let view else { return [] }
        return (view as? DeviceButtonView).map { [$0] } ?? view.subviews.flatMap { deviceButtons(in: $0) }
    }

    private func show(_ snapshot: SessionSnapshot) async -> (FakeSessionController, SessionModel, NSWindow) {
        let (controller, model) = await session(showing: snapshot)
        let window = NSWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 420, height: 420), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: CardStack(
                model: model, permissions: nil, confirmationKeys: nil, talkKeys: "", needsTalkKey: false,
                actions: InterfaceActions()))
        window.orderBack(nil)
        return (controller, model, window)
    }

    /// No program can press it, and nobody presses it by accident in the first moment.
    @Test func onlyTheClaimIsAButtonForTheHand() async throws {
        for kind in SpeechNotice.Kind.allCases {
            let card = SpeechNotice(kind)
            let start = Date()
            let (controller, model, window) = await show(SessionSnapshot(speechNotice: card))
            defer { window.close() }
            guard kind == .wasGalliumMeant else {
                try await Task.sleep(for: .milliseconds(100))
                #expect(deviceButtons(in: window.contentView).isEmpty, "\(kind)")
                continue
            }
            #expect(await eventually { !deviceButtons(in: window.contentView).isEmpty })
            let button = try #require(deviceButtons(in: window.contentView).first)
            #expect(button.armed == model.claimFrom && button.armed >= start + SessionModel.settlingTime)
            #expect(!button.accessibilityPerformPress())
            try await Task.sleep(for: .milliseconds(650))
            button.action()
            #expect(await eventually { controller.commands == [.claimSpeech(card.id)] })
        }
    }

    @Test func neverBesideAConfirmationOrQuestion() async throws {
        let confirmation = Core.Confirmation(kind: .send, target: "Send")
        for snapshot in [
            SessionSnapshot(state: .working, confirmation: confirmation, speechNotice: SpeechNotice(.wasGalliumMeant)),
            SessionSnapshot(state: .working, question: "Both?", speechNotice: SpeechNotice(.wasGalliumMeant)),
        ] {
            let (_, _, window) = await show(snapshot)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(100))
            let labels = deviceButtons(in: window.contentView).map { $0.accessibilityIdentifier() }
            #expect(!labels.contains("speech.claim"))
        }
    }

    @Test func everyTextExistsInBothLanguages() {
        for language in ["en", "de"] {
            func text(_ resource: LocalizedStringResource) -> String {
                var copy = resource
                copy.locale = Locale(identifier: language)
                return String(localized: copy)
            }
            let kinds = SpeechNotice.Kind.allCases.flatMap { [text($0.title), text($0.message)] }
            let doubts = (VoiceDoubt.allCases.map(Optional.some) + [nil]).flatMap {
                [text($0.aboutYes(talkKeys: "F5")), text($0.aboutAnswer(talkKeys: "F5"))]
            }
            #expect(!(kinds + doubts).contains { $0.contains("speech.") || $0.contains("gnored") })
            #expect(Set(kinds).count == kinds.count)
            #expect(doubts.allSatisfy { $0.contains("F5") })
        }
    }
}
