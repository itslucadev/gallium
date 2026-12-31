import Core
import Foundation

/// "Such auf Google nach Zügen": a search whose place was said. Without one it could mean the app in front.
enum SpokenSearch {
    private enum Place {
        case web, videos

        init(_ name: Substring) { self = name.hasPrefix("you") ? .videos : .web }

        func address(_ words: String) -> URL? {
            let (site, name) =
                switch self {
                case .web: ("https://www.google.com/search", "q")
                case .videos: ("https://www.youtube.com/results", "search_query")
                }
            return URL(string: site)?.appending(queryItems: [URLQueryItem(name: name, value: words)])
        }
    }

    /// Another step, a change of mind, or something that only the screen can tell.
    private static let unclear: Set = [
        "und", "and", "dann", "then", "oder", "or", "nicht", "not", "don't", "nein", "no", "doch", "sondern", "warte",
        "wait", "actually", "hier", "here", "this", "that", "these", "those", "it", "them", "dies", "diese", "diesem",
        "diesen", "dieser", "dieses", "ihm", "ihn", "ihr", "ihnen", "danach", "davon", "markierten", "selected",
    ]

    /// How every sentence in `parts` begins. Most requests begin differently and need no pattern, which are slow.
    private static let beginnings = ["such", "schau", "kannst du ", "search ", "can you ", "goog"]

    /// - Parameter sentence: In lower case, without punctuation around it.
    static func call(for sentence: String) -> ToolCall? {
        guard beginnings.contains(where: sentence.hasPrefix), let (place, words) = parts(of: sentence)
        else { return nil }
        let said = words.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        // A comma or a full stop may begin the next step.
        guard !said.isEmpty, said != ["das"], said != ["dem"], unclear.isDisjoint(with: said),
            words.firstMatch(of: /[,;:!?]|\.\s/) == nil
        else { return nil }
        return place.address(String(words)).map { .openURL($0) }
    }

    private static func parts(of sentence: String) -> (Place, Substring)? {
        // The place first: "such auf google nach zügen", "search youtube for trains".
        if let match = sentence.wholeMatch(
            of:
                /(?:kannst du )?(?:suche?|schau) (?:auf|bei|in|im) (google|youtube|you tube|internet|web|netz) nach (.+)/
        ) {
            return (Place(match.1), match.2)
        }
        if let match = sentence.wholeMatch(
            of: /(?:can you )?search (?:on )?(?:the )?(google|youtube|you tube|internet|web) for (.+)/)
        {
            return (Place(match.1), match.2)
        }
        // The place last: "such nach zügen auf google".
        if let match = sentence.wholeMatch(
            of: /(?:kannst du )?suche? nach (.+) (?:auf|bei|im) (google|youtube|you tube|internet|web|netz)/)
        {
            return (Place(match.2), match.1)
        }
        if let match = sentence.wholeMatch(
            of: /(?:can you )?search for (.+) on (?:the )?(google|youtube|you tube|internet|web)/)
        {
            return (Place(match.2), match.1)
        }
        // As a verb. "Google, what is ..." speaks to somebody else.
        if let match = sentence.wholeMatch(of: /(?:google|googel|googele|googl) (?:nach|for) (.+)/) {
            return (.web, match.1)
        }
        return nil
    }
}
