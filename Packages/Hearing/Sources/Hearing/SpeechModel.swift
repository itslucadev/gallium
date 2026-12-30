import Core
import Foundation

/// A model that turns speech into text on this Mac: one that Gallium offers, or one the user added.
public struct SpeechModel: Sendable, Equatable, Identifiable {
    /// Kept in the settings, so it never changes.
    public let id: String
    public let name: String
    /// What has to be downloaded, in bytes.
    public let size: Int
    /// How many languages it understands. German and English are always among them. Nil if nobody at Gallium knows.
    public let languages: Int?
    /// Where it came from, if the user added it. Then nobody at Gallium has tried it.
    public let origin: Origin?

    public struct Origin: Sendable, Equatable {
        /// `owner/name` on Hugging Face.
        public let repository: String
        /// As the owner gave it.
        public let license: String?

        public init(repository: String, license: String?) {
            self.repository = repository
            self.license = license
        }
    }

    public init(id: String, name: String, size: Int, languages: Int? = nil, origin: Origin? = nil) {
        self.id = id
        self.name = name
        self.size = size
        self.languages = languages
        self.origin = origin
    }

    /// What it is good and bad at, as measured.
    public var note: LocalizedStringResource {
        origin == nil ? .hearing(String.LocalizationValue("speechModel.note." + id)) : .hearing("speechModel.added")
    }
}

public enum SpeechModelState: Sendable, Equatable {
    case absent
    /// From 0 to 1.
    case downloading(Double)
    /// The files are here and were checked.
    case ready
    /// The files did not arrive.
    case failed(Problem)
    /// The files are here, but it did not start or gave up. It is not used until somebody chooses it again.
    case broken

    /// The files do not fit on the disk.
    public static let diskFull = Problem.unexpected(detail: "disk full")
}

/// Every model with its state, for the settings.
public struct SpeechModelsSnapshot: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let model: SpeechModel
        public var state: SpeechModelState
        public var id: String { model.id }

        public init(_ model: SpeechModel, _ state: SpeechModelState) {
            self.model = model
            self.state = state
        }
    }

    public var entries: [Entry]
    /// The one that is used without a choice and when another one fails. It cannot be deleted.
    public var standard: String
    public var chosen: String
    /// The one that understands speech right now. Differs from the chosen one until that is ready, and if it fails.
    /// Nil until something was loaded.
    public var inUse: String?

    public init(entries: [Entry], standard: String, chosen: String? = nil, inUse: String? = nil) {
        self.entries = entries
        self.standard = standard
        self.chosen = chosen ?? standard
        self.inUse = inUse
    }

    public subscript(_ id: String) -> Entry? { entries.first { $0.id == id } }

    public func canDelete(_ id: String) -> Bool { ![standard, chosen, inUse].contains(id) }
}

/// Keeps the speech models and decides which one is in use.
public protocol SpeechModelControl: Sendable {
    /// The current snapshot first, then every change. Each caller gets its own stream.
    func snapshots() async -> AsyncStream<SpeechModelsSnapshot>
    /// Chooses a model, also once more after it failed. It is downloaded if it is missing, and until it is ready the
    /// one in use goes on. Nil or an unknown name is the standard.
    func use(_ id: String?) async
    /// Reads what lies at an address of Hugging Face, without downloading a model. Throws a `SpeechModelRefusal`.
    func look(at address: String) async throws -> SpeechModelOffer
    /// Puts a model that was just offered on the list and returns its `id`. `use` downloads it.
    func add(_ variant: SpeechModelOffer.Variant, of offer: SpeechModelOffer) async throws -> String
    /// Ends the download or deletes the files. Does nothing for the standard and the one in use. One that the user added
    /// leaves the list.
    func delete(_ id: String) async
    /// Ends everything it started. What has arrived of a download stays for the next start.
    func stop() async
}
