import CryptoKit
import Foundation

/// A file as it must be after the download.
public struct ModelFile: Sendable, Equatable, Codable {
    /// In hexadecimal digits.
    public enum Checksum: Sendable, Equatable, Codable {
        case sha256(String)
        /// How git names a file. Hugging Face gives nothing else for small ones.
        case gitBlob(String)

        var digits: String {
            switch self {
            case .sha256(let digits), .gitBlob(let digits): digits
            }
        }

        /// It becomes the name of a file, so it must be nothing else than a checksum.
        var isPlausible: Bool {
            let count = if case .sha256 = self { 64 } else { 40 }
            return digits.count == count && digits.allSatisfy { "0123456789abcdef".contains($0) }
        }
    }

    public let path: String
    public let size: Int
    public let checksum: Checksum

    public init(path: String, size: Int, checksum: Checksum) {
        self.path = path
        self.size = size
        self.checksum = checksum
    }

    public init(path: String, size: Int, sha256: String) {
        self.init(path: path, size: size, checksum: .sha256(sha256))
    }

    /// Reads the whole file.
    public func isRight(at url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        func digest(_ hash: some HashFunction) throws -> String {
            var hash = hash
            while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty { hash.update(data: data) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        switch checksum {
        case .sha256(let digits): return try digest(SHA256()) == digits
        case .gitBlob(let digits):
            var hash = Insecure.SHA1()
            hash.update(data: Data("blob \(size)\0".utf8))
            return try digest(hash) == digits
        }
    }

    /// Whether a path from outside stays inside the folder it is put in.
    static func isSafe(_ path: String) -> Bool {
        // The disk sees bytes. For Swift a slash with an accent is another character and would hide the end of "..".
        let bytes = path.utf8
        let parts = bytes.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        return bytes.count <= 500
            && bytes.allSatisfy { $0 >= 32 && $0 != 127 && $0 != UInt8(ascii: "\\") && $0 != UInt8(ascii: ":") }
            && parts.allSatisfy { !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) }
    }

    /// Up to a terabyte. Many of them can still be added up.
    static let sizes = 0...(1 << 40)

    static func isCommit(_ text: String) -> Bool { Checksum.gitBlob(text).isPlausible }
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
    /// Where it lies in the model folder.
    public let folder: String

    /// - Parameter folder: Only for what the user added. Otherwise named after the repository.
    public init(
        from source: Source = .huggingFace, repository: String, revision: String, files: [ModelFile],
        folder: String? = nil
    ) {
        self.source = source
        self.repository = repository
        self.revision = revision
        self.files = files
        self.folder = folder ?? repository.replacing("/", with: "--")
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
}
