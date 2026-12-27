import AppKit
import Core
import Synchronization

/// What an app says about itself in its bundle. Known identifiers cover the usual apps, this covers the others.
struct AppTraits: OptionSet, Sendable, Hashable {
    let rawValue: Int
    /// Runs command files, as terminals do.
    static let runsCommands = AppTraits(rawValue: 1)
    /// Opens source code, so it may have a terminal or a run button.
    static let editsCode = AppTraits(rawValue: 2)
    static let showsWebsites = AppTraits(rawValue: 4)

    /// Reads the bundle's `Info.plist`.
    static func declared(in info: [String: Any]) -> AppTraits {
        var traits: AppTraits = []
        var files: Set<String> = []
        for type in info["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
            if type["CFBundleTypeRole"] as? String == "Shell" { traits.insert(.runsCommands) }
            for key in ["LSItemContentTypes", "CFBundleTypeExtensions"] {
                files.formUnion((type[key] as? [String] ?? []).map { $0.lowercased() })
            }
        }
        let schemes = Set(
            (info["CFBundleURLTypes"] as? [[String: Any]] ?? []).flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
                .map { $0.lowercased() })
        let code: Set = [
            "public.shell-script", "public.source-code", "public.python-script", "sh", "py", "swift", "js",
        ]
        if !files.isDisjoint(with: code) { traits.insert(.editsCode) }
        // An editor may show command files; anything else that takes them runs them.
        let commands: Set = ["public.unix-executable", "com.apple.terminal.shell-script", "command", "tool"]
        if !files.isDisjoint(with: commands), !traits.contains(.editsCode) { traits.insert(.runsCommands) }
        if !schemes.isDisjoint(with: ["ssh", "telnet", "x-man-page"]) { traits.insert(.runsCommands) }
        // Other apps take web addresses, too, but only browsers continue a visit from another device.
        let activities = info["NSUserActivityTypes"] as? [String] ?? []
        if !schemes.isDisjoint(with: ["http", "https"]), activities.contains("NSUserActivityTypeBrowsingWeb") {
            traits.insert(.showsWebsites)
            // They show source files, but have no terminal.
            traits.remove(.editsCode)
        }
        return traits
    }
}

/// The app that something on the screen belongs to.
struct Owner: Sendable, Equatable {
    var bundleIdentifier: String?
    var traits: AppTraits = []
}

/// The app that an icon starts.
enum StartedApp: Sendable, Equatable {
    /// From a folder for installed apps.
    case installed(Owner)
    /// From anywhere else. What it says about itself proves nothing.
    case unknown
}

struct RunningApp: Sendable, Equatable {
    var process: pid_t
    var bundleIdentifier: String?
    var name: String
    var traits: AppTraits = []

    var owner: Owner { Owner(bundleIdentifier: bundleIdentifier, traits: traits) }
    var isBrowser: Bool { traits.contains(.showsWebsites) || KnownApps.contains(KnownApps.browsers, bundleIdentifier) }
}

struct InstalledApp: Sendable, Equatable {
    var url: URL
    var bundleIdentifier: String
    /// File name, name on this Mac's language and the app's own name.
    var names: [String]
    var traits: AppTraits = []
}

/// Seam over NSWorkspace.
protocol AppControlling: Sendable {
    func frontmost() async -> RunningApp?
    func app(for process: pid_t) async -> RunningApp?
    func installed() async -> [InstalledApp]
    /// The bundle identifiers of the apps the user has chosen for the usual things.
    func defaults() async -> [AppKind: String]
    func open(_ app: InstalledApp) async throws
    /// Opens a page in a new tab and tells which app shows it.
    /// - Parameter browser: Nil for the default browser.
    func open(_ url: URL, in browser: RunningApp?) async throws -> RunningApp
    func bringToFront(_ app: RunningApp) async
    func isRunning(_ app: InstalledApp) async -> Bool
    /// Asks the app to quit, as its own menu would. It may refuse or ask the user first.
    func quit(_ app: InstalledApp) async
    /// The user types into a window of Gallium. Its panel takes the keyboard while another app stays in front.
    func hasOwnKeyboard() async -> Bool
}

