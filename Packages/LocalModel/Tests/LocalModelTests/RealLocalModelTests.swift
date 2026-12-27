import Foundation
import LocalModel
import Testing

@testable import LocalModelLive

/// The whole chain with the real files, about 1.1 GB. Off unless GALLIUM_LOCAL_MODEL names a folder for them; what is
/// missing there is downloaded.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GALLIUM_LOCAL_MODEL"] != nil))
struct RealLocalModelTests {
    @Test func downloadsStartsAnswersAndEnds() async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["GALLIUM_LOCAL_MODEL"])
        let model = LiveLocalModel(folder: URL(filePath: folder))
        await model.setOn(true)
        for await state in await model.states() {
            if case .failed(let problem) = state { throw problem }
            if state == .ready { break }
        }
        let list = ["button Reply", "button Archive", "field Search"]
        await model.read(list)
        let start = ContinuousClock.now
        let answer = try #require(await model.answer("click archive", on: list))
        print("MEASURE \(answer.text) \(answer.probability) in \(ContinuousClock.now - start)")
        #expect(answer.text == "click 002")
        await model.stop()
        #expect(await !model.isLoaded)
    }
}
