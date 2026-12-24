import Foundation
import Hearing

/// Which sentences are still to be read. `read` counts those that were good enough.
struct EnrollmentPlan {
    struct Sentence: Equatable {
        let text: String
        let language: Locale.Language
    }

    private(set) var sentences: [Sentence]
    /// Once only, so that one language is always read to the end.
    private(set) var canSkip = true

    init(first: Locale.Language) {
        sentences = EnrollmentSentences.languages(first: first).flatMap { language in
            EnrollmentSentences.all(in: language).map { Sentence(text: $0, language: language) }
        }
    }

    /// Leaves out the rest of the language, if it is the one that is being read. What was read of it stays.
    mutating func skip(_ language: Locale.Language, read: Int) -> Bool {
        guard canSkip, read < sentences.count, sentences[read].language == language else { return false }
        sentences = sentences[..<read] + Array(sentences[read...].drop { $0.language == language })
        canSkip = false
        return true
    }
}
