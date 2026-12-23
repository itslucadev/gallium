import Foundation

/// Where one run may send data by opening addresses. A page can ask the model to open `evil.com/?d=<something private>`,
/// so what the model writes into an address counts, unless the user said it or the receiver is the user's choice.
struct AddressTrail: Sendable {
    /// Characters per site and run that the user did not say, for a site the user named and for one just visited.
    private static let limitForNamed = 1000
    private static let limitForVisited = 30
    /// Characters in all paths of sites the user did not name: data also fits into many short addresses.
    private static let limitForPaths = 300
    private static let longPath = 40

    private var words: Set<String> = []
    private var named: Set<String> = []
    private var visited: Set<String> = []
    /// Opened or shown already. Opening them again tells nobody anything new.
    private var known: Set<String> = []
    private var sent: [String: Int] = [:]
    private var pathLength = 0

    /// - Parameter request: What the user said, and nothing from anywhere else.
    init(request: String = "") {
        let text = FoldedText.fold(request).replacing(/\s+(dot|punkt)\s+/, with: ".")
        words = Set(Self.words(of: text))
        for match in text.matches(of: /[a-z0-9\-]+(\.[a-z0-9\-]+)*\.[a-z]{2,}/) {
            let host = Self.withoutWWW(String(match.output.0))
            // "co.uk" is no site.
            if Self.site(of: "x." + host) != "x." + host { named.insert(host) }
        }
    }

    mutating func visit(_ pages: [URL]) {
        for page in pages where ["http", "https"].contains(page.scheme?.lowercased()) {
            if let host = page.host()?.lowercased() { visited.insert(host) }
            known.insert(Self.plain(page))
        }
    }

    /// Whether the user has to agree before the model opens this address.
    func needsConsent(_ url: URL) -> Bool {
        let load = Load(url, words: words)
        guard !known.contains(Self.plain(url)), !load.isEmpty else { return false }
        if load.leadsElsewhere { return true }
        if isTrusted(url) { return sent[load.site, default: 0] + load.new > Self.limitForNamed }
        if pathLength + load.pathLength > Self.limitForPaths { return true }
        guard load.carriesData else { return false }
        return !visited.contains(load.host) || load.looksPersonal
            || sent[load.site, default: 0] + load.new > Self.limitForVisited
    }

    /// Counts an address that was opened. What the user agreed to does not use up the limits.
    mutating func add(_ url: URL, isAgreed: Bool) {
        let load = Load(url, words: words)
        guard known.insert(Self.plain(url)).inserted, !isAgreed else { return }
        if load.carriesData || isTrusted(url) { sent[load.site, default: 0] += load.new }
        if !isTrusted(url) { pathLength += load.pathLength }
    }

    private func isTrusted(_ url: URL) -> Bool {
        let host = Self.withoutWWW(url.host()?.lowercased() ?? "")
        return named.contains { host == $0 || host.hasSuffix("." + $0) } || Self.isSearch(host, path: url.path())
    }

    /// The result pages of the usual search engines and Wikipedia. Whoever wrote a page cannot see what is asked there.
    private static func isSearch(_ host: String, path: String) -> Bool {
        if host.wholeMatch(of: /google\.(com|[a-z]{2}|com?\.[a-z]{2})/) != nil {
            return path == "/search" || path.hasPrefix("/maps/")
        }
        if host.hasSuffix(".wikipedia.org") { return path.hasPrefix("/wiki/") || path == "/w/index.php" }
        return [
            "bing.com": "/search", "duckduckgo.com": "/", "ecosia.org": "/search", "search.brave.com": "/search",
            "youtube.com": "/results", "startpage.com": "/do/search",
        ][host] == (path.isEmpty ? "/" : path)
    }

    /// What an address says beside where it leads.
    private struct Load {
        let host: String
        let site: String
        /// Has a query, a fragment, a long path or a long name in front of the site.
        let carriesData: Bool
        /// Another address inside, to which a page may pass everything on.
        let leadsElsewhere: Bool
        let pathLength: Int
        /// Characters that the user did not say.
        let new: Int
        /// Long numbers and mail addresses.
        let looksPersonal: Bool
        let isEmpty: Bool

        init(_ url: URL, words: Set<String>) {
            host = url.host()?.lowercased() ?? ""
            site = AddressTrail.site(of: host)
            let prefix = AddressTrail.withoutWWW(host).dropLast(site.count)
            let path = url.path(percentEncoded: false)
            let details = [url.query(percentEncoded: false), url.fragment(percentEncoded: false)].compactMap(\.self)
                .joined(separator: " ")
            pathLength = path.count + prefix.count
            let hidesInName = prefix.count > 20 || prefix.contains(where: \.isNumber) && prefix.count > 8
            carriesData = !details.isEmpty || path.count > AddressTrail.longPath || hidesInName
            let text = (details.removingPercentEncoding ?? details).lowercased()
            leadsElsewhere = text.contains("://") || text.contains("=//") || text.contains("%3a%2f")
            let content = [details, path.count > AddressTrail.longPath ? path : "", hidesInName ? String(prefix) : ""]
                .joined(separator: " ")
            let unsaid = AddressTrail.words(of: FoldedText.fold(content)).filter { !words.contains($0) }
            new = unsaid.reduce(0) { $0 + $1.count }
            looksPersonal =
                unsaid.contains { $0.count(where: \.isNumber) >= 5 } || !unsaid.isEmpty && text.contains("@")
            isEmpty = details.isEmpty && path.count <= 1 && prefix.isEmpty
        }
    }

    private static func words(of text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func withoutWWW(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The part somebody registered: `shop.co.uk` of `www.shop.co.uk`.
    private static func site(of host: String) -> String {
        let parts = host.split(separator: ".")
        let isDouble =
            parts.count > 2 && parts[parts.count - 1].count == 2
            && ["co", "com", "org", "net", "gov", "ac", "edu"].contains(parts[parts.count - 2])
        return parts.suffix(isDouble ? 3 : 2).joined(separator: ".")
    }

    private static func plain(_ url: URL) -> String {
        var text = url.absoluteString
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        text = withoutWWW(text)
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }
}
