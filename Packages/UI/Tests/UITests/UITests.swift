import Foundation
import SwiftUI
import Testing

@testable import UI

private let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/UI")
    .standardized

@Test func everyStringIsTranslated() throws {
    struct Catalog: Decodable {
        struct Entry: Decodable { let localizations: [String: Localization] }
        struct Localization: Decodable { let stringUnit: Unit? }
        struct Unit: Decodable { let state: String }
        let strings: [String: Entry]
    }
    let file = sources.appending(path: "Resources/Localizable.xcstrings")
    let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
    #expect(!catalog.strings.isEmpty)
    for (key, entry) in catalog.strings {
        for language in ["en", "de"] {
            #expect(entry.localizations[language]?.stringUnit?.state == "translated", "\(key) in \(language)")
        }
    }
}

@Test func licensesAreReadByNameAndOtherFilesIgnored() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for (name, text) in [("B.txt", "b"), ("A.txt", "a"), ("README.md", "x")] {
        try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
    }
    #expect(
        try LicenseNotice.load(from: folder) == [
            LicenseNotice(name: "A", text: "a"), LicenseNotice(name: "B", text: "b"),
        ])
}
