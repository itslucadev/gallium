import Foundation

/// The temporary folder of one agent process, readable by the user only. It goes away with the process.
struct AgentFolder: Sendable {
    private static let prefix = "gallium-agent-"

    let root: URL
    /// Empty; the agent starts here.
    var work: URL { root.appending(path: "work") }

    init(in parent: URL = FileManager.default.temporaryDirectory) throws {
        // Agents report resolved paths, and those are compared with this one.
        let parent = parent.resolvingSymlinksInPath().path(percentEncoded: false)
        let real = realpath(parent, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        }
        root = URL(filePath: real ?? parent, directoryHint: .isDirectory)
            .appending(path: "\(Self.prefix)\(getpid())-\(UUID().uuidString.prefix(8))")
        let ownerOnly: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: ownerOnly)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: ownerOnly)
    }

    /// Writes a file only the user can read, for example the agent's configuration.
    func write(_ content: String, to path: String) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard
            FileManager.default.createFile(
                atPath: file.path(percentEncoded: false), contents: Data(content.utf8),
                attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
    }

    func path(_ path: String) -> String { root.appending(path: path).path(percentEncoded: false) }

    func remove() { try? FileManager.default.removeItem(at: root) }

    /// Removes what an earlier Gallium left behind when it crashed.
    static func removeLeftovers(in parent: URL = FileManager.default.temporaryDirectory) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? []
        for name in names where name.hasPrefix(prefix) {
            guard let owner = name.dropFirst(prefix.count).split(separator: "-").first.flatMap({ pid_t($0) }),
                kill(owner, 0) != 0, errno == ESRCH
            else { continue }
            try? FileManager.default.removeItem(at: parent.appending(path: name))
        }
    }
}
