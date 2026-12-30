import Core
import Foundation

/// An app the user can ask for.
public struct InstalledApp: Sendable, Equatable {
    public let bundleIdentifier: String
    /// As Finder shows it.
    public let name: String
    /// Other names people use for it, for example in the other language.
    public let otherNames: [String]
    /// What it is the default app for.
    public let kinds: Set<AppKind>

    public init(bundleIdentifier: String, name: String, otherNames: [String] = [], kinds: Set<AppKind> = []) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.otherNames = otherNames
        self.kinds = kinds
    }

    var names: [String] { [name] + otherNames }
}

extension InstalledApp {
    /// All apps in the usual folders, those that come with macOS first. Reads the disk, so call it off the main thread.
    @Sendable public static func all() -> [InstalledApp] {
        let folders = [
            URL(filePath: "/System/Applications"), URL(filePath: "/Applications"),
            .homeDirectory.appending(path: "Applications"),
        ]
        let extra = ["/System/Library/CoreServices/Finder.app", "/System/Cryptexes/App/System/Applications/Safari.app"]
        let defaults = AppKind.defaults()
        var seen: Set<String> = []
        return (extra.map { URL(filePath: $0) } + folders.flatMap(bundles)).compactMap { url in
            guard let identifier = Bundle(url: url)?.bundleIdentifier, seen.insert(identifier).inserted else {
                return nil
            }
            let fileName = url.deletingPathExtension().lastPathComponent
            let shown = FileManager.default.displayName(atPath: url.path)
            let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
            let others = [fileName] + (germanNames[identifier] ?? [])
            return InstalledApp(
                bundleIdentifier: identifier, name: name, otherNames: others.filter { $0 != name },
                kinds: Set(defaults.filter { $0.value == identifier }.keys))
        }
    }

    /// Apps in a folder and in the folders directly inside it.
    private static func bundles(in folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var bundles: [URL] = []
        while let url = files?.nextObject() as? URL {
            if url.pathExtension == "app" {
                bundles.append(url)
            } else if let files, files.level >= 2 {
                files.skipDescendants()
            }
        }
        return bundles.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// So that German requests work on a Mac set to English.
    private static let germanNames = [
        "com.apple.AddressBook": ["Kontakte"],
        "com.apple.calculator": ["Rechner", "Taschenrechner"],
        "com.apple.iCal": ["Kalender"],
        "com.apple.Maps": ["Karten"],
        "com.apple.MobileSMS": ["Nachrichten"],
        "com.apple.Music": ["Musik"],
        "com.apple.Notes": ["Notizen"],
        "com.apple.Photos": ["Fotos"],
        "com.apple.Preview": ["Vorschau"],
        "com.apple.reminders": ["Erinnerungen"],
        "com.apple.systempreferences": ["Systemeinstellungen"],
        "com.apple.weather": ["Wetter"],
    ]
}

/// Remembers the installed apps, so that no request waits for the disk.
actor AppCatalogue {
    private let load: @Sendable () async -> [InstalledApp]
    private var known: Task<[InstalledApp], Never>?

    init(_ load: @escaping @Sendable () -> [InstalledApp]) {
        self.load = { @concurrent in load() }
    }

    func apps() async -> [InstalledApp] {
        if let known { return await known.value }
        let task = Task { [load] in await load() }
        known = task
        return await task.value
    }

    /// Looks again. Requests meanwhile use the apps known so far.
    func refresh() async {
        guard known != nil else {
            _ = await apps()
            return
        }
        let task = Task { [load] in await load() }
        _ = await task.value
        known = task
    }
}
