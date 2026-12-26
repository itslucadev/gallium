import Foundation
import SwiftUI
import Testing

@testable import UI

private let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/UI")
    .standardized

private struct Catalog: Decodable {
    struct Entry: Decodable { let localizations: [String: Localization] }
    struct Localization: Decodable { let stringUnit: Unit? }
    struct Unit: Decodable {
        let state: String
        let value: String
    }
    let strings: [String: Entry]
}

private func catalog() throws -> Catalog {
    let file = sources.appending(path: "Resources/Localizable.xcstrings")
    return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
}

@Test func everyStringIsTranslated() throws {
    let catalog = try catalog()
    #expect(!catalog.strings.isEmpty)
    for (key, entry) in catalog.strings {
        for language in ["en", "de"] {
            #expect(entry.localizations[language]?.stringUnit?.state == "translated", "\(key) in \(language)")
        }
    }
}

/// Reads the keys from the sources, because a missing one would only show up as a strange text on the screen.
@Test func everyTextInTheSourcesIsInTheCatalogAndTheOtherWayRound() throws {
    let file = sources.appending(path: "Resources/Localizable.xcstrings")
    let catalog = try #require(
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let entries = try #require(catalog["strings"] as? [String: Any])
    let known = Set(entries.keys.map { String($0.prefix { $0 != " " }) })
    let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
    var all = ""
    for case let url as URL in files where url.pathExtension == "swift" {
        all += try String(contentsOf: url, encoding: .utf8)
    }
    let used = Set(all.matches(of: /\.ui\(\s*"([A-Za-z0-9.]+)/).map { String($0.1) })
        .union(all.matches(of: /Text\(ui: "([A-Za-z0-9.]+)/).map { String($0.1) })
    #expect(used.subtracting(known).isEmpty)
    #expect(known.filter { !all.contains("\"\($0)") }.isEmpty)
}

@Test func placeholdersAreTheSameInBothLanguages() throws {
    for (key, entry) in try catalog().strings {
        let count = entry.localizations.mapValues { ($0.stringUnit?.value ?? "").matches(of: /%(\d\$)?(@|lld)/).count }
        #expect(count["en"] == count["de"], "\(key)")
        #expect(count["en"] == key.matches(of: /%(@|lld)/).count, "\(key)")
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
            LicenseNotice(name: "A", license: "", kind: .component, text: "a"),
            LicenseNotice(name: "B", license: "", kind: .component, text: "b"),
        ])
}
