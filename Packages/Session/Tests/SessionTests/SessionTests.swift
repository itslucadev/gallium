import Core
import Session
import Testing

@Test func everyObserverGetsTheCurrentSnapshotFirst() async {
    let session = FakeSessionController()
    var first = session.snapshots().makeAsyncIterator()
    #expect(await first.next()?.state == .idle)

    session.show(SessionSnapshot(state: .thinking))
    var second = session.snapshots().makeAsyncIterator()
    #expect(await first.next()?.state == .thinking)
    #expect(await second.next()?.state == .thinking)

    await session.send(.voiceOff(true))
    #expect(session.commands == [.voiceOff(true)])
}
