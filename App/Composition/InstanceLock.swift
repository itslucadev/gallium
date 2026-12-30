import Foundation

/// Two Galliums would hear and do everything twice. The lock belongs to the process, so it is free again however the
/// process ends.
enum InstanceLock {
    static let file = URL.applicationSupportDirectory.appending(path: "Gallium/instance.lock")

    /// False if another instance keeps running. One that is just quitting, as after a restart for a permission, gets
    /// some time.
    static func take(_ file: URL = file, waiting patience: Duration = .seconds(6)) async -> Bool {
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let giveUp = ContinuousClock.now + patience
        while true {
            // Never closed. Agents that Gallium starts do not inherit it.
            let descriptor = open(
                file.path(percentEncoded: false), O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
            // Any other failure says nothing about a second instance and must not keep Gallium from starting.
            if descriptor >= 0 || errno != EWOULDBLOCK { return true }
            guard ContinuousClock.now < giveUp else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
