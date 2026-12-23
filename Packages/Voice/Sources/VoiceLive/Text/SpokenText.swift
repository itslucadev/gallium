import Foundation

/// Turns written text into text that can be read out: without markup, emoji and the long part of addresses.
/// Numbers, dates and times stay as they are, both voices read them well.
enum SpokenText {
    /// Empty if there is nothing to say.
    static func from(_ written: String) -> String {
        var text = written
        if text.hasPrefix("|") {
            text = text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        text.replace(/^(?:#{1,6}\s+|>\s*|[-*+•]\s+(?:\[[ xX]\]\s+)?)+/, with: "")
        text.replace(/!?\[([^\]]*)\]\([^)\s]*(?:\s+"[^"]*")?\)/) { String($0.output.1) }
        text.replace(/\[\^?\d+\]/, with: "")
        text.replace(/(?:https?:\/\/|www\.)[^\s<>()"“”„]+/) { address($0.output) }
        text.replace(/<\/?[A-Za-z][^<>]*>/, with: "")
        text = withoutMarks(text)
        text.replace(/\s*(?:→|->|=>)\s*/, with: ", ")
        text.replace(/\s+/, with: " ")
        text.replace(/\ ([.,;:!?…])/) { String($0.output.1) }
        text = text.trimmingCharacters(in: .whitespaces)
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        // List items and headings end like a sentence, otherwise the voice hangs in the air.
        if let last = text.last, last.isLetter || last.isNumber { text += "." }
        return text
    }

    /// "https://www.example.com/a?b=c." becomes "example.com."
    private static func address(_ match: Substring) -> String {
        let end = match.reversed().prefix { ".,;:!?*_`'".contains($0) }.reversed()
        var host = match.dropLast(end.count)
        for start in ["https://", "http://", "www."] where host.hasPrefix(start) { host = host.dropFirst(start.count) }
        return host.prefix { !"/?#:".contains($0) } + String(end)
    }

    /// Drops emphasis, code marks, brackets and emoji. Square brackets would be stage directions to ElevenLabs.
    private static func withoutMarks(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            let before = index > 0 ? characters[index - 1] : " "
            let after = index + 1 < characters.count ? characters[index + 1] : " "
            switch character {
            case "`", "[", "]", "{", "}", "~": continue
            case "*":
                // "3 * 4" is a calculation.
                if before.isWhitespace, after.isWhitespace { result.append(character) }
            case "_":
                if before.isLetter || before.isNumber, after.isLetter || after.isNumber { result.append(" ") }
            default:
                if let kept = withoutEmoji(character) { result.append(kept) }
            }
        }
        return result
    }

    private static func withoutEmoji(_ character: Character) -> Character? {
        guard let first = character.unicodeScalars.first else { return nil }
        // A digit in a box is still a digit.
        if first.isASCII { return character.isNewline ? " " : Character(first) }
        let isEmoji = character.unicodeScalars.contains {
            $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x200D && first.properties.isEmoji
        }
        return isEmoji ? nil : character
    }
}
