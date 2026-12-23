import AppKit
import Core
import Observation

/// Follows all permissions and notices when one is taken away.
@MainActor
@Observable
final class PermissionModel {
    private(set) var statuses: [Permission: PermissionStatus] = [:]
    /// Granted once, missing now.
    private(set) var revoked: [Permission] = []
    /// The one the user is granting right now.
    private(set) var requested: Permission?

    @ObservationIgnored private let source: any PermissionSource
    @ObservationIgnored private let store: any SetupStore
    @ObservationIgnored private var watching: Task<Void, Never>?

    init(source: any PermissionSource, store: any SetupStore) {
        self.source = source
        self.store = store
        refresh()
    }

    isolated deinit { watching?.cancel() }

    /// macOS sends no notification for a changed permission, so it has to be read again and again. That is cheap.
    func watch(every interval: Duration = .seconds(1)) {
        watching?.cancel()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func refresh() {
        var new: [Permission: PermissionStatus] = [:]
        for permission in Permission.allCases { new[permission] = source.status(of: permission) }
        if let requested, new[requested] == .granted {
            self.requested = nil
            source.finish()
        }
        let granted = Permission.allCases.filter { new[$0] == .granted }
        let known = store.current.grantedPermissions
        if !Set(granted).isSubset(of: known) {
            store.update { $0.grantedPermissions.formUnion(granted) }
        }
        let lost = Permission.allCases.filter { known.contains($0) && new[$0] == .missing }
        // Only real changes, because every write redraws the views.
        if statuses != new { statuses = new }
        if revoked != lost { revoked = lost }
    }

    /// The user does not want to hear about it any more.
    func forgetRevoked(_ permission: Permission) {
        store.update { $0.grantedPermissions.remove(permission) }
        refresh()
    }

    func request(_ permission: Permission, from frame: CGRect? = nil) {
        if requested != nil { source.finish() }
        requested = permission
        Task {
            await source.request(permission, from: frame)
            if statuses[permission] == .unknown { requested = nil }
            refresh()
        }
    }

    func stopHelping() {
        requested = nil
        source.finish()
    }

    /// The first one that is still missing.
    var next: Permission? { Permission.allCases.first { statuses[$0] == .missing } }
    /// Without these two Gallium can neither see nor act.
    var canAct: Bool { statuses[.accessibility] == .granted && statuses[.screenRecording] == .granted }

    /// Starts Gallium again. Screen Recording often counts only after that.
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}
