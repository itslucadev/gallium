import AppKit
import SwiftUI

/// What the settings show about the app itself. What this build cannot do is nil, and its rows are left out.
@MainActor
public struct AppDetails {
    public struct Login {
        let isOn: Binding<Bool>
        let refresh: () -> Void

        /// `refresh` reads the setting of macOS again.
        public init(isOn: Binding<Bool>, refresh: @escaping () -> Void) {
            self.isOn = isOn
            self.refresh = refresh
        }
    }

    public struct Updates {
        let checksAutomatically: Binding<Bool>
        let canCheck: () -> Bool
        let check: () -> Void

        public init(
            checksAutomatically: Binding<Bool>, canCheck: @escaping () -> Bool, check: @escaping () -> Void
        ) {
            self.checksAutomatically = checksAutomatically
            self.canCheck = canCheck
            self.check = check
        }
    }

    let version: String
    let notices: [LicenseNotice]
    let login: Login?
    let updates: Updates?
    /// Nil takes the icon of the running app; tests have none.
    var icon: NSImage?

    public init(
        version: String = "", notices: [LicenseNotice] = [], login: Login? = nil, updates: Updates? = nil
    ) {
        self.version = version
        self.notices = notices
        self.login = login
        self.updates = updates
    }
}
