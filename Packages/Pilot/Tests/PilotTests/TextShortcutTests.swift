import Core
import Foundation
import Testing

@testable import PilotLive

// Reading texts takes shortcuts, since every look at the screen reads thousands. Pages choose their texts, so every
// shortcut has to say exactly what the long way says. `Slow` is that long way: no shortcut, one step after the other.

private enum Slow {
    struct Reading: Equatable {
        var words: [String] = []
        var spelled: [String] = []
    }

    static func visible(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
            let properties = scalar.properties
            if properties.isWhitespace || properties.generalCategory == .control {
                scalars.append(" ")
            } else if !properties.isDefaultIgnorableCodePoint,
                ![.format, .privateUse].contains(properties.generalCategory)
            {
                scalars.append(scalar)
            }
        }
        return String(scalars).split(separator: " ").joined(separator: " ")
    }

    static func fold(_ text: String) -> String {
        String(text.lowercased().map { FoldedText.lookalikes[$0] ?? $0 })
            .replacingOccurrences(of: "ß", with: "ss")
            .folding(
                options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX"))
    }

    static func readings(of text: String) -> [Reading] {
        let clean = visible(text).filter { !["'", "\u{2019}", "\u{2018}", "`", "\u{B4}"].contains($0) }
        var split = ""
        for character in clean {
            if character.isUppercase, split.last?.isLowercase == true { split.append(" ") }
            split.append(character)
        }
        let plain = fold(clean)
        var sources = [plain, fold(split)]
        if plain.contains(where: \.isLetter),
            plain.contains(where: { FoldedText.digitLetters[$0] != nil || $0 == "1" })
        {
            for one in ["l", "i"] as [Character] {
                sources.append(String(plain.map { $0 == "1" ? one : FoldedText.digitLetters[$0] ?? $0 }))
            }
        }
        return sources.map(reading)
    }

    private static func reading(_ folded: String) -> Reading {
        var reading = Reading()
        var letters = ""
        for word in folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) + ["  "] {
            if word.count == 1 {
                letters += word
                continue
            }
            if !letters.isEmpty { reading.words.append(letters) }
            if letters.count > 2 { reading.spelled.append(letters) }
            letters = ""
            if word != "  " { reading.words.append(word) }
        }
        return reading
    }

    static func matches(_ list: RiskWords.List, _ reading: Reading) -> Bool {
        let candidates = reading.words + (reading.words.count <= 4 ? [reading.words.joined()] : [])
        return candidates.contains { word in list.words.contains(word) || list.stems.contains { word.contains($0) } }
            || reading.spelled.contains { text in list.words.contains { $0.count > 2 && text.contains($0) } }
            || list.phrases.contains { phrase in
                reading.words.indices.contains { reading.words[$0...].starts(with: phrase) }
            }
    }

    static func namesPlace(_ text: String) -> Bool {
        let words = text.split(separator: " ").map { fold(String($0)) }.filter { !RiskWords.owners.contains($0) }
        return !words.isEmpty && words.allSatisfy(RiskWords.places.contains)
    }

    static func kind(in text: String) -> Core.Confirmation.Kind? {
        if namesPlace(text) { return nil }
        for (kind, symbols) in RiskWords.symbols where text.contains(where: symbols.contains) { return kind }
        let readings = readings(of: text)
        return RiskWords.lists.first { list in readings.contains { matches(list, $0) } }?.kind
    }

    static func namesCurrency(_ text: String) -> Bool {
        text.contains(/[€$£¥]|\b(?:EUR|USD|GBP|CHF|JPY|Euro)\b/.ignoresCase())
    }
}

/// Everything the word lists know, plus labels and sentences around them.
private let known: [String] = {
    let lists =
        RiskWords.lists + [
            RiskWords.secret, RiskWords.protection, RiskWords.paymentData, RiskWords.commandLine,
        ]
    let words = lists.flatMap { $0.words.sorted() + $0.stems + $0.phrases.map { $0.joined(separator: " ") } }
    return words + [
        "", " ", "Weather in Berlin", "Überweisung bestätigen", "Größe ändern", "Löschen", "Schließen", "Kündigen",
        "Jetzt kaufen", "Zurücksetzen", "Für später sichern", "newNoteButton", "9,99 €", "$4.99/month", "EUR 5", "5EUR",
        "Euro-Zone", "neuro", "Europe", "(usd)", "eur.", "a.eur.b", "x_chf", "Don't save", "Don’t save", "5end",
        "De1ete", "1", "11 0", "B u y  n o w", "By continuing, you agree to our Terms. Next", "Ich stimme zu\nWeiter",
    ]
}()

/// What makes texts hard: marks, twins and look-alikes, folding by case, things nobody sees, breaks, currencies.
private let tricks = [
    "\u{301}", "\u{308}", "\u{20E3}", "\u{FE0F}", "\u{200D}", "\u{200B}", "\u{AD}", "\u{202E}", "\u{2060}", "\u{E000}",
    "\u{3164}", "\u{34F}", "\0", "\u{7F}", "\u{85}", "\r\n", "\r", "\n", "\t", "\u{A0}", "\u{3000}", "\u{2028}", " ",
    "  ", "\u{212A}", "ſ", "ı", "İ", "ß", "ẞ", "ﬁ", "ﬆ", "Å", "Ａ", "ｅ", "Ⓢ", "①", "²", "½", "ª", "ǅ", "ä", "a\u{308}",
    "Ö", "é", "а", "е", "О", "с", "Ѕ", "ο", "Σ", "ς", "ł", "ø", "ɡ", "日", "한", "ᄀ", "ह", "🛒", "🗑️", "👨‍👩‍👧",
    "\u{1F1E9}\u{1F1EA}", "'", "’", "‘", "`", "´", "\u{1FEF}", "\u{37E}", ";", ".", "-", "_", "…", "0", "1", "3", "4",
    "5", "7", "@", "$", "!", "|", "€", "£", "¥", "＄", "￡", "₤", "EUR", "eur", "UsD", "Euro", "chf", "a", "I", "Z",
]

