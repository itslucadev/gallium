import Foundation
import Models

/// The address of an OpenAI-compatible service, up to and including its version, for example `…/v1`.
public struct APIAddress: Sendable, Equatable {
    public let url: URL
    /// What a key for this address is bound to.
    public let origin: APIOrigin
    /// On this Mac, so nothing leaves it and nothing is charged.
    public let isLocal: Bool

    static let openRouter = try! APIAddress("https://openrouter.ai/api/v1")

    /// Accepts what people paste: spaces, a missing scheme for a local server, the full path of the chat endpoint.
    public init(_ text: String) throws(AddressProblem) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            let host = URL(string: "http://\(text)")?.host() ?? ""
            text = (Self.isLocal(host) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
            ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty, parts.user == nil,
            parts.password == nil, parts.query == nil, parts.fragment == nil
        else { throw .invalid }
        let isLocal = Self.isLocal(host)
        guard scheme == "https" || isLocal else { throw .insecure }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        for ending in ["/chat/completions", "/models"] where parts.path.hasSuffix(ending) {
            parts.path.removeLast(ending.count)
        }
        guard let url = parts.url, let origin = APIOrigin(url) else { throw .invalid }
        self.url = url
        self.origin = origin
        self.isLocal = isLocal
    }

    private static func isLocal(_ host: String) -> Bool {
        ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())
    }
}
