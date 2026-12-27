import Core
import Downloads
import Foundation

/// The files of the model and of the program that runs it. Downloaded on demand, never part of the app.
struct LocalModelFiles: Sendable {
    static let service = "local model"

    static let model = ModelPackage(
        repository: "kareemgameel/Swooplet-Omni-2B", revision: "0f8d064e60c59f5667f71f74227ac145b0d3e4b9",
        files: [
            ModelFile(
                path: "Swooplet-Omni-2B.Q4_K_M.gguf", size: 1_099_635_040,
                sha256: "87e863020ea6678a1ad8ff6458591e38930f008ce353d1fdbed2e1b8b9c2e05b")
        ])

    static let runtime = ModelPackage(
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

    let folder: URL
    let store: ModelStore

    init(folder: URL) {
        self.folder = folder
        store = ModelStore(folder: folder, service: Self.service)
    }

    var weights: URL { store.location(of: Self.model).appending(path: Self.model.files[0].path) }
    var isComplete: Bool { store.isComplete(Self.model) && store.isComplete(Self.runtime) }

    func fetch(progress: @Sendable (Double) -> Void) async throws {
        try await store.fetch([Self.runtime, Self.model], progress: progress)
    }

    func remove() async throws {
        for package in [Self.model, Self.runtime] { try await store.remove(package) }
        try? FileManager.default.removeItem(at: programFolder)
    }

    /// Throws and deletes the weights if they are not what was downloaded. Takes about a second.
    func checkWeights() async throws {
        guard try ModelStore.checksum(of: weights) == Self.model.files[0].sha256 else {
            await store.removeDamaged(in: Self.model)
            throw Problem.unavailable(service: Self.service)
        }
    }

    // MARK: The program

    private var programFolder: URL { folder.appending(path: "llama.cpp-" + Self.runtime.revision) }

    /// The program that runs the model, unpacked and with the right checksums. They are looked at before every start:
    /// this is code, and the folder belongs to the user.
    func program() async throws -> URL {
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
        let archive = store.location(of: Self.runtime).appending(path: Self.runtime.files[0].path)
        guard try ModelStore.checksum(of: archive) == Self.runtime.files[0].sha256 else {
            await store.removeDamaged(in: Self.runtime)
            throw Problem.unavailable(service: Self.service)
        }
        let work = folder.appending(path: "Unpacking-\(UUID().uuidString)")
        let (all, needed) = (work.appending(path: "all"), work.appending(path: "needed"))
        defer { try? files.removeItem(at: work) }
        for folder in [all, needed] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }

        let status = try await Self.run(
            "/usr/bin/tar",
            ["-xzf", archive.path(percentEncoded: false), "-C", all.path(percentEncoded: false)]
                + ["--strip-components", "1"])
        guard status == 0 else { throw Problem.unavailable(service: Self.service) }
        for file in Self.programs {
            // The names in the archive are links to the files with the whole version.
            let source = all.appending(path: file.path).resolvingSymlinksInPath()
            try files.moveItem(at: source, to: needed.appending(path: file.path))
        }
        guard isProgramRight(in: needed) else { throw Problem.unavailable(service: Self.service) }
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
