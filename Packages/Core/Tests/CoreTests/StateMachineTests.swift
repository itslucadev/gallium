import Core
import Testing

private func machine(after events: StateEvent...) -> StateMachine {
    var machine = StateMachine()
    for event in events { machine.handle(event) }
    return machine
}

@Suite struct StateMachineTests {
    @Test func spokenQuestionRunsThroughToIdle() {
        var machine = StateMachine()
        let steps: [(StateEvent, AppState)] = [
            (.speechStarted, .listening), (.requestAccepted, .thinking), (.answerStarted, .speaking),
            (.finished, .speaking), (.answerEnded, .done), (.dismissed, .idle),
        ]
        #expect(machine.state == .idle)
        for (event, expected) in steps {
            machine.handle(event)
            #expect(machine.state == expected, "after \(event)")
        }
    }

    @Test func answerMayBecomeAudibleAfterTheModelFinished() {
        #expect(machine(after: .requestAccepted, .finished, .answerStarted).state == .speaking)
    }

    @Test func speechThatIsNotForGalliumChangesNothing() {
        #expect(machine(after: .speechStarted, .speechIgnored).state == .idle)
        #expect(machine(after: .requestAccepted, .speechStarted, .speechIgnored).state == .thinking)
        #expect(
            machine(after: .requestAccepted, .taskStarted, .speechStarted, .speechIgnored).state == .working)
    }

    @Test func anAnswerGoesOnAfterSpeechThatWasNothing() {
        var machine = machine(after: .requestAccepted, .answerStarted, .finished, .speechStarted)
        #expect(machine.state == .listening)
        machine.handle(.speechIgnored)
        #expect(machine.state == .speaking)
        machine.handle(.answerEnded)
        #expect(machine.state == .done)
    }

    @Test func speakingOverAnAnswerEndsIt() {
        let taskAfterwards = machine(
            after: .requestAccepted, .taskStarted, .answerStarted, .speechStarted, .answerInterrupted, .speechIgnored)
        var machine = machine(after: .requestAccepted, .answerStarted, .speechStarted, .answerInterrupted)
        #expect(machine.state == .listening)
        machine.handle(.speechIgnored)
        #expect(machine.state == .idle)
        // A task goes on.
        #expect(taskAfterwards.state == .working)
    }

    @Test func newRequestReplacesARunningTask() {
        #expect(machine(after: .requestAccepted, .taskStarted, .requestAccepted).state == .thinking)
    }

    @Test func switchesAreIndependentOfStateAndEachOther() {
        var machine = machine(after: .requestAccepted, .micOff(true))
        #expect(machine.state == .thinking)
        #expect(machine.switches == Switches(micOff: true, voiceOff: false))
        machine.handle(.voiceOff(true))
        machine.handle(.micOff(false))
        #expect(machine.switches == Switches(micOff: false, voiceOff: true))
        machine.handle(.stopped)
        #expect(machine.switches == Switches(micOff: false, voiceOff: true))
    }

    @Test func micOffHearsNothingButTypedRequestsWork() {
        var machine = machine(after: .speechStarted, .micOff(true))
        #expect(machine.state == .idle)
        machine.handle(.speechStarted)
        #expect(machine.state == .idle)
        #expect(!machine.mayHear)
        machine.handle(.requestAccepted)
        #expect(machine.state == .thinking)
    }

    @Test(arguments: [StateEvent.micOff(true), .paused(.call)])
    func speechWithTheTalkKeyAlwaysCounts(_ silence: StateEvent) {
        var machine = machine(after: silence, .heldSpeechStarted)
        #expect(machine.state == .listening)
        #expect(!machine.mayHear)
        machine.handle(.speechIgnored)
        #expect(machine.state != .listening)
    }

    @Test func voiceOffNeverSpeaks() {
        #expect(machine(after: .voiceOff(true), .requestAccepted, .answerStarted).state == .thinking)
        #expect(machine(after: .requestAccepted, .answerStarted, .voiceOff(true)).state == .thinking)
    }

    @Test func takingOverTheMousePausesOnlyATask() {
        #expect(machine(after: .paused(.takeover)).state == .idle)
        var machine = machine(after: .requestAccepted, .taskStarted, .paused(.takeover))
        #expect(machine.state == .paused)
        machine.handle(.resumed(.takeover))
        #expect(machine.state == .working)
    }

    @Test func aCallPausesTheMicButNotTypedRequests() {
        var machine = machine(after: .paused(.call), .speechStarted)
        #expect(machine.state == .paused)
        #expect(!machine.mayHear)
        machine.handle(.requestAccepted)
        #expect(machine.state == .thinking)
        machine.handle(.stopped)
        #expect(machine.state == .paused)
        machine.handle(.resumed(.call))
        #expect(machine.state == .idle)
        #expect(machine.mayHear)
    }

    @Test func aDictationIsShownOnlyAtRest() {
        var machine = machine(after: .requestAccepted, .taskStarted, .paused(.dictation))
        #expect(machine.state == .working)
        machine.handle(.stopped)
        #expect(machine.state == .paused)
        machine.handle(.heldSpeechStarted)
        #expect(machine.state == .listening)
        machine.handle(.speechIgnored)
        #expect(machine.state == .paused)
        machine.handle(.resumed(.dictation))
        #expect(machine.state == .idle)
    }

    @Test func speechFromJustBeforeADictationStillCounts() {
        #expect(machine(after: .speechStarted, .paused(.dictation)).state == .listening)
        #expect(machine(after: .speechStarted, .paused(.dictation), .requestAccepted).state == .thinking)
    }

    @Test func stopEndsEverything() {
        let events: [StateEvent] = [.requestAccepted, .taskStarted, .answerStarted, .paused(.takeover), .stopped]
        var machine = StateMachine()
        for event in events { machine.handle(event) }
        #expect(machine.state == .idle)
    }

    @Test func failureIsShownUntilDismissedOrReplaced() {
        var machine = machine(after: .requestAccepted, .failed(.offline))
        #expect(machine.state == .error)
        #expect(machine.problem == .offline)
        machine.handle(.requestAccepted)
        #expect(machine.state == .thinking)
        #expect(machine.problem == nil)
    }
}
