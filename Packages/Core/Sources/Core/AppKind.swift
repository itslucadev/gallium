import AppKit
import UniformTypeIdentifiers

/// A kind of app that people name instead of the app itself: "open the browser". Which one that is, the user has
/// chosen in macOS.
public enum AppKind: String, Sendable, CaseIterable {
    case browser
    case mail
    case calendar
    case textEditor = "text editor"
    case musicPlayer = "music player"
    case videoPlayer = "video player"
    case pdfViewer = "PDF viewer"
    case imageViewer = "image viewer"

    /// What comes before the kind and changes nothing. Longer ones first.
    private static let beginnings = [
        "the ", "my ", "a ", "an ", "den ", "die ", "das ", "meinen ", "meine ", "mein ", "einen ", "eine ", "ein ",
        "default ", "standard-", "standard ", "standard",
    ]

    private var names: Set<String> {
        switch self {
        case .browser:
            ["browser", "web browser", "webbrowser", "web-browser", "internet browser", "internetbrowser", "internet"]
        case .mail:
            [
                "mail", "mails", "email", "emails", "e-mail", "e-mails", "mail app", "mail-app", "email app",
                "e-mail-app", "mail program", "mail client", "mailprogramm", "e-mail-programm", "emailprogramm",
            ]
        case .calendar: ["calendar", "calendar app", "kalender", "kalender-app", "kalender app"]
        case .textEditor: ["text editor", "texteditor", "text-editor"]
        case .musicPlayer: ["music player", "music app", "musikplayer", "musik-player", "musik-app", "musik app"]
        case .videoPlayer: ["video player", "videoplayer", "video-player"]
        case .pdfViewer: ["pdf viewer", "pdf reader", "pdf-reader", "pdf-viewer", "pdf-programm"]
        case .imageViewer: ["image viewer", "photo viewer", "bildbetrachter"]
        }
    }

    /// Nil if the text says anything more or anything else.
    public init?(named text: String) {
        var name = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for beginning in Self.beginnings where name.hasPrefix(beginning) { name.removeFirst(beginning.count) }
        guard let kind = Self.allCases.first(where: { $0.names.contains(name) }) else { return nil }
        self = kind
    }

    /// The kind that a sentence speaks of, as in "I need the browser". Nil for none or more than one.
    public static func mentioned(in text: String) -> AppKind? {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init)
        let pairs = zip(words, words.dropFirst()).map { "\($0) \($1)" }
        let kinds = Set((words + pairs).compactMap(AppKind.init(named:)))
        return kinds.count == 1 ? kinds.first : nil
    }

    /// The bundle identifier of the user's default app for this, as macOS knows it now.
    public var defaultApp: String? {
        let workspace = NSWorkspace.shared
        let app =
            switch self {
            case .browser: Self.app(opening: "https://example.com")
            case .mail: Self.app(opening: "mailto:somebody@example.com")
            case .calendar: Self.app(opening: "webcal://example.com")
            case .textEditor: workspace.urlForApplication(toOpen: .plainText)
            case .musicPlayer: workspace.urlForApplication(toOpen: .mp3)
            case .videoPlayer: workspace.urlForApplication(toOpen: .mpeg4Movie)
            case .pdfViewer: workspace.urlForApplication(toOpen: .pdf)
            case .imageViewer: workspace.urlForApplication(toOpen: .jpeg)
            }
        return app.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static func app(opening address: String) -> URL? {
        URL(string: address).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    public static func defaults() -> [AppKind: String] {
        Dictionary(uniqueKeysWithValues: allCases.compactMap { kind in kind.defaultApp.map { (kind, $0) } })
    }
}
