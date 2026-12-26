import Foundation

/// Finds agents and gives them a clean environment. An app started from Finder knows nothing of the shell's PATH.
struct AgentInstallation: Sendable {
    private let home: URL
    private let folders: [URL]

    /// `folders` replaces the usual install places in tests.
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, folders: [URL]? = nil) {
        self.home = home
        self.folders = folders ?? Self.usualFolders(home: home)
    }

    /// The first usable program with one of these names.
    func find(_ names: [String]) -> URL? {
        for folder in folders {
            for name in names {
                let file = folder.appending(path: name)
                if Self.isTrustworthy(file) { return file }
            }
        }
        return nil
    }

    /// Only what an agent needs to run. Nothing else of Gallium's environment is passed on, above all no keys.
    func environment(for executable: URL) -> [String: String] {
        let user = NSUserName()
        // Agents installed through a package manager look for their runtime in PATH.
        let path = [executable.deletingLastPathComponent()] + folders + Self.systemFolders
        var seen: Set<String> = []
        return [
            "HOME": home.path(percentEncoded: false).trimmingSuffix("/"),
            "PATH": path.map { $0.path(percentEncoded: false).trimmingSuffix("/") }.filter { seen.insert($0).inserted }
                .joined(separator: ":"),
            "USER": user,
            "LOGNAME": user,
            "SHELL": "/bin/zsh",
            "TMPDIR": FileManager.default.temporaryDirectory.path(percentEncoded: false),
            "LANG": "en_US.UTF-8",
            "NO_COLOR": "1",
        ]
    }

    private static let systemFolders = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].map { URL(filePath: $0) }

    private static func usualFolders(home: URL) -> [URL] {
        let inHome = [
            ".local/bin", ".claude/local", ".npm-global/bin", ".bun/bin", ".volta/bin", ".local/share/mise/shims",
            ".asdf/shims", "Library/pnpm",
        ].map { home.appending(path: $0) }
        let shared = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"].map { URL(filePath: $0) }
        let versions = home.appending(path: ".nvm/versions/node")
        let nodes = ((try? FileManager.default.contentsOfDirectory(atPath: versions.path(percentEncoded: false))) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { versions.appending(path: "\($0)/bin") }
        return (inHome + shared + nodes).filter { $0.isFolder }
    }

    /// A program that somebody else could have replaced is not started.
    private static func isTrustworthy(_ file: URL) -> Bool {
        var info = stat()
        let path = file.path(percentEncoded: false)
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(path, X_OK) == 0 else { return false }
        return [0, getuid()].contains(info.st_uid) && info.st_mode & S_IWOTH == 0
    }
}

extension URL {
    fileprivate var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        count > suffix.count && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
