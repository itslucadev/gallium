import AppKit
import Core
import Foundation
import Session
import SwiftUI
import Testing

@testable import UI

struct ReadingProgressTests {
    @Test func aShortTextIsSeenAtOnce() {
        var progress = ReadingProgress()
        let isSeen = progress.see(from: 0, to: 40, of: 40)
        #expect(isSeen)
    }

    @Test func aLongTextIsSeenOnlyAfterAllOfIt() {
        var progress = ReadingProgress()
        let results = [0, 80, 160, 200].map { progress.see(from: $0, to: $0 + 100, of: 300) }
        #expect(results == [false, false, false, true])
    }

    @Test func aJumpToTheEndDoesNotCount() {
        var progress = ReadingProgress()
        let results = [0, 200].map { progress.see(from: $0, to: $0 + 100, of: 300) }
        #expect(results == [false, false])
    }

    @Test func nothingLaidOutIsNothingSeen() {
        var progress = ReadingProgress()
        let results = [0, 100].map { progress.see(from: 0, to: $0, of: 0) }
        #expect(results == [false, false])
    }
}

@MainActor
struct AgreeingTests {
    private let confirmation = Core.Confirmation(kind: .send, target: "Send")

    private func asking() async -> (FakeSessionController, SessionModel) {
        await session(showing: SessionSnapshot(state: .working, confirmation: confirmation))
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(650)) }

    @Test func yesNeedsTheWholeTargetAndAMoment() async throws {
        let (controller, model) = await asking()
        try await settle()
        model.agree(to: confirmation.id)  // nothing seen
        model.sawTarget(of: confirmation.id)
        model.agree(to: confirmation.id)  // too early
        try await settle()
        #expect(controller.commands.isEmpty)
        model.agree(to: confirmation.id)
        model.agree(to: confirmation.id)  // a second press
        #expect(await eventually { !controller.commands.isEmpty })
        #expect(await eventually { controller.commands == [.confirm(confirmation.id, true)] })
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands == [.confirm(confirmation.id, true)])
    }

    @Test func aPressMeantForTheCardBeforeDoesNotReachTheNext() async throws {
        let (controller, model) = await asking()
        model.sawTarget(of: confirmation.id)
        try await settle()
        let next = Core.Confirmation(kind: .delete, target: "Delete")
        controller.show(SessionSnapshot(state: .working, confirmation: next))
        #expect(await eventually { model.snapshot.confirmation == next })
        model.sawTarget(of: confirmation.id)
        #expect(model.agreeFrom == nil)
        model.agree(to: confirmation.id)
        model.sawTarget(of: next.id)
        model.agree(to: next.id)
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
    }

    @Test func otherContentUnderTheSameNumberStartsAnew() async {
        let (controller, model) = await asking()
        model.sawTarget(of: confirmation.id)
        let changed = Core.Confirmation(id: confirmation.id, kind: .send, target: "Send to all")
        controller.show(SessionSnapshot(state: .working, confirmation: changed))
        #expect(await eventually { model.snapshot.confirmation == changed })
        #expect(model.agreeFrom == nil)
    }

    @Test func noOtherPartOfTheInterfaceCanSendAYes() async throws {
        let (controller, model) = await asking()
        model.sawTarget(of: confirmation.id)
        try await settle()
        model.send(.confirm(confirmation.id, true))
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        model.send(.confirm(confirmation.id, false))
        #expect(await eventually { controller.commands == [.confirm(confirmation.id, false)] })
    }

    @Test(arguments: ["yes", " Yes! ", "JA", "ja, bitte", "Ja, löschen.", "ja schließen", "ok", "Send it"])
    func aTypedYesNeverCounts(_ text: String) async throws {
        let (controller, model) = await asking()
        model.sawTarget(of: confirmation.id)
        model.draft = text
        #expect(!model.submitDraft())
        #expect(model.draft.isEmpty)
        #expect(model.wasYesIgnored)
        // The way of the examples in onboarding.
        model.send(.submit(text))
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        #expect(model.snapshot.confirmation == confirmation)
    }

    @Test func aTypedNoStopAndCorrectionWork() async {
        let no = SessionCommand.confirm(confirmation.id, false)
        for (text, commands) in [
            ("nein", [no]), ("Don't!", [no]), ("Stopp", [.stop]), ("Stopp bitte!", [.stop]), ("cancel", [.stop]),
            ("send it to Tom instead", [no, .submit("send it to Tom instead")]),
            // A yes in words nobody thought of is a no first.
            ("yes absolutely", [no, .submit("yes absolutely")]),
        ] {
            let (controller, model) = await asking()
            model.draft = text
            #expect(model.submitDraft())
            #expect(await eventually { controller.commands == commands }, "\(text)")
        }
    }

    @Test func aYesStillAnswersAQuestion() async {
        let (controller, model) = await session(showing: SessionSnapshot(state: .working, question: "Both?"))
        model.draft = "yes"
        #expect(model.submitDraft())
        #expect(await eventually { controller.commands == [.submit("yes")] })
    }
}

/// The real card in a window that is never on a screen.
@MainActor
@Suite(.serialized)
struct ConfirmationCardTests {
    private func show(_ target: String) async -> (SessionModel, NSWindow, UUID) {
        let confirmation = Core.Confirmation(kind: .send, target: target)
        let (_, model) = await session(showing: SessionSnapshot(state: .working, confirmation: confirmation))
        let stack = CardStack(
            model: model, permissions: nil, confirmationKeys: nil, talkKeys: "", needsTalkKey: false,
            actions: InterfaceActions())
        let window = NSWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 420, height: 420), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: stack)
        window.orderBack(nil)
        return (model, window, confirmation.id)
    }

    private func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let found = view as? NSScrollView { return found }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func scroll(_ view: NSScrollView, to y: CGFloat) async {
        view.contentView.scroll(to: CGPoint(x: 0, y: y))
        view.reflectScrolledClipView(view.contentView)
        try? await Task.sleep(for: .milliseconds(80))
    }

    @Test func aShortTargetIsSeenByItself() async {
        let (model, window, _) = await show("Send message")
        defer { window.close() }
        #expect(await eventually { model.agreeFrom != nil })
    }

    @Test func aLongTargetHasToBeScrolledThrough() async throws {
        let (model, window, _) = await show(String(repeating: "Harmless words. ", count: 60) + "Delete everything")
        defer { window.close() }
        #expect(await eventually { (scrollView(in: window.contentView)?.documentView?.frame.height ?? 0) > 200 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.agreeFrom == nil)
        let view = try #require(scrollView(in: window.contentView))
        let end = try #require(view.documentView).frame.height - view.contentView.bounds.height
        await scroll(view, to: end)
        #expect(model.agreeFrom == nil, "a jump over the middle")
        await scroll(view, to: 0)
        for y in stride(from: 0, to: end, by: 60) { await scroll(view, to: y) }
        await scroll(view, to: end)
        #expect(await eventually { model.agreeFrom != nil })
    }
}
