import Core
import Downloads
import Foundation

/// llama.cpp, which runs models in a process of its own. Downloaded on demand, never part of the app, and shared by all
/// models in the same folder.
public struct LlamaProgram: Sendable {
    public static let package = ModelPackage(
        from: .gitHubRelease, repository: "ggml-org/llama.cpp", revision: "b13368",
        files: [
            ModelFile(
                path: "llama-b13368-bin-macos-arm64.tar.gz", size: 17_629_551,
                sha256: "615d610946ca893197d29d6fe4fced29db4a65aafc06c6883617902cdf8b066c")
        ])

    static let server = "llama-server"

    /// All that is needed from the archive, by the name it is loaded by.
    static let programs = [
        ModelFile(
            path: server, size: 49_984,
            sha256: "b98ac18a32c1f421253cdf26b304884469a9f40f585d1bab8579544ca3a3108f"),
        ModelFile(
            path: "libllama-server-impl.dylib", size: 9_939_960,
            sha256: "50d6e823b7ae097e5450af56492e4acd3b1d2d20587f46446c6e16138c1828fe"),
        ModelFile(
            path: "libllama-common.1.dylib", size: 8_525_112,
            sha256: "bd9ecca8fa3424c5647d88268cb61c9bcb4fc08c27a151db32021bd867e404d2"),
        ModelFile(
            path: "libmtmd.1.dylib", size: 2_660_480,
            sha256: "52736e36dab47c4607a61b21b19f6988e41228c4491f6f995d4c968b1269caac"),
        ModelFile(
            path: "libllama.1.dylib", size: 4_389_840,
            sha256: "0c655b4411957e794542ff92b580046b1a4f5b2882341e685faf1cd6f51b8593"),
        ModelFile(
            path: "libggml.1.dylib", size: 60_016,
            sha256: "ebac3289a44b9b2cb882515a84145490b7b6457c1a668bdaaae4a5d7621faf3a"),
        ModelFile(
            path: "libggml-cpu.1.dylib", size: 994_192,
            sha256: "0259378bd71db757e0bbfdeb77f001c4c223ab7a4d1e9ad452fef159acd31425"),
        ModelFile(
            path: "libggml-blas.1.dylib", size: 58_776,
            sha256: "9efcc513016dfb65996c12e273a3b1b601b1de63d9bfe42f882c24a605efbeca"),
        ModelFile(
            path: "libggml-metal.1.dylib", size: 6_812_216,
            sha256: "e2e64c1d09a40fdfaf1eec0f8dc48204baeb338aff1c53c3de227e9dd6605562"),
        ModelFile(
            path: "libggml-rpc.1.dylib", size: 268_176,
            sha256: "36e2ea47816ee35d75dd6c0b0833f9cfac814a4570c9876ff4bef3140a744a0e"),
        ModelFile(
            path: "libggml-base.1.dylib", size: 808_296,
            sha256: "fc190dcb463397b2c4625e10d85c11bfe17a62a628101861bb4bf96e2a5ee095"),
    ]

    /// One after the other, because several models may want it at the same time.
    private static let turns = Turns()

    private let folder: URL
    /// How the model that needs it is called in a `Problem`.
    private let service: String
    private let store: ModelStore

    public init(folder: URL, service: String) {
        self.folder = folder
        self.service = service
        store = ModelStore(folder: folder, service: service)
    }

    public var isComplete: Bool { store.isComplete(Self.package) }

    /// Only when the model that needs it is in the folder, because `removeIfUnused` looks for that.
    public func fetch() async throws {
        try await Self.turns.take { try await store.fetch([Self.package]) { _ in } }
    }

    /// Deletes it unless a model that needs it is still in the folder.
    public func removeIfUnused() async throws {
        try await Self.turns.take {
            guard !isUsed else { return }
            try await store.remove(Self.package)
            try? FileManager.default.removeItem(at: programFolder)
        }
    }

    private var isUsed: Bool {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL { if file.pathExtension == "gguf" { return true } }
        return false
    }

    // MARK: The program

    private var programFolder: URL { folder.appending(path: "llama.cpp-" + Self.package.revision) }

    /// The program, unpacked and with the right checksums. They are looked at before every start:
    /// this is code, and the folder belongs to the user.
    public func program() async throws -> URL { try await Self.turns.take { try await prepared() } }

    private func prepared() async throws -> URL {
        let server = programFolder.appending(path: Self.server)
        if isProgramRight(in: programFolder) { return server }
        try await unpack()
        return server
    }

    private func isProgramRight(in folder: URL) -> Bool {
        Self.programs.allSatisfy { (try? ModelStore.checksum(of: folder.appending(path: $0.path))) == $0.sha256 }
            && (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count)
                == Self.programs.count
    }

    /// The folder appears at its place only when everything in it was right, with nothing but the needed files.
    private func unpack() async throws {
        let files = FileManager.default
        let archive = store.location(of: Self.package).appending(path: Self.package.files[0].path)
        guard try ModelStore.checksum(of: archive) == Self.package.files[0].sha256 else {
            await store.removeDamaged(in: Self.package)
            throw Problem.unavailable(service: service)
        }
        let work = folder.appending(path: "Unpacking-\(UUID().uuidString)")
        let (all, needed) = (work.appending(path: "all"), work.appending(path: "needed"))
        defer { try? files.removeItem(at: work) }
        for folder in [all, needed] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }

        let status = try await Self.run(
            "/usr/bin/tar",
            ["-xzf", archive.path(percentEncoded: false), "-C", all.path(percentEncoded: false)]
                + ["--strip-components", "1"])
        guard status == 0 else { throw Problem.unavailable(service: service) }
        for file in Self.programs {
            // The names in the archive are links to the files with the whole version.
            let source = all.appending(path: file.path).resolvingSymlinksInPath()
            try files.moveItem(at: source, to: needed.appending(path: file.path))
        }
        guard isProgramRight(in: needed) else { throw Problem.unavailable(service: service) }
        try? files.removeItem(at: programFolder)
        try files.moveItem(at: needed, to: programFolder)
    }

    private static func run(_ program: String, _ arguments: [String]) async throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.environment = [:]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

/// Lets one piece of work begin only when the one before it is over.
private actor Turns {
    private var last: Task<Void, Never>?

    func take<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let before = last
        let mine = Task {
            await before?.value
            try Task.checkCancellation()
            return try await work()
        }
        last = Task { _ = await mine.result }
        return try await withTaskCancellationHandler {
            try await mine.value
        } onCancel: {
            mine.cancel()
        }
    }
}
