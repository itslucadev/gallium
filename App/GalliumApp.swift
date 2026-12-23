import SwiftUI
import UI

/// Composition root: creates the modules and hands them to each other. No logic here.
@main
struct GalliumApp: App {
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let notices =
        Bundle.main.url(forResource: "licenses", withExtension: nil)
        .flatMap { try? LicenseNotice.load(from: $0) } ?? []

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
        } label: {
            Image(systemName: "circle.fill").accessibilityLabel(Text(verbatim: "Gallium"))
        }
        Window(AboutView.title, id: AboutView.windowID) {
            AboutView(version: version, notices: notices)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}
