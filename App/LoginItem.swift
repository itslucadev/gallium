import Observation
import ServiceManagement
import SwiftUI

/// Whether Gallium opens at login. Off until the user turns it on; macOS keeps the choice.
@MainActor @Observable
final class LoginItem {
    private(set) var isOn = false

    init() { refresh() }

    /// The user can change it in System Settings too.
    func refresh() { isOn = SMAppService.mainApp.status == .enabled }

    func set(_ isOn: Bool) {
        let service = SMAppService.mainApp
        do {
            if isOn { try service.register() } else { try service.unregister() }
        } catch {
            // Usually forbidden in System Settings, so that is the place to change it.
            SMAppService.openSystemSettingsLoginItems()
        }
        if isOn, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refresh()
    }
}

/// "Open at Login" in the menu.
struct LoginItemToggle: View {
    let item: LoginItem

    var body: some View {
        Toggle(
            isOn: Binding {
                item.isOn
            } set: {
                item.set($0)
            }
        ) {
            Text("menu.login", tableName: "App")
        }
        .onAppear { item.refresh() }
        .accessibilityIdentifier("menu.login")
    }
}
