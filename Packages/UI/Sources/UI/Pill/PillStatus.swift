import Core
import Foundation
import Hearing
import Session

/// The one line that the pill shows.
struct PillStatus: Equatable {
    enum Tone: Equatable {
        /// Nothing is going on.
        case invitation
        case normal
        /// What the user is saying right now. The end matters most, so a long one is cut at the start.
        case transcript
        /// Needs a look, but is not a failure.
        case attention
    }

    let text: String
    let tone: Tone

    private init(_ text: LocalizedStringResource, _ tone: Tone = .normal) {
        self.text = text.string
        self.tone = tone
    }

    private init(verbatim text: String, _ tone: Tone) {
        self.text = text
        self.tone = tone
    }

    /// Whether there is something to read below the orb. At rest the orb stands alone.
    /// - Parameters:
    ///   - isOpen: The pointer is over the pill.
    ///   - wasRead: The answer that says how the request ended was closed.
    static func isShown(for snapshot: SessionSnapshot, isOpen: Bool, wasRead: Bool) -> Bool {
        let status = PillStatus(snapshot)
        if status.tone == .transcript || snapshot.confirmation != nil || snapshot.question != nil { return true }
        switch snapshot.state {
        case .thinking, .working, .speaking, .error: return true
        case .listening, .done: return false
        // A call can last for hours, so its line waits for the pointer. A dictation has none: the user knows about it.
        case .paused:
            return snapshot.pauses.contains(.takeover) || snapshot.listeningPause != .dictation && isOpen
        case .idle:
            switch snapshot.outcome {
            case .unconfirmed, .notDone: return !wasRead
            case .answered, .done, .stopped, nil: break
            }
            guard !snapshot.switches.micOff else { return false }
            if let pause = snapshot.listeningPause { return pause != .dictation && isOpen }
            return switch snapshot.hearing {
            case .preparing, .noMicrophone, .failed: true
            case .off, .starting, .ready: false
            }
        }
    }

    init(_ snapshot: SessionSnapshot) {
        if let heard = snapshot.heard, !heard.isEmpty {
            self.init(verbatim: heard, .transcript)
        } else if snapshot.confirmation != nil {
            self.init(.ui("status.confirm"), .attention)
        } else if snapshot.question != nil {
            self.init(.ui("status.question"), .attention)
        } else {
            switch snapshot.state {
            case .idle: self.init(idle: snapshot)
            case .listening: self.init(.ui("status.listening"))
            case .thinking: self.init(.ui("status.thinking"))
            case .working:
                self.init(
                    verbatim: snapshot.step?.statusText ?? LocalizedStringResource.ui("status.working").string,
                    .normal)
            case .speaking: self.init(.ui("status.speaking"))
            case .paused:
                if !snapshot.pauses.contains(.takeover), let pause = snapshot.listeningPause {
                    self.init(pause.text)
                } else {
                    self.init(.ui("status.paused"))
                }
            case .error: self.init(snapshot.problem?.title ?? .ui("problem.unexpected.title"), .attention)
            case .done: self.init(.ui("status.done"))
            }
        }
    }

    private init(idle snapshot: SessionSnapshot) {
        // Honest endings first: nobody may take "I tried" for "it worked".
        switch snapshot.outcome {
        case .unconfirmed: self.init(.ui("status.unconfirmed"), .attention)
        case .notDone: self.init(.ui("status.notDone"), .attention)
        case .stopped: self.init(.ui("status.stopped"))
        case .answered, .done, nil:
            guard !snapshot.switches.micOff else {
                self.init(.ui("status.micOff"), .invitation)
                return
            }
            switch snapshot.hearing {
            case .preparing(let progress):
                self.init(.ui("status.preparing \(Int((progress * 100).rounded()))"))
            case .noMicrophone: self.init(ListeningPause.noMicrophone.text, .attention)
            case .failed: self.init(.ui("status.cannotHear"), .attention)
            case .off, .starting, .ready:
                if let pause = snapshot.listeningPause {
                    self.init(pause.text)
                } else {
                    self.init(.ui("status.invitation"), .invitation)
                }
            }
        }
    }
}

extension SessionSnapshot {
    /// What keeps Gallium from listening by itself.
    var listeningPause: ListeningPause? {
        pauses.contains(.call) ? .call : pauses.contains(.dictation) ? .dictation : nil
    }

    /// Whether Gallium cannot hear or work until something changes. While it is busy with a typed request it can.
    var isUnable: Bool {
        switch state {
        case .listening, .thinking, .working, .speaking, .done: return false
        case .error:
            return switch problem {
            case .invalidKey, .notSignedIn, .usageLimit, .offline, .unavailable, .permissionMissing: true
            // Only this request went wrong; the next one may work.
            case .stuck, .unexpected, nil: false
            }
        case .paused: return listeningPause != nil && !pauses.contains(.takeover)
        case .idle:
            guard confirmation == nil, question == nil, !isMicrophoneOpen else { return false }
            if switches.micOff || listeningPause != nil { return true }
            return switch hearing {
            case .off, .starting, .preparing, .noMicrophone, .failed: true
            case .ready: false
            }
        }
    }
}

/// Tells the user why Gallium does not react, for a few seconds.
enum PillHint: Equatable {
    case microphoneOff, microphoneOn, nothingHeard
    /// The talk key is held with the microphone switched off, but Gallium cannot hear yet, or not at all.
    case gettingReady, cannotHear

    /// What keeps Gallium from hearing. Nil if nothing does.
    init?(missing hearing: HearingStatus) {
        switch hearing {
        case .ready: return nil
        case .off, .starting, .preparing: self = .gettingReady
        case .noMicrophone, .failed: self = .cannotHear
        }
    }

    /// - Parameters:
    ///   - talkKeys: The name of the talk key.
    ///   - needsKey: Gallium listens only while that key is held.
    func text(talkKeys: String, needsKey: Bool) -> String {
        switch self {
        case .microphoneOff: LocalizedStringResource.ui("status.micOff").string
        case .microphoneOn:
            needsKey
                ? LocalizedStringResource.ui("hint.hold \(talkKeys)").string
                : LocalizedStringResource.ui("hint.justSpeak").string
        case .gettingReady: LocalizedStringResource.ui("first.starting").string
        case .cannotHear: LocalizedStringResource.ui("status.cannotHear").string
        case .nothingHeard: LocalizedStringResource.ui("hint.nothingHeard \(talkKeys)").string
        }
    }
}
