import Core
import CryptoKit
import Foundation

/// The model files on disk. A file appears at its place only after its checksum was right, so what is there is good.
public actor ModelStore {
    /// How the models are called in a `Problem`.
    private let service: String

    private let folder: URL
    private let transport: any ModelTransport

    public init(folder: URL, service: String) {
        self.init(folder: folder, service: service, transport: HTTPModelTransport())
    }

    init(folder: URL, service: String, transport: any ModelTransport) {
        self.folder = folder
        self.service = service
        self.transport = transport
    }

    public nonisolated func location(of package: ModelPackage) -> URL { folder.appending(path: package.folder) }

    public nonisolated func isComplete(_ package: ModelPackage) -> Bool { missing(in: package).isEmpty }

    /// Downloads what is missing. An interrupted download goes on where it stopped, also after a restart.
    public func fetch(_ packages: [ModelPackage], progress: @Sendable (Double) -> Void) async throws {
        let missing = packages.flatMap { package in self.missing(in: package).map { (package, $0) } }
        guard !missing.isEmpty else { return }
        var done = packages.flatMap(\.files).reduce(0) { $0 + $1.size } - missing.reduce(0) { $0 + $1.1.size }
        let total = done + missing.reduce(0) { $0 + $1.1.size }
        do {
            try prepareFolder(for: missing.reduce(0) { $0 + $1.1.size - partialSize(of: $1.1) })
            for (package, file) in missing {
                try await fetch(file, of: package) { progress(Double(done + $0) / Double(total)) }
                done += file.size
            }
        } catch let error as CocoaError {
            throw Self.problem(error)
        } catch is HTTPStatus {
            throw Problem.unavailable(service: missing.first?.0.source == .gitHubRelease ? "GitHub" : "Hugging Face")
        }
    }

    /// The same files with the SHA-256 of what lies here now. For those that came with a weaker checksum, right after
    /// their download.
    public func sealed(_ package: ModelPackage) throws -> [ModelFile] {
        try package.files.map { file in
            if case .sha256 = file.checksum { return file }
            let url = location(of: package).appending(path: file.path)
            return ModelFile(path: file.path, size: file.size, sha256: try Self.checksum(of: url))
        }
    }

    /// What can still be downloaded, in bytes.
    public nonisolated var freeSpace: Int? {
        // The folder may not be there yet, but its volume is.
        let place = FileManager.default.fileExists(atPath: folder.path) ? folder : URL.homeDirectory
        let values = try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map(Int.init)
    }

    /// Reads every file again and deletes the damaged ones. For models that do not load although they are complete.
    public func removeDamaged(in package: ModelPackage) {
        for file in package.files where !missing(in: package).contains(file) {
            let url = location(of: package).appending(path: file.path)
            if (try? file.isRight(at: url)) != true { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// Deletes the files of a package, also those that did not arrive completely.
    public func remove(_ package: ModelPackage) throws {
        for url in [location(of: package)] + package.files.map(partial) {
            do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
        }
    }

    // MARK: One file

    private func fetch(_ file: ModelFile, of package: ModelPackage, progress: (Int) -> Void) async throws {
        let partial = partial(of: file)
        try await download(package.url(of: file), to: partial, size: file.size, progress: progress)
        if try !file.isRight(at: partial) {
            // The rest did not fit to the beginning. Once more from the start, then it is the server's fault.
            try FileManager.default.removeItem(at: partial)
            try await download(package.url(of: file), to: partial, size: file.size, progress: progress)
            guard try file.isRight(at: partial) else {
                try FileManager.default.removeItem(at: partial)
                throw Problem.unavailable(service: service)
            }
        }
        let target = location(of: package).appending(path: file.path)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: partial, to: target)
    }

    private func download(_ url: URL, to partial: URL, size: Int, progress: (Int) -> Void) async throws {
        var offset = Self.size(of: partial) ?? 0
        if offset == size { return }
        if offset > size {
            try FileManager.default.removeItem(at: partial)
            offset = 0
        }
        let response = try await transport.open(url, from: offset)
        if !FileManager.default.fileExists(atPath: partial.path) { try Data().write(to: partial) }
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        if !response.continuesAtOffset { offset = 0 }
        try handle.truncate(atOffset: UInt64(offset))
        try handle.seekToEnd()
        progress(offset)
        for try await chunk in response.chunks {
            try handle.write(contentsOf: chunk)
            offset += chunk.count
            guard offset <= size else { break }
            progress(offset)
        }
        try Task.checkCancellation()
        // What did arrive is kept for the next attempt.
        guard offset >= size else { throw Problem.unavailable(service: HTTPModelTransport.service(of: url)) }
    }

    // MARK: Files

    private nonisolated func missing(in package: ModelPackage) -> [ModelFile] {
        package.files.filter { Self.size(of: location(of: package).appending(path: $0.path)) != $0.size }
    }

    private var partials: URL { folder.appending(path: "Partial") }
    private func partial(of file: ModelFile) -> URL { partials.appending(path: file.checksum.digits) }
    private func partialSize(of file: ModelFile) -> Int { Self.size(of: partial(of: file)) ?? 0 }

    private func prepareFolder(for bytes: Int) throws {
        try FileManager.default.createDirectory(at: partials, withIntermediateDirectories: true)
        // Backups do not need what can be downloaded again.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free < Int64(bytes) { throw CocoaError(.fileWriteOutOfSpace) }
    }

    private static func size(of file: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? Int
    }

    /// The SHA-256 of a file, in hexadecimal digits.
    public static func checksum(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The detail of the `Problem` when the files do not fit on the disk.
    public static let diskFull = "disk full"

    private static func problem(_ error: CocoaError) -> Problem {
        .unexpected(detail: error.code == .fileWriteOutOfSpace ? diskFull : "model folder, \(error.code.rawValue)")
    }
}
