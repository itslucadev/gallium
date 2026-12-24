import Core
import Foundation
import Session
import Testing

@testable import UI

/// Gallium says why it does not react.
@MainActor
struct HintTests {
    private func model(
        showing snapshot: SessionSnapshot, stays: Duration = .seconds(20)
    ) async -> (FakeSessionController, SessionModel) {
        let controller = FakeSessionController(snapshot: snapshot)
        let model = SessionModel(session: controller, hintTimes: (stays, .milliseconds(30)))
        _ = await eventually { model.snapshot == snapshot }
        return (controller, model)
    }

    @Test func aMicrophoneThatIsOffIsNamedAtTheStartAndWithTheTalkKey() async {
        let (_, model) = await model(
            showing: SessionSnapshot(switches: Switches(micOff: true)), stays: .milliseconds(50))
        #expect(await eventually { model.hint == .microphoneOff })
        #expect(await eventually { model.hint == nil })
        model.send(.talk(true))
        #expect(await eventually { model.hint == .microphoneOff })
    }

    @Test func switchingTheMicrophoneOnSaysHowToTalkOnceItCanHear() async {
        let (controller, model) = await model(showing: SessionSnapshot(switches: Switches(micOff: true)))
        model.send(.micOff(false))
        controller.show(SessionSnapshot(hearing: .preparing(progress: 0.5)))
        #expect(await eventually { model.snapshot.hearing == .preparing(progress: 0.5) })
        #expect(model.hint == nil)
        controller.show(SessionSnapshot(hearing: .ready))
        #expect(await eventually { model.hint == .microphoneOn })
        #expect(PillHint.microphoneOn.text(talkKeys: "X", needsKey: true).contains("X"))
        #expect(
            PillHint.microphoneOn.text(talkKeys: "X", needsKey: false)
                == LocalizedStringResource.ui("hint.justSpeak").string)
    }

    @Test func aTalkKeyWithoutSpeechSaysSo() async {
        let (_, model) = await model(showing: SessionSnapshot(hearing: .ready))
        #expect(model.hint == nil)
        model.send(.talk(true))
        model.send(.talk(false))
        #expect(await eventually { model.hint == .nothingHeard })
    }

    @Test func aTalkKeyWithSpeechSaysNothing() async throws {
        let (controller, model) = await model(showing: SessionSnapshot(hearing: .ready))
        model.send(.talk(true))
        controller.show(SessionSnapshot(state: .listening, hearing: .ready, heard: "open Safari"))
        #expect(await eventually { model.snapshot.state == .listening })
        model.send(.talk(false))
        controller.show(SessionSnapshot(hearing: .ready))
        #expect(await eventually { model.snapshot.state == .idle })
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.hint == nil)
    }
}
