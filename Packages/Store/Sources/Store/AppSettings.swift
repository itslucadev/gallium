import Core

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
public struct AppSettings: Sendable, Codable, Equatable {
    public var switches = Switches()
    /// Control-Option-Space.
    public var talkHotkey = Hotkey(keyCode: 49, modifiers: [.control, .option])
    /// Control-Option-M.
    public var micOffHotkey = Hotkey(keyCode: 46, modifiers: [.control, .option])
    /// Control-Option-V.
    public var voiceOffHotkey = Hotkey(keyCode: 9, modifiers: [.control, .option])

    public init() {}

    /// Fields missing in older versions keep their default.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switches = try values.decodeIfPresent(Switches.self, forKey: .switches) ?? switches
        talkHotkey = try values.decodeIfPresent(Hotkey.self, forKey: .talkHotkey) ?? talkHotkey
        micOffHotkey = try values.decodeIfPresent(Hotkey.self, forKey: .micOffHotkey) ?? micOffHotkey
        voiceOffHotkey = try values.decodeIfPresent(Hotkey.self, forKey: .voiceOffHotkey) ?? voiceOffHotkey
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