extension [InstalledApp] {
    /// The one app that is meant. Nil if there is none or more than one; Gallium does not guess.
    /// - Parameter defaults: What "the browser" means, if no app is called that.
    func named(_ query: String, defaults: [AppKind: String] = [:]) -> InstalledApp? {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // A path or address could point at anything, also at something just downloaded.
        guard !wanted.isEmpty, !wanted.contains("/"), !wanted.contains(":") else { return nil }
        if let exact = first(where: { $0.bundleIdentifier.lowercased() == wanted }) { return exact }
        let plain = FoldedText.fold(wanted.hasSuffix(".app") ? String(wanted.dropLast(4)) : wanted)
        for (isExact, test) in [(true, { $0 == plain }), (false, { $0.hasPrefix(plain) })] as [(Bool, (String) -> Bool)]
        {
            // "Browser" is not the beginning of an app's name, as long as there is a default one.
            if !isExact, let app = AppKind(named: wanted).flatMap({ defaults[$0] }).flatMap(identified) { return app }
            let hits = filter { $0.names.contains { test(FoldedText.fold($0)) } }
            if Set(hits.map(\.bundleIdentifier)).count == 1 { return hits.first }
            if !hits.isEmpty { return nil }
        }
        return nil
    }

    private func identified(_ identifier: String) -> InstalledApp? {
        first { $0.bundleIdentifier.lowercased() == identifier.lowercased() }
    }
}

struct LiveApps: AppControlling {
    /// Only where the user or the system installs apps.
    static let folders = [
        "/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
        NSHomeDirectory() + "/Applications", "/System/Library/CoreServices",
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
    ]
    private static let known = Mutex<[URL: AppTraits]>([:])

    static func isInstalled(_ app: URL) -> Bool {
        [app.standardizedFileURL, app.resolvingSymlinksInPath()].contains {
            folders.contains($0.deletingLastPathComponent().path)
        }
    }

    /// Does not open bundles outside the trusted folders: nothing in them could be believed.
    static func started(by app: URL) -> StartedApp {
        guard isInstalled(app), let identifier = Bundle(url: app)?.bundleIdentifier else { return .unknown }
        return .installed(Owner(bundleIdentifier: identifier, traits: traits(of: app)))
    }

    private static func traits(of app: URL) -> AppTraits {
        if let traits = known.withLock({ $0[app] }) { return traits }
        let traits = AppTraits.declared(in: Bundle(url: app)?.infoDictionary ?? [:])
        known.withLock { $0[app] = traits }
        return traits
    }

    @MainActor func frontmost() -> RunningApp? { NSWorkspace.shared.frontmostApplication.map(Self.describe) }

    @MainActor func hasOwnKeyboard() -> Bool { NSApp?.keyWindow != nil }

    @MainActor func app(for process: pid_t) -> RunningApp? {
        NSRunningApplication(processIdentifier: process).map(Self.describe)
    }

    func installed() async -> [InstalledApp] {
        Self.folders.flatMap { folder in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return files.filter { $0.hasSuffix(".app") }.compactMap { file -> InstalledApp? in
                let url = URL(filePath: folder).appending(path: file)
                guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return nil }
                let names = [
                    String(file.dropLast(4)), FileManager.default.displayName(atPath: url.path),
                    bundle.infoDictionary?["CFBundleName"] as? String,
                ].compactMap { $0?.replacing(/\.app$/, with: "") }
                return InstalledApp(
                    url: url, bundleIdentifier: identifier, names: names, traits: Self.traits(of: url))
            }
        }
    }

    func defaults() async -> [AppKind: String] { AppKind.defaults() }

    @MainActor func open(_ app: InstalledApp) async throws {
        _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
    }

    @MainActor func open(_ url: URL, in browser: RunningApp?) async throws -> RunningApp {
        let configuration = NSWorkspace.OpenConfiguration()
        let bundle = browser.flatMap { NSRunningApplication(processIdentifier: $0.process)?.bundleURL }
        guard let bundle else {
            return Self.describe(try await NSWorkspace.shared.open(url, configuration: configuration))
        }
        return Self.describe(
            try await NSWorkspace.shared.open([url], withApplicationAt: bundle, configuration: configuration))
    }

    @MainActor func bringToFront(_ app: RunningApp) async {
        // Opening works where activating does not: Gallium itself is never the active app.
        guard let bundle = NSRunningApplication(processIdentifier: app.process)?.bundleURL else { return }
        _ = try? await NSWorkspace.shared.openApplication(
            at: bundle, configuration: NSWorkspace.OpenConfiguration())
    }

    @MainActor func isRunning(_ app: InstalledApp) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).contains {
            !$0.isTerminated
        }
    }

    @MainActor func quit(_ app: InstalledApp) {
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier) {
            running.terminate()
        }
    }

    @MainActor private static func describe(_ app: NSRunningApplication) -> RunningApp {
        RunningApp(
            process: app.processIdentifier, bundleIdentifier: app.bundleIdentifier, name: app.localizedName ?? "",
            traits: app.bundleURL.map(traits) ?? [])
    }
}
