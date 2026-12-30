import Foundation

/// What somebody typed or pasted to name a model on Hugging Face: the page of a repository, a folder or a file in it, or
/// only `owner/name`.
public struct ModelAddress: Sendable, Equatable {
    public enum Refusal: Error, Equatable {
        case notAnAddress
        /// Another website, or not over HTTPS.
        case notHuggingFace
    }

    public let repository: String
    /// A branch, a tag or a commit.
    public let revision: String
    /// The folder or file that was meant, if it was not the whole repository.
    public let path: String?

    private static let hosts: Set = ["huggingface.co", "www.huggingface.co", "hf.co"]
    /// Parts of the website that look like an owner.
    private static let noOwners: Set = [
        "api", "blog", "chat", "collections", "datasets", "docs", "join", "learn", "login", "models", "new", "papers",
        "pricing", "settings", "spaces", "tasks",
    ]

    public init(_ text: String) throws(Refusal) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [String]
        if let address = Self.withScheme(text) {
            guard let url = URLComponents(string: address), let host = url.host?.lowercased() else {
                throw .notAnAddress
            }
            guard url.scheme?.lowercased() == "https", Self.hosts.contains(host), url.port == nil, url.user == nil,
                url.password == nil
            else { throw .notHuggingFace }
            // Split before decoding: a slash inside a name stays there and is refused below.
            parts = url.percentEncodedPath.split(separator: "/").map { $0.removingPercentEncoding ?? "" }
        } else {
            parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { throw .notAnAddress }
        }
        guard parts.count >= 2, !Self.noOwners.contains(parts[0]), parts[..<2].allSatisfy(Self.isName) else {
            throw .notAnAddress
        }
        repository = parts[0] + "/" + parts[1]
        guard parts.count >= 4, ["tree", "blob", "resolve", "raw"].contains(parts[2]) else {
            (revision, path) = ("main", nil)
            return
        }
        revision = parts[3]
        let rest = parts[4...].joined(separator: "/")
        path = rest.isEmpty ? nil : rest
        guard Self.isRevision(revision), path.map(ModelFile.isSafe) ?? true else { throw .notAnAddress }
    }

    /// Nil if it is no web address at all.
    private static func withScheme(_ text: String) -> String? {
        if text.contains("://") { return text }
        return hosts.contains { text.lowercased().hasPrefix($0 + "/") } ? "https://" + text : nil
    }

    /// The names Hugging Face allows. None of them can lead out of a folder.
    static func isName(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._\-]{0,95}/) != nil }

    static func isRevision(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._\-\/]{0,199}/) != nil && !text.contains("..")
    }
}
