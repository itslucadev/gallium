import AVFoundation
import AppKit
import ApplicationServices
import Core
import PermissionFlow

public enum PermissionStatus: Sendable, Equatable {
    case granted, missing
    /// macOS does not say, and asks by itself when the permission is needed.
    case unknown
}

/// Reads permissions and leads the user to granting them.
@MainActor
public protocol PermissionSource: AnyObject {
    /// Never causes a system prompt.
    func status(of permission: Permission) -> PermissionStatus
    /// Shows the system prompt or the right page of System Settings. `frame` is where the user clicked, on the screen.
    func request(_ permission: Permission, from frame: CGRect?) async
    /// Closes everything that was opened to help.
    func finish()
}

/// The real permissions of this app.
@MainActor
public final class SystemPermissionSource: PermissionSource {
    private let requestSystemAudio: (@Sendable () async -> Void)?
    private lazy var flow = PermissionFlow.makeController(
        configuration: PermissionFlowConfiguration(
            requiredAppURLs: [Bundle.main.bundleURL], promptForAccessibilityTrust: false))

    /// `requestSystemAudio` makes macOS ask for the sound of other apps, usually by opening the capture for a moment.
    /// Without it the question comes when Gallium first needs that sound.
    public init(requestSystemAudio: (@Sendable () async -> Void)? = nil) {
        self.requestSystemAudio = requestSystemAudio
    }

    public func status(of permission: Permission) -> PermissionStatus {
        switch permission {
        case .accessibility: AXIsProcessTrusted() ? .granted : .missing
        case .screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .missing
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? .granted : .missing
        // There is no public way to ask without a prompt.
        case .systemAudio: .unknown
        }
    }

    public func request(_ permission: Permission, from frame: CGRect?) async {
        switch permission {
        case .accessibility: flow.authorize(pane: .accessibility, sourceFrameInScreen: frame)
        case .screenRecording: flow.authorize(pane: .screenRecording, sourceFrameInScreen: frame)
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                // After a no, macOS does not ask again.
                flow.authorize(pane: .microphone, sourceFrameInScreen: frame)
            }
        case .systemAudio: await requestSystemAudio?()
        }
    }

    public func finish() { flow.closePanel() }
}

/// Permissions for tests and previews.
@MainActor
public final class FakePermissionSource: PermissionSource {
    public var statuses: [Permission: PermissionStatus]
    public private(set) var requests: [Permission] = []
    public private(set) var finishes = 0

    public init(_ statuses: [Permission: PermissionStatus] = [:]) {
        self.statuses = statuses
    }

    public func status(of permission: Permission) -> PermissionStatus { statuses[permission] ?? .missing }
    public func request(_ permission: Permission, from frame: CGRect?) async { requests.append(permission) }
    public func finish() { finishes += 1 }
}
