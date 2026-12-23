import Foundation

/// What a browser makes of the text in its address field.
enum TypedAddress: Equatable {
    /// Searched for.
    case words
    case url(URL)
    /// Looks like an address, but nobody can say where it leads.
    case unclear
    /// Starts an app, runs a script or reads a file.
    case otherScheme

    init(_ typed: String) {
        // Browsers leave out line breaks and tabs, take a backslash for a slash and other full stops for a dot.
        let text = FoldedText.visible(String(typed.filter { !["\t", "\n", "\r", "\r\n"].contains($0) }))
            .replacing("\u{3002}", with: ".")
        if text.contains(/^(javascript|data|vbscript|file|view-source|blob|filesystem)\s*:/.ignoresCase()) {
            self = .otherScheme
            return
        }
        let start = text.prefix { $0 != " " }
        let address = start.contains("\\") ? text.replacing("\\", with: "/") : text
        if let match = address.firstMatch(of: /^(https?)\s*:[\s\/]*/.ignoresCase()) {
            self = Self.read(address[match.range.upperBound...], scheme: match.output.1.lowercased())
            return
        }
        // "example.com:8080" has a port and no scheme.
        let hasPort = address.contains(/^[^:\/\s?#]+:\d+([\/?#]|$)/)
        if !hasPort, address.contains(/^[A-Za-z][A-Za-z0-9+.\-]*:\S/) {
            self = .otherScheme
            return
        }
        // With a path or query it is an address even with spaces in it.
        let isAddress =
            address.contains(" ")
            ? address.contains(/^[^\s\/?#]+\.[^\s\/?#]+[\/?#]/)
            : address.contains(/[.:\/]/) || address.lowercased() == "localhost"
        self = isAddress ? Self.read(address[...], scheme: "https") : .words
    }

    private static func read(_ rest: Substring, scheme: String) -> TypedAddress {
        let host = rest.prefix { !"/?#".contains($0) }
        guard !host.isEmpty, !host.contains(" "), let url = URL(string: "\(scheme)://\(rest)"),
            url.host()?.isEmpty == false
        else { return .unclear }
        // A colon stands before a port, and nothing else.
        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count > 1 {
            guard parts.count == 2, let port = Int(parts[1]), (1...65535).contains(port) else { return .unclear }
        }
        return .url(url)
    }
}
