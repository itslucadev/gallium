import AppKit
import Core
import Foundation
import Hearing
import Session
import Testing

@testable import UI

@MainActor
struct PillTests {
    @Test func everyStateHasALineOfItsOwn() {
        let lines = AppState.allCases.map { state in
            PillStatus(
                SessionSnapshot(
                    state: state, problem: state == .error ? .offline : nil,
                    pauses: state == .paused ? [.takeover] : [])
            ).text
        }
        #expect(Set(lines).count == AppState.allCases.count)
        #expect(!lines.contains { $0.isEmpty || $0.hasPrefix("status.") })
    }

    @Test func aRequestWithoutProofIsNeverCalledDone() {
        let done = PillStatus(SessionSnapshot(state: .done)).text
        for outcome in [RequestOutcome.unconfirmed, .notDone] {
            let status = PillStatus(SessionSnapshot(outcome: outcome))
            #expect(status.text != done)
            #expect(status.tone == .attention)
        }
    }

    @Test func whatIsHeardComesFirst() {
        let status = PillStatus(SessionSnapshot(state: .listening, heard: "open Safari"))
        #expect(status.text == "open Safari")
        #expect(status.tone == .transcript)
    }

    private func isShown(_ snapshot: SessionSnapshot, isOpen: Bool = false, wasRead: Bool = false) -> Bool {
        PillStatus.isShown(for: snapshot, isOpen: isOpen, wasRead: wasRead)
    }

    @Test func atRestTheOrbStandsAlone() {
        for snapshot in [
            SessionSnapshot(hearing: .ready), SessionSnapshot(switches: Switches(micOff: true, voiceOff: true)),
            SessionSnapshot(state: .listening, hearing: .ready), SessionSnapshot(state: .done),
            SessionSnapshot(hearing: .ready, outcome: .stopped), SessionSnapshot(hearing: .ready, outcome: .done),
        ] {
            #expect(!isShown(snapshot))
            #expect(!isShown(snapshot, isOpen: true))
        }
    }

    @Test func whatTheUserHasToKnowIsShownWithoutThePointer() {
        for state in [AppState.thinking, .working, .speaking, .error] {
            #expect(isShown(SessionSnapshot(state: state)))
        }
        #expect(isShown(SessionSnapshot(state: .paused, pauses: [.takeover])))
        #expect(isShown(SessionSnapshot(state: .listening, heard: "open Safari")))
        #expect(isShown(SessionSnapshot(hearing: .preparing(progress: 0.4))))
        #expect(isShown(SessionSnapshot(hearing: .noMicrophone)))
        #expect(isShown(SessionSnapshot(state: .listening, question: "Which one?")))
    }

    @Test func theButtonSendsAsSoonAsThereIsText() {
        let working = SessionSnapshot(state: .working)
        #expect(PillAction(working, hasDraft: false) == .stop)
        #expect(PillAction(working, hasDraft: true) == .send)
        #expect(PillAction(SessionSnapshot(hearing: .ready), hasDraft: false) == nil)
    }

    @Test func aCallIsNamedOnlyUnderThePointer() {
        let call = SessionSnapshot(state: .paused, hearing: .ready, pauses: [.call])
        #expect(!isShown(call))
        #expect(isShown(call, isOpen: true))
    }

    @Test func aDictationOnlyTurnsTheOrbGray() {
        let dictation = SessionSnapshot(state: .paused, hearing: .ready, isMicrophoneOpen: true, pauses: [.dictation])
        #expect(!isShown(dictation))
        #expect(!isShown(dictation, isOpen: true))
        #expect(!isShown(SessionSnapshot(hearing: .ready, pauses: [.dictation]), isOpen: true))
        #expect(dictation.isUnable)
        #expect(PillAction(dictation, hasDraft: false) == nil)
        // A task that goes on can still be stopped with a click.
        #expect(PillAction(SessionSnapshot(state: .working, pauses: [.dictation]), hasDraft: false) == .stop)
    }

    @Test func anHonestEndingStaysUntilItWasRead() {
        for outcome in [RequestOutcome.unconfirmed, .notDone] {
            #expect(isShown(SessionSnapshot(hearing: .ready, outcome: outcome)))
            #expect(!isShown(SessionSnapshot(hearing: .ready, outcome: outcome), wasRead: true))
        }
    }

    @Test func typedTextIsNotRepeatedInTheStatus() {
        #expect(!ToolCall.type("my secret plan", into: nil).statusText.contains("secret"))
        #expect(ToolCall.openURL(URL(string: "https://example.com/a?token=1")!).statusText.contains("example.com"))
        #expect(!ToolCall.openURL(URL(string: "https://example.com/a?token=1")!).statusText.contains("token"))
        #expect(ToolCall.press("cmd+shift+n").statusText.contains("⌘⇧N"))
    }

