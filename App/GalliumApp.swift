import SwiftUI
import UI

@main
enum Main {
    static func main() {
        Accent.useOwn()
        GalliumApp.main()
    }
}

/// The scenes. `AppDelegate` creates and keeps everything behind them.
struct GalliumApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(interface: delegate.interface) {
                if let updates = delegate.updates { UpdateMenuItem(updates: updates) }
            }
        } label: {
            MenuBarLabel(interface: delegate.interface)
        }
    }
}
