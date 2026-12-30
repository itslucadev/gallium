import Foundation

/// Websites that people ask for by name, and spoken addresses. Everything else is for the main model.
enum Websites {
    private static let known = [
        "chatgpt": "chatgpt.com", "claude": "claude.ai", "deepl": "www.deepl.com", "ebay": "www.ebay.com",
        "facebook": "www.facebook.com", "figma": "www.figma.com", "gemini": "gemini.google.com",
        "github": "github.com", "gmail": "mail.google.com", "google": "www.google.com",
        "google calendar": "calendar.google.com", "google docs": "docs.google.com",
        "google drive": "drive.google.com", "google kalender": "calendar.google.com",
        "google maps": "maps.google.com", "hacker news": "news.ycombinator.com", "instagram": "www.instagram.com",
        "linkedin": "www.linkedin.com", "netflix": "www.netflix.com", "openrouter": "openrouter.ai",
        "perplexity": "www.perplexity.ai", "product hunt": "www.producthunt.com", "reddit": "www.reddit.com",
        "stack overflow": "stackoverflow.com", "twitch": "www.twitch.tv", "twitter": "x.com",
        "wikipedia": "www.wikipedia.org", "you tube": "www.youtube.com", "youtube": "www.youtube.com",
    ]
    /// Endings that no file or app has.
    private static let endings: Set = ["ai", "at", "ch", "com", "de", "dev", "eu", "io", "net", "org"]

    static var names: [String] { Array(known.keys) }

    /// The start page of the site with this name, in lower case, or of the address, as in "github punkt com".
    static func address(of name: String) -> URL? {
        let host =
            known[name]
            ?? name.replacing(/^https?:\/\//, with: "").replacing(/\/$/, with: "").replacing(
                /\s(punkt|dot)\s/, with: ".")
        guard host.wholeMatch(of: /([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]+/) != nil,
            let ending = host.split(separator: ".").last, known[name] != nil || endings.contains(String(ending))
        else { return nil }
        return URL(string: "https://\(host)")
    }
}
