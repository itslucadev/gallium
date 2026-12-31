import Foundation

/// Text reduced to what a person reads: no invisible characters, accents, look-alike letters or spacing tricks.
/// Labels come from apps and web pages, which may try to hide what a button does.
struct FoldedText {
    /// Lower-case words. Letters written one by one ("S e n d") count as one word.
    let words: [String]
    /// The words that were written letter by letter. They may hold several words: "B u y  n o w".
    let spelled: [String]
    /// All words with spaces between them, to rule out words and phrases at once.
    let line: String

    /// All words in one piece, for labels broken up by line breaks or symbols.
    var joined: String { words.joined() }

    private init(folded text: String) {
        var words: [String] = []
        var spelled: [String] = []
        var letters = ""
        func finishLetters() {
            if !letters.isEmpty { words.append(letters) }
            if letters.count > 2 { spelled.append(letters) }
            letters = ""
        }
        for word in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            if word.count == 1 {
                letters += word
            } else {
                finishLetters()
                words.append(String(word))
            }
        }
        finishLetters()
        self.words = words
        line = words.joined(separator: " ")
        self.spelled = spelled
    }

    /// Every way the text can reasonably be read.
    static func readings(of text: String) -> [FoldedText] {
        let clean = visible(text).filter { !"'\u{2019}\u{2018}`\u{B4}".contains($0) }
        let split = splittingCamelCase(clean)
        let plain = fold(clean)
        var sources = split == clean ? [plain] : [plain, fold(split)]
        // "5end" and "De1ete": digits and symbols used as letters.
        if plain.contains(where: \.isLetter), plain.contains(where: { digitLetters[$0] != nil || $0 == "1" }) {
            for one in plain.contains("1" as Character) ? ["l", "i"] : ["l"] as [Character] {
                sources.append(String(plain.map { $0 == "1" ? one : digitLetters[$0] ?? $0 }))
            }
        }
        return sources.map(FoldedText.init(folded:))
    }

    /// The text without characters that cannot be seen or that change the reading direction, on one line.
    static func visible(_ text: String) -> String {
        if isPlain(text), text.utf8.first != 0x20, text.utf8.last != 0x20, !text.has("  ") { return text }
        var scalars = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
            let properties = scalar.properties
            if properties.isWhitespace || properties.generalCategory == .control {
                scalars.append(" ")
            } else if !properties.isDefaultIgnorableCodePoint, properties.generalCategory != .format,
                properties.generalCategory != .privateUse
            {
                scalars.append(scalar)
            }
        }
        return String(scalars).split(separator: " ").joined(separator: " ")
    }

    /// Only the characters of an old typewriter. Nothing in there can hide, combine or look like something else, so the
    /// long way through Unicode would change nothing.
    private static func isPlain(_ text: String) -> Bool { text.utf8.allSatisfy { (0x20..<0x7F).contains($0) } }

    /// Whether the text has characters that nobody sees, and that a reader of the bytes gets all the same.
    static func hasInvisible(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            $0.properties.isDefaultIgnorableCodePoint
                || [.format, .control, .privateUse].contains($0.properties.generalCategory)
        }
    }

    /// Lower-case, without accents, with look-alikes from other alphabets replaced. Keeps punctuation.
    static func fold(_ text: String) -> String {
        if isPlain(text) { return text.lowercased() }
        let mapped = String(text.lowercased().map { lookalikes[$0] ?? $0 })
        return mapped.replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: posix)
    }

    /// Whether the text has letters outside the Latin alphabet, which the word lists cannot judge.
    static func hasForeignLetters(_ text: String) -> Bool {
        visible(text).unicodeScalars.contains { scalar in
            guard scalar.properties.isAlphabetic else { return false }
            return switch scalar.value {
            case 0...0x24F, 0x1E00...0x1EFF, 0x2070...0x218F, 0x24B6...0x24E9: false
            default: true
            }
        }
    }

    private static func splittingCamelCase(_ text: String) -> String {
        var result = ""
        for character in text {
            if character.isUppercase, result.last?.isLowercase == true { result.append(" ") }
            result.append(character)
        }
        return result
    }

    private static let posix = Locale(identifier: "en_US_POSIX")
    static let digitLetters: [Character: Character] = [
        "0": "o", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i", "|": "l",
    ]
    static let lookalikes: [Character: Character] = [
        // Cyrillic
        "а": "a", "в": "b", "с": "c", "ԁ": "d", "е": "e", "ё": "e", "һ": "h", "н": "h", "і": "i", "ї": "i", "ј": "j",
        "к": "k", "ӏ": "l", "м": "m", "п": "n", "о": "o", "р": "p", "ѕ": "s", "т": "t", "ц": "u", "ѵ": "v", "ԝ": "w",
        "х": "x", "у": "y",
        // Greek
        "α": "a", "β": "b", "ε": "e", "η": "n", "ι": "i", "κ": "k", "ν": "v", "ο": "o", "ρ": "p", "τ": "t", "υ": "u",
        "χ": "x", "ς": "s",
        // Latin letters that keep their shape under accent folding
        "ı": "i", "ɡ": "g", "ɑ": "a", "ł": "l", "ø": "o", "đ": "d", "ƒ": "f", "ʏ": "y", "ɴ": "n", "ᴅ": "d", "ᴇ": "e",
    ]
}

extension String {
    /// Whether the bytes of `part` are in the text. Much faster than `contains`, but blind to accents that follow as
    /// characters of their own: "no" only rules out what `contains` would not find either, if `part` has no other
    /// spelling in Unicode.
    func has(_ part: String) -> Bool {
        var (text, part) = (self, part)
        return text.withUTF8 { text in
            part.withUTF8 { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
        }
    }
}
