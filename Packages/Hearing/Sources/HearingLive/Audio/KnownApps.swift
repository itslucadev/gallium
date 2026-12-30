/// What Gallium knows about single apps. Everything else is told from how they use audio, so an app belongs in here
/// only if that was seen or its source says so. An entry that is wrong makes Gallium deaf or lets it listen in.
struct KnownApps: Sendable {
    /// They keep playing while they record, like a call, but are none.
    var notCalls: Set<String> = []
    /// They open the microphone for a dictation and for nothing else.
    var onlyDictate: Set<String> = []
    /// They use the microphone for something else: a browser for whatever a page wants, macOS for recordings of the
    /// screen. A call in them is still noticed as one.
    var neverDictate: Set<String> = []

    static let all = KnownApps(
        notCalls: ["com.electron.wispr-flow"],
        onlyDictate: ["com.electron.wispr-flow", "com.prakashjoshipax.VoiceInk"],
        neverDictate: [
            // Records the screen for every app that asks for it, Gallium too.
            "com.apple.replayd",
            // Safari records in a process of WebKit.
            "com.apple.Safari", "com.apple.WebKit", "com.google.Chrome", "org.chromium.Chromium", "org.mozilla.firefox",
            "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "company.thebrowser.dia",
            "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        ])

    /// Browsers have many processes and versions, and all names begin the same.
    func mayDictate(_ app: String) -> Bool { !neverDictate.contains { app == $0 || app.hasPrefix($0 + ".") } }
}
