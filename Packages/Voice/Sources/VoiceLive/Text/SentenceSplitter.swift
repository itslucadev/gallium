import Foundation

/// A sentence as it was written, and as it is read out.
struct Sentence: Sendable, Equatable {
    let written: String
    let spoken: String
}

/// Cuts streamed text into sentences. When in doubt it does not cut: a long sentence sounds fine, a torn one does not.
struct SentenceSplitter {
    /// Longer sentences are cut at a comma or a space, so that speech does not wait for them.
    private static let longest = 240
    private static let ends: Set<Character> = [".", "!", "?", "…"]
    /// End a sentence without a space after them.
    private static let wideEnds: Set<Character> = ["。", "！", "？"]
    private static let closers: Set<Character> = ["\"", "'", "”", "“", "’", "»", "«", ")", "]", "*", "_", "`"]
    private static let openers: Set<Character> = ["\"", "'", "“", "„", "‘", "»", "«", "(", "[", "*", "_", "`"]
    private static let abbreviations: Set<String> = [
        // German
        "abs", "art", "bzgl", "bzw", "ca", "dgl", "evtl", "exkl", "fr", "ggf", "hr", "hrsg", "inkl", "max", "mind",
        "min", "mio", "mrd", "nr", "prof", "sog", "std", "str", "tel", "usw", "vgl", "zzgl", "zzt",
        // English
        "approx", "apt", "ave", "co", "corp", "dept", "est", "etc", "fig", "inc", "jr", "ltd", "mr", "mrs", "ms", "mt",
        "sr", "vol", "vs",
        // Both
        "dr", "st", "jan", "feb", "apr", "aug", "sep", "sept", "okt", "oct", "nov", "dez", "dec",
    ]

    private var rest = ""
    /// The fence that ends the code block being skipped.
    private var fence: String?

    /// Whether the text so far could be the end of what is said for now.
    var looksComplete: Bool {
        guard fence == nil else { return false }
        let end = rest.reversed().drop { $0.isWhitespace || Self.closers.contains($0) }.first
        return end.map { Self.ends.contains($0) || $0 == ":" } ?? false
    }

    /// The sentences that are complete now.
    mutating func add(_ text: String) -> [Sentence] {
        rest += text
        var sentences: [Sentence] = []
        while let piece = nextPiece() {
            if let sentence = Self.sentence(piece) { sentences.append(sentence) }
        }
        return sentences
    }

    /// Everything that is left, at the end or in a pause.
    mutating func finish() -> [Sentence] {
        var sentences = add("")
        if fence == nil, Self.fence(at: rest) == nil, let last = Self.sentence(rest) { sentences.append(last) }
        rest = ""
        return sentences
    }

    private static func sentence(_ piece: String) -> Sentence? {
        let written = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = SpokenText.from(written)
        return spoken.isEmpty ? nil : Sentence(written: written, spoken: spoken)
    }

    // MARK: Cutting

    /// Takes the next complete piece off the text. Code blocks are dropped on the way.
    private mutating func nextPiece() -> String? {
        while true {
            if let fence {
                guard let lineEnd = rest.firstIndex(where: \.isNewline) else { return nil }
                if rest[..<lineEnd].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { self.fence = nil }
                rest.removeSubrange(...lineEnd)
            } else {
                rest = String(rest.drop(while: \.isWhitespace))
                guard let fence = Self.fence(at: rest) else { break }
                guard let lineEnd = rest.firstIndex(where: \.isNewline) else { return nil }
                self.fence = fence
                rest.removeSubrange(...lineEnd)
            }
        }
        guard let cut = Self.firstCut(in: rest) else { return nil }
        let piece = String(rest[..<cut])
        rest.removeSubrange(..<cut)
        return piece
    }

    private static func fence(at text: String) -> String? {
        ["```", "~~~"].first { text.hasPrefix($0) }
    }

    /// Where the first sentence of the text ends, if that is certain already.
    private static func firstCut(in text: String) -> String.Index? {
        let isTableRow = text.first == "|"
        var index = text.startIndex
        var length = 0
        var comma: String.Index?
        var space: String.Index?
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character.isNewline { return next }
            if !isTableRow {
                if wideEnds.contains(character) { return next }
                if ends.contains(character), let cut = sentenceEnd(at: index, in: text) { return cut }
                if character.isWhitespace {
                    space = next
                    if index > text.startIndex, ",;:–".contains(text[text.index(before: index)]) { comma = next }
                }
            }
            length += 1
            if length > longest, let cut = comma ?? space { return cut }
            index = next
        }
        return nil
    }

    /// The end of the sentence whose last mark is at `index`, or nil if it goes on or the text ends too early to tell.
    private static func sentenceEnd(at index: String.Index, in text: String) -> String.Index? {
        let after = text[text.index(after: index)...].drop { closers.contains($0) || ends.contains($0) }
        guard let gap = after.first, gap.isWhitespace else { return nil }
        let following = after.drop { $0.isWhitespace && !$0.isNewline }
        // The next word decides: without it "z." could go on with "B.".
        guard let next = following.first else { return nil }
        if next.isNewline { return after.startIndex }
        guard let start = following.first(where: { !openers.contains($0) }), !start.isLowercase else { return nil }
        if text[index] == ".", isAbbreviation(wordBefore: index, in: text) { return nil }
        return after.startIndex
    }

    /// Whether the dot at `index` belongs to its word: "Dr.", "z. B.", "3. Mai".
    private static func isAbbreviation(wordBefore index: String.Index, in text: String) -> Bool {
        let word = text[..<index].reversed().prefix { !$0.isWhitespace && !openers.contains($0) && $0 != "/" }
        let letters = String(word.reversed()).lowercased()
        if letters.isEmpty || abbreviations.contains(letters) { return true }
        // Days and ordinal numbers.
        if letters.count <= 2, letters.allSatisfy(\.isNumber) { return true }
        // Initials and everything with short parts: "e.g", "d.h", "24.12".
        return letters.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            $0.allSatisfy(\.isNumber) ? $0.count <= 2 : $0.count == 1 && $0.allSatisfy(\.isLetter)
        }
    }
}