    @Test func theLineGrowsWithItsTextUpToALimit() {
        let short = PillMetrics.lineWidth(for: "Ok")
        let long = PillMetrics.lineWidth(for: String(repeating: "long ", count: 40))
        #expect(short < long)
        #expect(long <= PillMetrics.lineWidths.upperBound)
    }

    @Test func thePanelNeverBecomesActiveAndIsOnEverySpace() {
        let panel = PillPanel()
        #expect(!panel.canBecomeMain)
        #expect(panel.becomesKeyOnlyIfNeeded)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(panel.sharingType != .none, "The user can take a picture of it")
    }

    @Test func switchesSendTheirCommands() async {
        let (controller, model) = await session(showing: SessionSnapshot(switches: Switches(micOff: true)))
        #expect(model.snapshot.switches.micOff)
        model.send(.micOff(false))
        #expect(await eventually { controller.commands == [.micOff(false)] })
        controller.show(SessionSnapshot())
        #expect(await eventually { !model.snapshot.switches.micOff })
    }
}

@MainActor
struct SessionModelTests {
    @Test func aFinishedPlanGoesByItselfAndAnOpenOneStays() async throws {
        let open = TaskPlan(steps: [PlanStep("Mail", isDone: true), PlanStep("Notes")])
        let (controller, model) = await session(showing: SessionSnapshot(plan: open), readingTime: .milliseconds(30))
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.plan == open)
        let done = TaskPlan(id: open.id, steps: open.steps.map { PlanStep($0.text, isDone: true) })
        controller.show(SessionSnapshot(state: .working, plan: done))
        #expect(await eventually { model.plan == done })
        controller.show(SessionSnapshot(plan: done))
        #expect(await eventually { model.plan == nil })
    }

    @Test func aClosedPlanStaysAwayUntilTheNextOne() async {
        let plan = TaskPlan(steps: [PlanStep("Mail"), PlanStep("Notes")])
        let (controller, model) = await session(showing: SessionSnapshot(state: .working, plan: plan))
        model.closePlan()
        controller.show(
            SessionSnapshot(
                state: .working,
                plan: TaskPlan(id: plan.id, steps: [PlanStep("Mail", isDone: true), PlanStep("Notes")])))
        #expect(await eventually { model.snapshot.plan?.steps.first?.isDone == true })
        #expect(model.plan == nil)
        let next = TaskPlan(steps: [PlanStep("Safari")])
        controller.show(SessionSnapshot(state: .working, plan: next))
        #expect(await eventually { model.plan == next })
    }

    private let talk = [Entry(role: .user, text: "Why?"), Entry(role: .assistant, text: "Because.")]

    @Test func onlyRealTextIsSubmitted() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        model.draft = "  \n "
        #expect(!model.submitDraft())
        model.draft = " open Safari "
        #expect(model.submitDraft())
        #expect(model.draft.isEmpty)
        #expect(await eventually { controller.commands == [.submit("open Safari")] })
    }

    @Test func theAnswerIsEverythingSinceTheLastRequest() async {
        let entries =
            talk + [
                Entry(role: .user, text: "And?"), Entry(role: .assistant, text: "A"),
                Entry(role: .assistant, text: " "), Entry(role: .assistant, text: "B"),
            ]
        let (_, model) = await session(showing: SessionSnapshot(entries: entries))
        #expect(model.latestRequest == "And?")
        #expect(model.latestAnswer == "A\n\nB")
    }

    @Test func aClosedAnswerStaysClosedUntilTheNextOne() async {
        let (controller, model) = await session(showing: SessionSnapshot(entries: talk))
        #expect(model.showsAnswer)
        model.closeAnswer()
        #expect(!model.showsAnswer)
        controller.show(SessionSnapshot(entries: talk + [Entry(role: .user, text: "And?")]))
        #expect(await eventually { model.snapshot.entries.count == 3 })
        #expect(!model.showsAnswer)
        controller.show(
            SessionSnapshot(entries: talk + [Entry(role: .user, text: "And?"), Entry(role: .assistant, text: "So.")]))
        #expect(await eventually { model.showsAnswer })
    }

    @Test func aSpokenAnswerHidesByItselfButOneToReadStays() async {
        let (_, spoken) = await session(showing: SessionSnapshot(entries: talk), readingTime: .milliseconds(10))
        #expect(await eventually { !spoken.showsAnswer })
        let (_, silent) = await session(
            showing: SessionSnapshot(switches: Switches(voiceOff: true), entries: talk), readingTime: .milliseconds(10))
        #expect(await eventually { silent.showsAnswer })
        try? await Task.sleep(for: .milliseconds(80))
        #expect(silent.showsAnswer)
    }
}

