import Core
import Foundation

/// A global shortcut.
public struct Hotkey: Sendable, Codable, Equatable {
    public struct Modifiers: OptionSet, Sendable, Codable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// Virtual key code: the physical key, whatever the keyboard layout.
    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Everything the user can set, except secrets. A new field needs a default and a line in `init(from:)`.
///
/// Choices whose types belong to other modules are kept as plain text, nil until the user chose. `App` translates them.
public struct AppSettings: Sendable, Codable, Equatable {
    public var switches = Switches()
    /// Control-Option-Space.
    public var talkHotkey = Hotkey(keyCode: 49, modifiers: [.control, .option])
    /// Control-Option-M.
    public var micOffHotkey = Hotkey(keyCode: 46, modifiers: [.control, .option])
    /// Control-Option-V.
    public var voiceOffHotkey = Hotkey(keyCode: 9, modifiers: [.control, .option])

    /// The main model: which provider, and its name for the model.
    public var provider: String?
    public var model: String?
    /// The own address for a model, also while another provider is chosen.
    public var customAddress: URL?
    public var voice: String?
    /// When the microphone is open. Without a choice always (ADR 0002).
    public var listening: String?
    /// When Gallium asks before risky steps.
    public var confirmation: String?
    /// A small model on this Mac does single steps. It is downloaded for that.
    public var usesLocalModel = false
    /// The model that understands speech.
    public var speechModel: String?
    public var isOnboardingFinished = false
    /// The step to go on with after a restart.
    public var onboardingStep: String?
    /// Seen as granted at some time, so that a revoked one can be named.
    public var grantedPermissions: Set<Permission> = []

    public init() {}

    /// Fields that are missing, damaged or unknown to this version keep their default and do not affect the others.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, or fallback: Value) -> Value {
            (try? values.decodeIfPresent(Value.self, forKey: key)) ?? fallback
        }
        switches = read(.switches, or: switches)
        talkHotkey = read(.talkHotkey, or: talkHotkey)
        micOffHotkey = read(.micOffHotkey, or: micOffHotkey)
        voiceOffHotkey = read(.voiceOffHotkey, or: voiceOffHotkey)
        provider = read(.provider, or: nil)
        model = read(.model, or: nil)
        customAddress = read(.customAddress, or: nil)
        voice = read(.voice, or: nil)
        listening = read(.listening, or: nil)
        confirmation = read(.confirmation, or: nil)
        usesLocalModel = read(.usesLocalModel, or: false)
        speechModel = read(.speechModel, or: nil)
        isOnboardingFinished = read(.isOnboardingFinished, or: false)
        onboardingStep = read(.onboardingStep, or: nil)
        // One by one, so that a permission of a newer version does not hide the known ones.
        let names = read(.grantedPermissions, or: [String]())
        grantedPermissions = Set(names.compactMap(Permission.init))
    }
}

/// Keeps the settings across restarts.
public protocol SettingsStore: Sendable {
    var current: AppSettings { get }
    /// Changes and saves in one step.
    func update(_ change: @Sendable (inout AppSettings) -> Void)
    /// The current settings first, then every change. Each caller gets its own stream.
    func changes() -> AsyncStream<AppSettings>
}
