import HearingLive
import SwiftUI
import UI

/// The scenes. `AppDelegate` creates and keeps everything behind them.
@main
struct GalliumApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let notices = Self.notices()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(interface: delegate.interface) {
                if let loginItem = delegate.loginItem { LoginItemToggle(item: loginItem) }
                if let updates = delegate.updates { UpdateMenuItem(updates: updates) }
            }
        } label: {
            MenuBarLabel(interface: delegate.interface)
        }
        Window(AboutView.title, id: AboutView.windowID) {
            AboutView(version: version, notices: notices)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }

    /// Packages first, then the models that Gallium downloads.
    private static func notices() -> [LicenseNotice] {
        let packages = Bundle.main.url(forResource: "licenses", withExtension: nil)
            .flatMap { try? LicenseNotice.load(from: $0) }
        let models = ModelNotice.all.map { LicenseNotice(name: "\($0.name) (\($0.license))", text: $0.text) }
        return (packages ?? []) + models
    }
}