/// Repeats the same texts in every run.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

private func expectSame(_ text: String) {
    let shown = Comment(rawValue: String(text.debugDescription.prefix(300)))
    #expect(Array(FoldedText.visible(text).utf8) == Array(Slow.visible(text).utf8), shown)
    #expect(Array(FoldedText.fold(text).utf8) == Array(Slow.fold(text).utf8), shown)
    #expect(RiskWords.namesCurrency(text) == Slow.namesCurrency(text), shown)
    #expect(RiskWords.kind(in: text) == Slow.kind(in: text), shown)
    let fast = FoldedText.readings(of: text)
    let slow = Slow.readings(of: text)
    // The same reading twice finds nothing new, but the first one counts on its own.
    let distinct = fast.map { Slow.Reading(words: $0.words, spelled: $0.spelled) }
    #expect(
        distinct.first == slow.first && distinct.allSatisfy(slow.contains) && slow.allSatisfy(distinct.contains), shown)
    for list in RiskWords.lists + [
        RiskWords.secret, RiskWords.protection, RiskWords.paymentData, RiskWords.commandLine,
    ] {
        #expect(fast.contains(where: list.matches) == slow.contains { Slow.matches(list, $0) }, shown)
    }
}

@Test func shortcutsReadKnownWordsLikeTheLongWay() {
    for text in known {
        for variant in [text, text.uppercased(), text.capitalized, text.map(String.init).joined(separator: " ")] {
            expectSame(variant)
        }
    }
}

/// Every trick at the start, inside and at the end of words that matter.
@Test func shortcutsAreNotFooled() {
    for text in ["pay", "Send", "Jetzt kaufen", "löschen", "5 EUR", "usd", "Password", "check out"] {
        for trick in tricks {
            for offset in Set([0, 1, text.count / 2, text.count - 1, text.count]) {
                var tricked = text
                tricked.insert(contentsOf: trick, at: text.index(text.startIndex, offsetBy: offset))
                expectSame(tricked)
            }
            for letter in Set(text) { expectSame(text.replacingOccurrences(of: String(letter), with: trick)) }
        }
    }
}

/// A mark after a line break stands alone. Were the break left out, it would turn the symbol into another one.
@Test func nothingNearASymbolHidesIt() {
    for symbol in RiskWords.symbols.flatMap(\.1) {
        for trick in tricks {
            for gap in ["", " ", "\n", "\r\n", "\0", "x"] { expectSame("\(symbol)\(gap)\(trick)") }
        }
    }
    #expect(RiskWords.kind(in: "\u{1F6D2}\n\u{301}") == .buy)
}

/// "My orders" is a place, "order" is not.
@Test func placesAreReadLikeTheLongWay() {
    for owner in RiskWords.owners.sorted() + ["", "x"] {
        for place in RiskWords.places.sorted() + ["", "order", "kaufen"] { expectSame("\(owner) \(place)") }
    }
}

@Test func shortcutsReadRandomMixesLikeTheLongWay() {
    var random = Seeded(state: 13)
    for _ in 0..<2500 {
        var parts: [String] = []
        for _ in 0..<Int.random(in: 1...8, using: &random) {
            let word = known.randomElement(using: &random)!
            switch Int.random(in: 0..<6, using: &random) {
            case 0: parts.append(word)
            case 1: parts.append(String(word.prefix(3)))
            case 2: parts.append(word.capitalized)
            default: parts.append(tricks.randomElement(using: &random)!)
            }
        }
        expectSame(parts.joined(separator: Bool.random(using: &random) ? "" : " "))
    }
}

/// With something risky only at the very end.
@Test func shortcutsReadLongTextsLikeTheLongWay() {
    let filler = String(repeating: "Weather in Berlin today. ", count: 800)
    for end in ["Kaufen", "5 €", "send\u{301}", "p a y", "usd\u{301}", "loschen", "check  out"] {
        expectSame(filler + end)
        expectSame(filler.replacingOccurrences(of: "e", with: "ё") + end)
    }
}

/// A character whose other case or canonical twin is a letter of a currency must not slip past the shortcut.
@Test func noCharacterHidesACurrency() {
    let letters = Set("eurusdgbpchfjpyo€$£¥".unicodeScalars)
    let twins = (0...0x10FFFF).compactMap(Unicode.Scalar.init).filter { scalar in
        let properties = scalar.properties
        let forms = [
            properties.lowercaseMapping, properties.uppercaseMapping.lowercased(),
            String(scalar).decomposedStringWithCompatibilityMapping.lowercased(),
        ]
        return forms.contains { !letters.isDisjoint(with: $0.unicodeScalars) }
    }
    #expect(twins.count > 500)
    for twin in twins {
        let folded = String(twin).decomposedStringWithCompatibilityMapping.lowercased()
        for code in ["eur", "usd", "gbp", "chf", "jpy"] {
            for letter in code where folded.contains(letter) {
                let text = "5 " + code.replacingOccurrences(of: String(letter), with: String(twin))
                #expect(RiskWords.namesCurrency(text) == Slow.namesCurrency(text), "\(text.debugDescription)")
            }
        }
        let text = "5 \(twin)"
        #expect(RiskWords.namesCurrency(text) == Slow.namesCurrency(text), "\(text.debugDescription)")
    }
}
