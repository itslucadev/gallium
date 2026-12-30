import AppKit
import Core
import SwiftUI

/// The menu behind the menu-bar item. `updateItem` is the app's own item to check for updates, below About.
public struct MenuBarContent<UpdateItem: View>: View {
    private let interface: GalliumInterface
    private let updateItem: UpdateItem

    public init(interface: GalliumInterface, @ViewBuilder updateItem: () -> UpdateItem) {
        self.interface = interface
        self.updateItem = updateItem()
    }

    public var body: some View {
        GalliumMenu(interface: interface)
        Divider()
        Button {
            interface.openSettings(.about)
        } label: {
            Text(ui: "menu.about")
        }
        .accessibilityIdentifier("menu.about")
        updateItem
        Divider()
        Button {
            NSApp.terminate(nil)
        } label: {
            Text(ui: "menu.quit")
        }
        .keyboardShortcut("q")
        .accessibilityIdentifier("menu.quit")
    }
}

private struct GalliumMenu: View {
    let interface: GalliumInterface

    var body: some View {
        let session = interface.session
        let snapshot = session.snapshot
        Text(verbatim: PillStatus(snapshot).text)
        if [.thinking, .working, .speaking].contains(snapshot.state) {
            Button {
                session.send(.stop)
            } label: {
                Text(ui: "pill.stop")
            }
        }
        Divider()
        Toggle(
            isOn: Binding {
                snapshot.switches.micOff
            } set: {
                session.send(.micOff($0))
            }
        ) {
            Text(ui: "menu.micOff \(interface.hotkeys.name(of: .micOff))")
        }
        .accessibilityIdentifier("menu.micOff")
        Toggle(
            isOn: Binding {
                snapshot.switches.voiceOff
            } set: {
                session.send(.voiceOff($0))
            }
        ) {
            Text(ui: "menu.voiceOff \(interface.hotkeys.name(of: .voiceOff))")
        }
        .accessibilityIdentifier("menu.voiceOff")
        Picker(
            selection: Binding {
                interface.setup.choices.confirmation
            } set: { mode in
                interface.setup.change { $0.confirmation = mode }
            }
        ) {
            ForEach(ConfirmationMode.allCases, id: \.self) { Text(resource: $0.title).tag($0) }
        } label: {
            Text(ui: "settings.confirmation")
        }
        .accessibilityIdentifier("menu.confirmation")
        Divider()
        Button {
            session.send(.startOver)
        } label: {
            Text(ui: "answer.startOver")
        }
        if !interface.setup.choices.isOnboardingFinished {
            Button {
                interface.openOnboarding()
            } label: {
                Text(ui: "menu.onboarding")
            }
        }
        Button {
            interface.openSettings(.general)
        } label: {
            Text(ui: "menu.settings")
        }
        .keyboardShortcut(",")
        .accessibilityIdentifier("menu.settings")
    }
}

/// The menu-bar symbol. A slash shows that the microphone is off. It goes away while the talk key opens it. Otherwise
/// a ring instead of the drop shows that Gallium cannot hear or work.
public struct MenuBarLabel: View {
    private let interface: GalliumInterface

    public init(interface: GalliumInterface) {
        self.interface = interface
    }

    public var body: some View {
        let snapshot = interface.session.snapshot
        let isOff = snapshot.switches.micOff && !snapshot.isMicrophoneOpen
        Image(systemName: isOff ? "circle.slash.fill" : snapshot.isUnable ? "circle" : "circle.fill")
            .accessibilityLabel(Text(verbatim: "Gallium"))
            .accessibilityValue(Text(verbatim: PillStatus(snapshot).text))
    }
}
