import CryptoKit
import Foundation

/// A model the user added by its address, at the commit it had then. Nobody at Gallium has tried it.
public struct AddedModel: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// Which runtime it needs. Whoever keeps the list knows the names.
    public let format: String
    public let license: String?
    public let repository: String
    public let commit: String
    public var files: [ModelFile]
    /// It was loaded once and did what it should.
    public var isTried = false

    /// - Parameter variant: Which one of the models in the repository, for example the name of a file.
    public init(
        from remote: RemoteRepository, variant: String, name: String, format: String, files: [ModelFile]
    ) {
        id = "\(remote.repository)@\(remote.commit.prefix(8))/\(variant)"
        self.name = name
        self.format = format
        license = remote.license
        repository = remote.repository
        commit = remote.commit
        self.files = files
    }

    public var package: ModelPackage {
        // A folder of its own, also if Gallium offers a model from the same repository.
        let place = SHA256.hash(data: Data(id.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return ModelPackage(
            repository: repository, revision: commit, files: files,
            folder: "Added/\(repository.replacing("/", with: "--"))-\(place)")
    }

    /// The list lies in a folder of the user, so it is not trusted more than an answer from the network.
    fileprivate var isSafe: Bool {
        (try? ModelAddress(repository))?.repository == repository && ModelFile.isCommit(commit) && !files.isEmpty
            && files.allSatisfy {
                ModelFile.isSafe($0.path) && ModelFile.sizes.contains($0.size) && $0.checksum.isPlausible
            }
    }
}

/// The list of added models, in a file next to them.
public struct AddedModels: Sendable {
    private let file: URL

    /// - Parameter name: One list for each kind of model.
    public init(folder: URL, name: String) { file = folder.appending(path: name + ".json") }

    /// What is damaged or not safe is left out.
    public func load() -> [AddedModel] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return ((try? JSONDecoder().decode([Entry].self, from: data)) ?? []).compactMap(\.model).filter(\.isSafe)
    }

    /// One that cannot be read does not take the others with it.
    private struct Entry: Decodable {
        let model: AddedModel?
        init(from decoder: any Decoder) { model = try? AddedModel(from: decoder) }
    }

    public func save(_ models: [AddedModel]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(models).write(to: file, options: .atomic)
    }
}
