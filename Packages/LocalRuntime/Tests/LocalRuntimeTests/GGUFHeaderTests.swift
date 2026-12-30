import Foundation
import Testing

@testable import LocalRuntime

@Suite struct GGUFHeaderTests {
    private func number(_ value: some FixedWidthInteger) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
    private func text(_ text: String) -> Data { number(UInt64(text.utf8.count)) + Data(text.utf8) }
    private func file(_ entries: [Data], count: UInt64? = nil) -> Data {
        Data("GGUF".utf8) + number(UInt32(3)) + number(UInt64(7)) + number(count ?? UInt64(entries.count))
            + entries.reduce(Data(), +)
    }
    private var kind: Data { text("general.architecture") + number(UInt32(8)) + text("clip") }

    @Test func readsTextsAndSkipsTheRest() throws {
        let numbers = text("a") + number(UInt32(9)) + number(UInt32(4)) + number(UInt64(2)) + number(UInt64(5))
        let words = text("b") + number(UInt32(9)) + number(UInt32(8)) + number(UInt64(2)) + text("x") + text("yy")
        let yes = text("c") + number(UInt32(7)) + number(UInt8(1))
        let no = text("d") + number(UInt32(7)) + number(UInt8(0))
        let header = try #require(GGUFHeader(file([numbers, words, yes, no, kind])))
        #expect(header.texts == ["general.architecture": "clip"] && header.flags == ["c"])
    }

    @Test func readsWhatIsThereOfABeginning() throws {
        let all = file([kind, text("later") + number(UInt32(8)) + text("value")])
        #expect(GGUFHeader(all.dropLast(3))?.texts == ["general.architecture": "clip"])
        for end in 0..<all.count { _ = GGUFHeader(all.prefix(end)) }
    }

    @Test func believesNoLength() {
        #expect(GGUFHeader(Data("hello, this is no such file".utf8)) == nil)
        let long = text("a") + number(UInt32(8)) + number(UInt64.max)
        #expect(GGUFHeader(file([kind, long], count: .max))?.texts.count == 1)
        for inner in [UInt32(8), 9, 12, 99] {
            let list = text("a") + number(UInt32(9)) + number(inner) + number(UInt64.max)
            #expect(GGUFHeader(file([kind, list]))?.texts.count == 1)
        }
    }
}
