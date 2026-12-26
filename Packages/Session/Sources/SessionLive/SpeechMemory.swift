import Foundation

/// Speech that was not taken, kept for a moment. Printing it never shows a word.
struct KeptSpeech: Sendable {
    let id = UUID()
    let text: String
    let language: Locale.Language?
    /// When the last word ended.
    let saidAt: ContinuousClock.Instant
    /// Whether it counts for or against the voiceprint, see `SpeechFeedback.wasMeant`.
    var wasVoiceUnsure: Bool?
}

/// The words of at most two pieces of speech: the last one, to notice that it is said again, and the one a card asks
/// about. In memory only, and gone a fixed time after they were said, whatever happens.
struct SpeechMemory: Sendable {
    private let lasts: Duration
    private var last: KeptSpeech?
    private var offered: KeptSpeech?

    init(lasts: Duration) { self.lasts = lasts }

    var isEmpty: Bool { last == nil && offered == nil }
    /// When `forgetOld` has something to do next.
    var nextExpiry: ContinuousClock.Instant? {
        [last, offered].compactMap { $0.map(expiry) }.min()
    }

    func expiry(of speech: KeptSpeech) -> ContinuousClock.Instant { speech.saidAt + lasts }

    /// Keeps it in place of the last one.
    /// - Returns: Whether that one said nearly the same.
    mutating func add(_ speech: KeptSpeech, at now: ContinuousClock.Instant) -> Bool {
        forgetOld(at: now)
        let isRepeated = last.map { SpokenWords.isNearlySame($0.text, speech.text) } ?? false
        last = expiry(of: speech) > now ? speech : nil
        return isRepeated
    }

    /// A card asks about the last speech. What is said meanwhile does not take its place.
    mutating func offerLast() {
        offered = last
        last = nil
    }

    /// Gives the offered speech away, once.
    mutating func claim(_ id: UUID, at now: ContinuousClock.Instant) -> KeptSpeech? {
        forgetOld(at: now)
        guard let offered, offered.id == id else { return nil }
        self.offered = nil
        return offered
    }

    mutating func withdrawOffer() { offered = nil }

    mutating func forgetOld(at now: ContinuousClock.Instant) {
        if let last, expiry(of: last) <= now { self.last = nil }
        if let offered, expiry(of: offered) <= now { self.offered = nil }
    }

    mutating func forgetEverything() { (last, offered) = (nil, nil) }
}

extension KeptSpeech: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "KeptSpeech" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension SpeechMemory: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "SpeechMemory" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
