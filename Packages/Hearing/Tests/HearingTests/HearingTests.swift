import Hearing
import Testing

@Test func deliversUtterancesUntilStopped() async throws {
    let hearing = FakeUtteranceSource()
    let events = hearing.start()
    let utterance = Utterance(text: "Öffne Safari", language: .init(identifier: "de"), isFinal: true)
    hearing.send(.speechStarted)
    hearing.send(.utterance(utterance))
    await hearing.stop()
    hearing.send(.speechStarted)

    var received: [HearingEvent] = []
    for try await event in events { received.append(event) }
    #expect(received == [.speechStarted, .utterance(utterance)])
    #expect(!hearing.isListening)
}
