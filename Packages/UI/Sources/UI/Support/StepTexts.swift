import AppKit
import Core

extension ToolCall {
    /// What Gallium is doing, short enough for the pill. Typed text is never repeated.
    var statusText: String {
        switch self {
        case .look: LocalizedStringResource.ui("step.look").string
        case .openApp(let app): LocalizedStringResource.ui("step.open \(AppNames.name(of: app))").string
        case .quitApp(let app): LocalizedStringResource.ui("step.quit \(AppNames.name(of: app))").string
        case .plan: LocalizedStringResource.ui("step.plan").string
        case .openURL(let url):
            LocalizedStringResource.ui("step.open \(url.host() ?? url.scheme ?? "")").string
        case .click: LocalizedStringResource.ui("step.click").string
        case .type: LocalizedStringResource.ui("step.type").string
        case .press(let keys): LocalizedStringResource.ui("step.press \(Self.symbols(for: keys))").string
        case .scroll: LocalizedStringResource.ui("step.scroll").string
        case .ask: LocalizedStringResource.ui("step.ask").string
        }
    }

    private static func symbols(for keys: String) -> String {
        let symbols = [
            "cmd": "⌘", "command": "⌘", "shift": "⇧", "alt": "⌥", "option": "⌥", "opt": "⌥", "ctrl": "⌃",
            "control": "⌃", "return": "↩", "enter": "↩", "escape": "⎋", "esc": "⎋", "tab": "⇥", "delete": "⌫",
            "space": "␣", "up": "↑", "down": "↓", "left": "←", "right": "→",
        ]
        return keys.lowercased().split(separator: "+").map { symbols[String($0)] ?? $0.uppercased() }.joined()
    }
}

/// Names of apps as the Finder shows them.
@MainActor
enum AppNames {
    nonisolated static func name(of app: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return app }
        return FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
    }

    static func icon(of app: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}
