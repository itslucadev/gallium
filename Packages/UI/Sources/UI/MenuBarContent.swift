import AppKit
import SwiftUI

/// The menu behind the menu-bar item.
public struct MenuBarContent: View {
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some View {
        Button {
            openWindow(id: AboutView.windowID)
            // A menu-bar app is never active by itself, so its window would open behind the others.
            NSApp.activate()
        } label: {
            Text("menu.about", bundle: .module)
        }
        .accessibilityIdentifier("menu.about")
        Divider()
        Button {
            NSApp.terminate(nil)
        } label: {
            Text("menu.quit", bundle: .module)
        }
        .keyboardShortcut("q")
        .accessibilityIdentifier("menu.quit")
    }
}
