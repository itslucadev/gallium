import Core
import Foundation

/// What was found at an address and can run on this Mac.
public struct SpeechModelOffer: Sendable, Equatable {
    /// One of several models in a repository, often the same one in another precision.
    public struct Variant: Sendable, Equatable, Identifiable, Hashable {
        public let id: String
        public let name: String
        /// What still has to be downloaded for it, in bytes.
        public let size: Int

        public init(id: String, name: String, size: Int) {
            self.id = id
            self.name = name
            self.size = size
        }
    }

    /// `owner/name` on Hugging Face.
    public let repository: String
    /// It stays at this one, whatever the owner changes later.
    public let commit: String
    public let license: String?
    /// The runtime, for people who know it.
    public let format: String
    /// Never empty. The first one is the suggestion.
    public let variants: [Variant]
    /// On the disk, in bytes.
    public let freeSpace: Int?

    public init(
        repository: String, commit: String, license: String?, format: String, variants: [Variant], freeSpace: Int?
    ) {
        self.repository = repository
        self.commit = commit
        self.license = license
        self.format = format
        self.variants = variants
        self.freeSpace = freeSpace
    }

    public func fits(_ variant: Variant) -> Bool { freeSpace.map { variant.size < $0 } ?? true }
}

/// Why nothing at an address can be used.
public enum SpeechModelRefusal: Error, Sendable, Equatable {
    case notAnAddress
    case notHuggingFace
    /// Missing, or private.
    case notFound
    case needsSignIn
    /// `found` names the format, nil if it is unknown.
    case unsupported(found: String?, supported: [String])
    case problem(Problem)

    /// Nil for a problem, which the interface explains itself.
    public var message: LocalizedStringResource? {
        switch self {
        case .notAnAddress: .hearing("speechModel.refusal.notAnAddress")
        case .notHuggingFace: .hearing("speechModel.refusal.notHuggingFace")
        case .notFound: .hearing("speechModel.refusal.notFound")
        case .needsSignIn: .hearing("speechModel.refusal.needsSignIn")
        case .unsupported(let found?, let supported):
            .hearing("speechModel.refusal.unsupported \(found) \(supported.joined(separator: ", "))")
        case .unsupported(nil, let supported):
            .hearing("speechModel.refusal.unknown \(supported.joined(separator: ", "))")
        case .problem: nil
        }
    }
}
