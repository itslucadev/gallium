import AppKit
import Core
import SwiftUI

struct GeneralPage: View {
    let setup: SetupModel
    /// Nil when this build cannot open at login.
    let login: AppDetails.Login?
    let startOnboarding: () -> Void

    var body: some View {
        Form {
            Section {
                if let login {
                    SettingsToggle(title: .ui("settings.login"), isOn: login.isOn)
                        .accessibilityIdentifier("settings.login")
                }
                LabeledContent {
                    Text(ui: "settings.stop.keys")
                } label: {
                    Text(ui: "settings.stop")
                }
                LabeledContent {
                    Button(action: startOnboarding) { Text(ui: "settings.onboarding") }
                        .accessibilityIdentifier("settings.onboarding")
                } label: {
                    Text(ui: "settings.setup")
                }
            } header: {
                Text(ui: "settings.app")
            }
            Section {
                Picker(
                    selection: Binding {
                        setup.choices.confirmation
                    } set: { mode in
                        setup.change { $0.confirmation = mode }
                    }
                ) {
                    ForEach(ConfirmationMode.allCases, id: \.self) { Text(resource: $0.title).tag($0) }
                } label: {
                    Text(ui: "settings.confirmation.label")
                }
                .accessibilityIdentifier("settings.confirmation")
                NoteRow(text: setup.choices.confirmation.note)
            } header: {
                Text(ui: "settings.confirmation")
            }
        }
        // The user can change it in System Settings too.
        .onAppear { login?.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login?.refresh()
        }
    }
}

extension ConfirmationMode {
    var title: LocalizedStringResource {
        switch self {
        case .ask: .ui("confirmation.ask")
        case .auto: .ui("confirmation.auto")
        case .full: .ui("confirmation.full")
        }
    }

    var note: LocalizedStringResource {
        switch self {
        case .ask: .ui("confirmation.ask.note")
        case .auto: .ui("confirmation.auto.note")
        case .full: .ui("confirmation.full.note")
        }
    }
}
