import Core
import Foundation
import Hearing
import Session

/// The one line that the pill shows.
struct PillStatus: Equatable {
    enum Tone: Equatable {
        /// Nothing is going on; the line invites to type.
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
                if snapshot.pauses.contains(.takeover) {
                    self.init(.ui("status.takeover"), .attention)
                } else if snapshot.pauses.contains(.call) {
                    self.init(ListeningPause.call.text)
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
                self.init(.ui("status.typeOnly"), .invitation)
                return
            }
            switch snapshot.hearing {
            case .preparing(let progress):
                self.init(.ui("status.preparing \(Int((progress * 100).rounded()))"))
            case .noMicrophone: self.init(ListeningPause.noMicrophone.text, .attention)
            case .failed: self.init(.ui("status.cannotHear"), .attention)
            case .off, .starting, .ready:
                if snapshot.pauses.contains(.call) {
                    self.init(ListeningPause.call.text)
                } else {
                    self.init(.ui("status.invitation"), .invitation)
                }
            }
        }
    }
}
