import Foundation

/// A file as it must be after the download.
public struct ModelFile: Sendable, Equatable {
    public let path: String
    public let size: Int
    public let sha256: String

    public init(path: String, size: Int, sha256: String) {
        self.path = path
        self.size = size
        self.sha256 = sha256
    }
}

/// The files of one model at one fixed revision. Nothing else is ever downloaded.
public struct ModelPackage: Sendable {
    public enum Source: Sendable {
        case huggingFace
        /// Files of a release; the revision is its tag.
        case gitHubRelease
    }

    public let source: Source
    public let repository: String
    public let revision: String
    public let files: [ModelFile]

    public init(from source: Source = .huggingFace, repository: String, revision: String, files: [ModelFile]) {
        self.source = source
        self.repository = repository
        self.revision = revision
        self.files = files
    }

    public func url(of file: ModelFile) -> URL {
        switch source {
        case .huggingFace:
            URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)")!.appending(path: file.path)
        case .gitHubRelease:
            URL(string: "https://github.com/\(repository)/releases/download/\(revision)")!.appending(path: file.path)
        }
    }

    public var size: Int { files.reduce(0) { $0 + $1.size } }

    /// Where it lies in the model folder.
    public var folder: String { repository.replacing("/", with: "--") }
}
