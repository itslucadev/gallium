/// Apps that need special care, by bundle identifier.
enum KnownApps {
    /// Terminals, script editors, automation and launchers: a way around every other rule (docs/adr/0004).
    static let commandLines: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "dev.warp.warp", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
        "org.tabby", "com.raphaelamorim.rio", "com.apple.scripteditor2", "com.apple.automator", "com.apple.shortcuts",
        "com.apple.shortcuts.events", "com.apple.siri", "com.apple.spotlight", "com.raycast.macos",
        "com.runningwithcrayons.alfred",
        "at.obdev.launchbar", "com.blacktree.quicksilver", "com.apple.launchpad.launcher", "com.apple.apps.launcher",
        "com.hegenberg.bettertouchtool", "com.stairways.keyboardmaestro.editor", "org.hammerspoon.hammerspoon",
        "com.termius-dmg.mac", "com.termius.mac",
    ]
    /// Editors with a terminal inside. Everything but their terminal may be used.
    static func isEditor(_ identifier: String?) -> Bool {
        guard let identifier = identifier?.lowercased() else { return false }
        return editors.contains(identifier) || identifier.hasPrefix("com.jetbrains.")
    }
    private static let editors: Set<String> = [
        "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "dev.zed.zed", "dev.zed.zed-preview", "com.apple.dt.xcode", "com.sublimetext.4",
        "com.panic.nova", "com.google.android.studio", "com.google.antigravity",
    ]
    /// Their windows show or take secrets. Gallium neither looks at them nor acts in them.
    static let secrets: Set<String> = [
        "com.apple.securityagent", "com.apple.coreauthd", "com.apple.coreauthui",
        "com.apple.localauthentication.uiagent",
        "com.apple.passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.lastpass.lastpassmacdesktop",
        "com.dashlane.dashlanephonefinal",
        "in.sinew.enpass-desktop", "me.proton.pass.electron",
    ]
    /// Return sends a message here.
    static let chats: Set<String> = [
        "com.apple.mobilesms", "com.apple.ichat", "net.whatsapp.whatsapp", "com.tinyspeck.slackmacgap",
        "com.hnc.discord",
        "ru.keepcoder.telegram", "org.telegram.desktop", "com.tdesktop.telegram", "org.whispersystems.signal-desktop",
        "com.microsoft.teams2", "com.microsoft.teams", "im.riot.app", "us.zoom.xos", "com.facebook.archon",
        "com.apple.facetime", "com.openai.chat", "com.anthropic.claudefordesktop",
    ]
    static let mail: Set<String> = [
        "com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail-mac", "com.readdle.sparkdesktop",
        "it.bloop.airmail2", "org.mozilla.thunderbird",
    ]
    static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "org.chromium.chromium",
        "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser",
        "company.thebrowser.dia", "com.operasoftware.opera", "com.vivaldi.vivaldi", "com.duckduckgo.macos.browser",
        "app.zen-browser.zen",
    ]
    /// Switches here change the security of the whole Mac.
    static let settings: Set<String> = ["com.apple.systempreferences", "com.apple.systemsettings"]
    static let finder = "com.apple.finder"

    static func contains(_ apps: Set<String>, _ identifier: String?) -> Bool {
        identifier.map { apps.contains($0.lowercased()) } ?? false
    }
}
