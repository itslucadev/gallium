import Combine
import Sparkle
import SwiftUI
import UI

/// Finds and installs new versions through Sparkle. Create one at launch and keep it: its creation starts the updater.
///
/// Sparkle asks on the second launch whether to check automatically; until the user agrees, only the menu item checks.
@MainActor @Observable
final class Updates: NSObject {
    private(set) var canCheck = false
    /// A version found in the background that the user has not looked at yet.
    private(set) var waitingVersion: String?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckChanges: AnyCancellable?

    override init() {
        super.init()
        // Without a key no update could be trusted, so a build from source does not look for any.
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else {
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        canCheckChanges = controller.updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] in self?.canCheck = $0 }
    }

    var isAvailable: Bool { controller != nil }

    /// For a switch in the settings. Sparkle stores the choice.
    var checksAutomatically: Bool {
        get {
            access(keyPath: \.checksAutomatically)
            return controller?.updater.automaticallyChecksForUpdates ?? false
        }
        set {
            withMutation(keyPath: \.checksAutomatically) {
                controller?.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    /// Looks for a new version, or brings the one already found to the front.
    func check() {
        controller?.checkForUpdates(nil)
    }
}

extension Updates {
    /// For the settings; nil when this build does not look for updates.
    var details: AppDetails.Updates? {
        guard isAvailable else { return nil }
        return AppDetails.Updates(
            checksAutomatically: Binding {
                self.checksAutomatically
            } set: {
                self.checksAutomatically = $0
            }, canCheck: { self.canCheck }, check: check)
    }
}

extension Updates: @MainActor SPUStandardUserDriverDelegate {
    /// A menu-bar app has no Dock icon, so an update found in the background is also named in the menu.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        waitingVersion = state.userInitiated ? nil : update.displayVersionString
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        waitingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        waitingVersion = nil
    }
}

/// "Check for Updates…" in the menu.
struct UpdateMenuItem: View {
    let updates: Updates

    var body: some View {
        if updates.isAvailable {
            Button {
                updates.check()
            } label: {
                if let version = updates.waitingVersion {
                    Text("menu.install \(version)", tableName: "Updates")
                } else {
                    Text("menu.check", tableName: "Updates")
                }
            }
            .disabled(!updates.canCheck)
            .accessibilityIdentifier("menu.updates")
        }
    }
}
