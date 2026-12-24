import Foundation

/// What opening an address could do beside showing a page.
enum AddressRisk {
    /// The part of the address that names a risky action. A word inside a longer title ("how-to-buy-a-bike") does not
    /// count: only whole path parts and query values do.
    static func hint(in url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        // A page named "order" or "share" is a form at most. Only a query could fill it in.
        let isFilledIn = url.query() != nil || url.fragment() != nil
        let path = parts.path.split(separator: "/").map(String.init).filter { part in
            RiskWords.kind(in: part).map { isFilledIn || ![.buy, .pay, .send].contains($0) } ?? false
        }
        let query = (parts.queryItems ?? []).filter { $0.name.count < 20 && ($0.value ?? "").count < 20 }
            .flatMap { [$0.name, $0.value ?? ""] }
        return (path + query).first { part in
            guard let reading = FoldedText.readings(of: part).first, reading.words.count <= 2 else { return false }
            return RiskWords.kind(in: part) != nil
        }
    }

    /// Whether opening it needs a yes: it acts by itself, points into the home network, disguises where it leads or
    /// is long enough to carry content of the screen away.
    static func needsConsent(_ url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        return hint(in: url) != nil || url.user() != nil || url.password() != nil || isLocal(host) && !isAtHome(host)
            || bringsProgram(url)
            || host.contains("xn--") || !hasPlainName(host) || url.absoluteString.count > 400
    }

    /// Anything else in the name of a host is there to be read differently than it looks.
    private static func hasPlainName(_ host: String) -> Bool {
        // "localhost." is "localhost" for a browser.
        !host.hasSuffix(".") && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "." || $0 == "-" }
    }

    /// Downloads that run or change something once opened, and shared shortcuts, which open in their app.
    private static func bringsProgram(_ url: URL) -> Bool {
        let path = url.path().lowercased()
        return [
            ".pkg", ".mpkg", ".dmg", ".app", ".command", ".terminal", ".workflow", ".shortcut", ".mobileconfig", ".jar",
        ]
        .contains(where: path.hasSuffix)
            || url.host()?.lowercased() == "www.icloud.com" && path.hasPrefix("/shortcuts/")
    }

    /// The user's own servers and devices, plainly written. What acts by itself there is found by its words.
    static func isAtHome(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".home.arpa") { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard numbers.count == 4, numbers.map(String.init).joined(separator: ".") == host else { return false }
        return host == "127.0.0.1" || numbers[0] == 10 || numbers[0] == 192 && numbers[1] == 168
            || numbers[0] == 172 && (16...31).contains(numbers[1])
    }

    private static func isLocal(_ host: String) -> Bool {
        // Any host without a dot, or written as a number, is on this Mac, in the local network or in disguise.
        host == "localhost" || !host.contains(".") || host.contains(":") || host.hasSuffix(".local")
            || host.hasSuffix(".localhost") || host.hasSuffix(".internal") || host.hasSuffix(".home.arpa")
            || host.allSatisfy { $0.isHexDigit || $0 == "." || $0 == "x" }
    }
}