@MainActor
struct OrbTests {
    @Test func theOrbIsGrayOnlyWhileGalliumCannotWork() {
        let unable = [
            SessionSnapshot(switches: Switches(micOff: true), hearing: .ready), SessionSnapshot(hearing: .noMicrophone),
            SessionSnapshot(hearing: .failed(.offline)), SessionSnapshot(hearing: .preparing(progress: 0.5)),
            SessionSnapshot(state: .paused, hearing: .ready, pauses: [.call]),
            SessionSnapshot(state: .paused, hearing: .ready, isMicrophoneOpen: true, pauses: [.dictation]),
            SessionSnapshot(state: .error, problem: .notSignedIn(service: "Claude"), hearing: .ready),
        ]
        let able = [
            SessionSnapshot(hearing: .ready), SessionSnapshot(state: .error, problem: .stuck, hearing: .ready),
            SessionSnapshot(switches: Switches(micOff: true), hearing: .ready, isMicrophoneOpen: true),
            SessionSnapshot(state: .working, switches: Switches(micOff: true), hearing: .ready),
            SessionSnapshot(state: .paused, hearing: .ready, pauses: [.takeover]),
            SessionSnapshot(state: .paused, hearing: .ready, pauses: [.takeover, .call]),
            SessionSnapshot(state: .working, hearing: .ready, isMicrophoneOpen: true, pauses: [.dictation]),
        ]
        #expect(unable.allSatisfy(\.isUnable) && !able.contains { $0.isUnable })
        // Gray, but alive.
        let look = OrbLook.unable
        #expect(look.coreHigh.x == look.coreHigh.y && look.coreHigh.y == look.coreHigh.z && look.flow > 0)
        #expect(!OrbMotion(state: .idle, isUnable: true).isSettled(isStill: false))
    }

    @Test func theOrbComesToRestOnlyWhenNothingMoves() {
        var motion = OrbMotion(state: .idle)
        motion.show(.paused)
        #expect(!motion.isSettled(isStill: false))
        for _ in 0..<180 { motion.advance(by: 1 / 60, level: 0, isStill: false) }
        #expect(motion.isSettled(isStill: false))
        motion.show(.thinking)
        #expect(!motion.isSettled(isStill: false))
        for _ in 0..<180 { motion.advance(by: 1 / 60, level: 0, isStill: true) }
        #expect(motion.isSettled(isStill: true))
        // The voice can come back at any time.
        motion.show(.listening)
        for _ in 0..<180 { motion.advance(by: 1 / 60, level: 0, isStill: true) }
        #expect(!motion.isSettled(isStill: true))
    }

    @Test func theOrbRestsOnlyWhileGalliumWaits() {
        func rests(_ state: AppState, isUnable: Bool = false) -> Bool {
            OrbMotion(state: state, isUnable: isUnable).isResting
        }
        #expect(AppState.allCases.filter { rests($0) } == [.idle])
        // Gray, whatever the reason.
        #expect(rests(.idle, isUnable: true) && rests(.paused, isUnable: true) && rests(.error, isUnable: true))
        // A voice moves it even without its color.
        #expect(!rests(.listening, isUnable: true) && !rests(.speaking, isUnable: true))

        var motion = OrbMotion(state: .idle)
        for (state, isUnable) in [(AppState.idle, true), (.idle, false), (.listening, false), (.idle, false)] {
            motion.show(state, isUnable: isUnable)
            #expect(!motion.isResting)
            for _ in 0..<240 { motion.advance(by: 1 / 120, level: 0, isStill: false) }
            #expect(motion.isResting == (state == .idle))
        }
    }

    @Test func reduceMotionKeepsTheSurfaceStill() {
        var motion = OrbMotion(state: .thinking)
        motion.advance(by: 0.5, level: 0.8, isStill: true)
        #expect(motion.phase == OrbMotion.stillPhase)
        #expect(motion.time == 0)
    }

    @Test func aChangeOfStateNeverJumps() {
        var motion = OrbMotion(state: .idle)
        motion.advance(by: 1 / 60, level: 0, isStill: false)
        let before = motion.look
        motion.show(.error)
        motion.advance(by: 1 / 60, level: 0, isStill: false)
        #expect(abs(motion.look.lobes - before.lobes) < 0.1)
        #expect(abs(motion.look.coreHigh.y - before.coreHigh.y) < 0.05)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func theShaderCompilesAndEveryStateLooksDifferent() throws {
        let renderer = try #require(OrbRenderer.shared)
        var pictures: Set<Data> = []
        for state in AppState.allCases {
            let orb = OrbMotion(state: state).uniforms(isStill: true, hasHalo: true)
            let image = try #require(renderer.image(orb, pixels: 48))
            let pixels = try #require(image.dataProvider?.data as Data?)
            // Clear corner, solid middle.
            #expect(pixels[3] == 0)
            #expect(pixels[(24 * image.bytesPerRow) + 24 * 4 + 3] > 250)
            pictures.insert(pixels)
        }
        #expect(pictures.count == AppState.allCases.count)
    }
}
