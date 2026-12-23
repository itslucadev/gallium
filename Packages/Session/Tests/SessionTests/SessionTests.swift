import Core
import Session
import Testing

@testable import SessionLive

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

@Test(.timeLimit(.minutes(1))) func observersMayLeaveWhileSnapshotsAreSent() async {
    let broadcast = Broadcast(SessionSnapshot())
    let fake = FakeSessionController()
    await withTaskGroup { group in
        group.addTask {
            for number in 0..<20_000 {
                let snapshot = SessionSnapshot(heard: String(number))
                broadcast.send(snapshot)
                fake.show(snapshot)
            }
        }
        for stream in [broadcast.stream, fake.snapshots] {
            group.addTask {
                for _ in 0..<3_000 {
                    let observer = Task { for await _ in stream() {} }
                    await Task.yield()
                    observer.cancel()
                    await observer.value
                }
            }
        }
    }
}
