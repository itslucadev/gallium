import Foundation

/// What opening an address could do beside showing a page.
enum AddressRisk {
    /// The part of the address that names a risky action. A word inside a longer title ("how-to-buy-a-bike") does not
    /// count: only whole path parts and query values do.
    static func hint(in url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        let path = parts.path.split(separator: "/").map(String.init)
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
        return hint(in: url) != nil || url.user() != nil || url.password() != nil || isLocal(host) || bringsProgram(url)
            || host.contains("xn--") || !hasPlainName(host) || url.absoluteString.count > 400
    }

    /// Anything else in the name of a host is there to be read differently than it looks.
    private static func hasPlainName(_ host: String) -> Bool {
        host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "." || $0 == "-" }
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

    private static func isLocal(_ host: String) -> Bool {
        // Any host without a dot, or written as a number, is on this Mac, in the local network or in disguise.
        host == "localhost" || !host.contains(".") || host.contains(":") || host.hasSuffix(".local")
            || host.hasSuffix(".localhost") || host.hasSuffix(".internal") || host.hasSuffix(".home.arpa")
            || host.allSatisfy { $0.isHexDigit || $0 == "." || $0 == "x" }
    }
}
