import Core
import Foundation

/// A repository at one fixed commit.
public struct RemoteRepository: Sendable {
    /// `owner/name`, as it is called now.
    public let repository: String
    public let commit: String
    /// As the owner gave it, for example `apache-2.0`.
    public let license: String?
    /// Those that can be downloaded and checked, with safe paths.
    public let files: [ModelFile]

    public init(repository: String, commit: String, license: String?, files: [ModelFile]) {
        self.repository = repository
        self.commit = commit
        self.license = license
        self.files = files
    }
}

/// Reads what a repository holds. Without an account, so nothing protected can be used. Sends nothing but the address.
public struct HuggingFace: Sendable {
    public enum Refusal: Error, Equatable {
        /// It does not exist, or only its owner may see it: Hugging Face does not tell the difference.
        case notFound
        /// One has to sign in and accept something first.
        case needsSignIn
    }

    /// Far more than any list of files.
    private static let longestAnswer = 20 << 20

    private let transport: any ModelTransport

    public init() { self.init(transport: HTTPModelTransport()) }

    init(transport: any ModelTransport) { self.transport = transport }

    /// Throws a `Refusal` or a `Problem`.
    public func repository(at address: ModelAddress) async throws -> RemoteRepository {
        let revision = address.revision.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "main"
        let url = URL(
            string: "https://huggingface.co/api/models/\(address.repository)/revision/\(revision)?blobs=true")!
        let data: Data
        do {
            data = try await read(url, atMost: Self.longestAnswer)
        } catch let error as HTTPStatus {
            throw [401, 403, 404].contains(error.code) ? Refusal.notFound : Self.unavailable
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), ModelFile.isCommit(answer.sha),
            (try? ModelAddress(answer.id))?.repository == answer.id
        else { throw Self.unavailable }
        guard !answer.isGated else { throw Refusal.needsSignIn }
        return RemoteRepository(
            repository: answer.id, commit: answer.sha, license: answer.license, files: Self.files(answer.siblings))
    }

    /// The beginning of a file, to see what it is before the rest is downloaded.
    public func beginning(of file: ModelFile, in repository: RemoteRepository, bytes: Int) async throws -> Data {
        let package = ModelPackage(
            repository: repository.repository, revision: repository.commit, files: [file])
        do {
            return try await read(package.url(of: file), upTo: bytes)
        } catch is HTTPStatus {
            throw Self.unavailable
        }
    }

    private static let unavailable = Problem.unavailable(service: "Hugging Face")

    private func read(_ url: URL, atMost limit: Int) async throws -> Data {
        let data = try await read(url, upTo: limit + 1)
        guard data.count <= limit else { throw Self.unavailable }
        return data
    }

    private func read(_ url: URL, upTo count: Int) async throws -> Data {
        var data = Data()
        let response = try await transport.open(url, from: 0)
        defer { response.cancel() }
        for try await chunk in response.chunks {
            data.append(chunk)
            if data.count >= count { break }
        }
        try Task.checkCancellation()
        return data.prefix(count)
    }

    /// On most Macs `a` and `A` are the same file, so of two such names neither can be trusted.
    private static func files(_ all: [Answer.File]) -> [ModelFile] {
        let files = all.compactMap(\.file)
        let names = Dictionary(grouping: files) { $0.path.lowercased() }
        return files.filter { names[$0.path.lowercased()]?.count == 1 }
    }
}

/// What the Hub answers. Only what is needed; everything else may change.
private struct Answer: Decodable {
    struct File: Decodable {
        struct Large: Decodable { let sha256: String }

        let rfilename: String
        let size: Int?
        let blobId: String?
        let lfs: Large?

        var file: ModelFile? {
            guard let size, ModelFile.isSafe(rfilename), ModelFile.sizes.contains(size) else { return nil }
            let checksum = lfs.map { ModelFile.Checksum.sha256($0.sha256) } ?? blobId.map { .gitBlob($0) }
            guard let checksum, checksum.isPlausible else { return nil }
            return ModelFile(path: rfilename, size: size, checksum: checksum)
        }
    }

    /// One license or several.
    private struct Card: Decodable {
        let license: String?

        enum CodingKeys: CodingKey { case license }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            license =
                (try? values.decode(String.self, forKey: .license))
                ?? (try? values.decode([String].self, forKey: .license))?.joined(separator: ", ")
        }
    }

    let id: String
    let sha: String
    let siblings: [File]
    let isGated: Bool
    let license: String?

    enum CodingKeys: CodingKey { case id, sha, siblings, gated, cardData }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        sha = try values.decode(String.self, forKey: .sha)
        siblings = try values.decode([File].self, forKey: .siblings)
        // False, or how one gets access: "auto" or "manual".
        isGated = values.contains(.gated) && (try? values.decode(Bool.self, forKey: .gated)) != false
        license = (try? values.decode(Card.self, forKey: .cardData))?.license
    }
}
