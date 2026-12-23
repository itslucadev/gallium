import Testing
import Voice

@Test func stopsWhileTextIsStillArriving() async throws {
    let voice = FakeSpeechOutput()
    let (text, writer) = AsyncStream<String>.makeStream()
    var events = voice.speak(text, language: nil).makeAsyncIterator()
    writer.yield("One.")
    #expect(try await events.next() == .started)
    #expect(try await events.next() == .spoke("One."))

    await voice.stop()
    writer.yield("Two.")
    #expect(try await events.next() == nil)
}
