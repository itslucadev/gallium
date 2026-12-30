import Foundation
import Hearing

/// Follows a sentence while it is read aloud, so that the user sees that it is heard.
actor SentenceFollower {
    private let sentence: String
    private let recognizer: any SpeechRecognizer
    private let rules: HearingRules
    private let events: AsyncThrowingStream<EnrollmentEvent, any Error>.Continuation
    private let id = UUID()

    private var audio: [Float] = []
    private var hasSpeech = false
    private var lastAsked = 0
    private var recognition: Task<Void, Never>?
    private var shown = (isSpeaking: false, words: 0)
    private var isOver = false

    init(
        _ sentence: String, recognizer: any SpeechRecognizer, rules: HearingRules,
        _ events: AsyncThrowingStream<EnrollmentEvent, any Error>.Continuation
    ) {
        self.sentence = sentence
        self.recognizer = recognizer
        self.rules = rules
        self.events = events
    }

    func add(_ block: HeardBlock) {
        guard !isOver else { return }
        let isSpeaking = block.speechProbability >= rules.speechOn
        hasSpeech = hasSpeech || isSpeaking
        audio += block.audio
        guard hasSpeech else {
            audio = Array(audio.suffix(rules.keptBeforeSpeech))
            return
        }
        show(isSpeaking: isSpeaking, words: shown.words)
        guard recognition == nil, audio.count - lastAsked >= rules.wordsEvery else { return }
        lastAsked = audio.count
        recognition = Task { [recognizer, audio, id] in
            // Without the words there is still the rest of the feedback.
            let text = try? await recognizer.text(of: audio, speech: id)
            understood(text ?? "")
        }
    }

    nonisolated func stop() { Task { await end() } }

    private func end() {
        isOver = true
        recognition?.cancel()
    }

    private func understood(_ text: String) {
        recognition = nil
        // A later recognition may understand less; the words do not go back.
        show(isSpeaking: shown.isSpeaking, words: max(shown.words, Self.wordsRead(of: sentence, in: text)))
    }

    private func show(isSpeaking: Bool, words: Int) {
        guard !isOver, shown != (isSpeaking, words) else { return }
        shown = (isSpeaking, words)
        events.yield(.hearing(isSpeaking: isSpeaking, words: words))
    }

    /// How far into the sentence the text got. Words that were misunderstood on the way are passed over.
    static func wordsRead(of sentence: String, in text: String) -> Int {
        let wanted = EnrollmentSentences.words(in: sentence).map(plain)
        var next = 0
        for heard in text.split(whereSeparator: \.isWhitespace).map({ plain(String($0)) }) where !heard.isEmpty {
            let near = wanted[next...].prefix(4)
            if let match = near.firstIndex(where: { isSame($0, heard) }) { next = match + 1 }
        }
        return next
    }

    private static func plain(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter {
            $0.isLetter || $0.isNumber
        }
    }

    /// Longer words may end differently.
    private static func isSame(_ wanted: String, _ heard: String) -> Bool {
        wanted == heard || wanted.count >= 5 && wanted.commonPrefix(with: heard).count >= wanted.count - 2
    }
}
