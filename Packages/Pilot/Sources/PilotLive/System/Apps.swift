import AppKit

struct RunningApp: Sendable, Equatable {
    var process: pid_t
    var bundleIdentifier: String?
    var name: String
}

struct InstalledApp: Sendable, Equatable {
    var url: URL
    var bundleIdentifier: String
    /// File name, name on this Mac's language and the app's own name.
    var names: [String]
    /// The app itself says that it runs command files, as terminals do.
    var runsCommands = false
}

/// Seam over NSWorkspace.
protocol AppControlling: Sendable {
    func frontmost() async -> RunningApp?
    func app(for process: pid_t) async -> RunningApp?
    func installed() async -> [InstalledApp]
    func open(_ app: InstalledApp) async throws
    func open(_ url: URL) async throws
}

extension [InstalledApp] {
    /// The one app that is meant. Nil if there is none or more than one; Gallium does not guess.
    func named(_ query: String) -> InstalledApp? {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // A path or address could point at anything, also at something just downloaded.
        guard !wanted.isEmpty, !wanted.contains("/"), !wanted.contains(":") else { return nil }
        if let exact = first(where: { $0.bundleIdentifier.lowercased() == wanted }) { return exact }
        let plain = FoldedText.fold(wanted.hasSuffix(".app") ? String(wanted.dropLast(4)) : wanted)
        for test in [{ $0 == plain }, { $0.hasPrefix(plain) }] as [(String) -> Bool] {
            let hits = filter { $0.names.contains { test(FoldedText.fold($0)) } }
            if Set(hits.map(\.bundleIdentifier)).count == 1 { return hits.first }
            if !hits.isEmpty { return nil }
        }
        return nil
    }
}

struct LiveApps: AppControlling {
    @MainActor func frontmost() -> RunningApp? { NSWorkspace.shared.frontmostApplication.map(Self.describe) }

    @MainActor func app(for process: pid_t) -> RunningApp? {
        NSRunningApplication(processIdentifier: process).map(Self.describe)
    }

    /// Only the folders where the user or the system installs apps.
    func installed() async -> [InstalledApp] {
        let folders = [
            "/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
            NSHomeDirectory() + "/Applications", "/System/Library/CoreServices",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
        ]
        return folders.flatMap { folder in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return files.filter { $0.hasSuffix(".app") }.compactMap { file -> InstalledApp? in
                let url = URL(filePath: folder).appending(path: file)
                guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return nil }
                let types = bundle.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
                let names = [
                    String(file.dropLast(4)), FileManager.default.displayName(atPath: url.path),
                    bundle.infoDictionary?["CFBundleName"] as? String,
                ].compactMap { $0?.replacing(/\.app$/, with: "") }
                return InstalledApp(
                    url: url, bundleIdentifier: identifier, names: names,
                    runsCommands: types.contains { $0["CFBundleTypeRole"] as? String == "Shell" })
            }
        }
    }

    @MainActor func open(_ app: InstalledApp) async throws {
        _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
    }

    @MainActor func open(_ url: URL) async throws {
        _ = try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    @MainActor private static func describe(_ app: NSRunningApplication) -> RunningApp {
        RunningApp(
            process: app.processIdentifier, bundleIdentifier: app.bundleIdentifier, name: app.localizedName ?? "")
    }
}
