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
        case .systemAudio: SystemAudioPermission.status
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
        case .systemAudio:
            if SystemAudioPermission.wasDenied {
                // After a no, macOS does not ask again.
                SystemAudioPermission.openSettings()
            } else {
                await requestSystemAudio?()
            }
        }
    }

    public func finish() { flow.closePanel() }
}

/// Whether Gallium may record the sound of other apps. macOS knows, but has no public call for it. If this one is gone in
/// a later macOS, the status is unknown and the question still comes when Gallium first needs the sound.
enum SystemAudioPermission {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int

    private static let preflight: Preflight? = {
        let path = "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC"
        guard let library = dlopen(path, RTLD_NOW), let symbol = dlsym(library, "TCCAccessPreflight") else {
            return nil
        }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    /// 0 is a yes, 1 a no; anything else means that nobody was asked yet.
    private static var answer: Int? { preflight?("kTCCServiceAudioCapture" as CFString, nil) }

    static var status: PermissionStatus {
        switch answer {
        case nil: .unknown
        case 0: .granted
        default: .missing
        }
    }

    static var wasDenied: Bool { answer == 1 }

    @MainActor static func openSettings() {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")
            .map { _ = NSWorkspace.shared.open($0) }
    }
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
