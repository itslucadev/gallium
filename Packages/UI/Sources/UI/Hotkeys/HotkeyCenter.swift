import AppKit
import Carbon.HIToolbox
import Core
import Observation
import Session
import Store

/// What a global shortcut does.
enum HotkeyAction: UInt32, CaseIterable, Sendable {
    case talk = 1
    case micOff, voiceOff
    /// Never registered: `ConfirmationKeys` watches for it while Gallium asks.
    case agree

    /// The ones the user can change.
    static let configurable: [HotkeyAction] = [.talk, .micOff, .voiceOff]

    var setting: WritableKeyPath<AppSettings, Hotkey>? {
        switch self {
        case .talk: \.talkHotkey
        case .micOff: \.micOffHotkey
        case .voiceOff: \.voiceOffHotkey
        case .agree: nil
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .talk: .ui("hotkey.talk")
        case .micOff: .ui("hotkey.micOff")
        case .voiceOff: .ui("hotkey.voiceOff")
        case .agree: .ui("hotkey.agree")
        }
    }
}

/// Why a shortcut does not work, or may do something else as well.
enum HotkeyConflict: Equatable, Sendable {
    /// Another shortcut of Gallium.
    case gallium(HotkeyAction)
    /// macOS uses it, for example to switch the keyboard layout.
    case system
    case otherApp

    var text: LocalizedStringResource {
        switch self {
        case .gallium(let action): .ui("hotkey.conflict.gallium \(action.title.string)")
        case .system: .ui("hotkey.conflict.system")
        case .otherApp: .ui("hotkey.conflict.app")
        }
    }
}

/// The system side of global shortcuts.
@MainActor
protocol HotkeyRegistrar: AnyObject {
    /// `isDown` is false when the key is let go.
    var pressed: (HotkeyAction, _ isDown: Bool) -> Void { get set }
    /// False if another app holds the shortcut.
    func register(_ hotkey: Hotkey, for action: HotkeyAction) -> Bool
    func unregister(_ action: HotkeyAction)
    func isUsedBySystem(_ hotkey: Hotkey) -> Bool
}

/// Registers the shortcuts from the settings and turns them into commands.
@MainActor
@Observable
final class HotkeyCenter {
    /// Yes to a confirmation. Two modifiers, so that nobody presses it by accident.
    nonisolated static let agree = Hotkey(keyCode: UInt16(kVK_Return), modifiers: [.command, .option])

    private(set) var conflicts: [HotkeyAction: HotkeyConflict] = [:]
    /// Set while the user records a new shortcut; the old ones must not fire then.
    var isRecording = false { didSet { if isRecording != oldValue { apply() } } }

    private(set) var hotkeys: [HotkeyAction: Hotkey] = [:]
    @ObservationIgnored private let settings: any SettingsStore
    @ObservationIgnored private let registrar: any HotkeyRegistrar
    @ObservationIgnored private let model: SessionModel
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private let confirmationKeys: any ConfirmationKeys
    @ObservationIgnored private let isKeyDown: (UInt16) -> Bool
    @ObservationIgnored private var asked: UUID?
    @ObservationIgnored private var isTalking = false
    /// The user's own hand pressed the talk keys during the current confirmation.
    @ObservationIgnored private var wasTalkSeen = false
    /// Whether the shortcut for yes works right now.
    private(set) var canAgree = false

    init(
        settings: any SettingsStore, registrar: any HotkeyRegistrar, model: SessionModel,
        confirmationKeys: any ConfirmationKeys,
        isKeyDown: @escaping (UInt16) -> Bool = { CGEventSource.keyState(.hidSystemState, key: $0) }
    ) {
        self.settings = settings
        self.registrar = registrar
        self.model = model
        self.confirmationKeys = confirmationKeys
        self.isKeyDown = isKeyDown
        read(settings.current)
        registrar.pressed = { [weak self] in self?.pressed($0, isDown: $1) }
        confirmationKeys.agreed = { [weak self] in self?.agree() }
        confirmationKeys.talkPressed = { [weak self] in self?.wasTalkSeen = true }
    }

    func start() {
        apply()
        following = Task { [weak self, settings] in
            for await settings in settings.changes() {
                guard let self else { return }
                if read(settings) { apply() }
            }
        }
        followConfirmation()
    }

    isolated deinit {
        following?.cancel()
        confirmationKeys.stop()
        for action in HotkeyAction.configurable { registrar.unregister(action) }
    }

    func set(_ hotkey: Hotkey, for action: HotkeyAction) {
        guard let setting = action.setting else { return }
        nonisolated(unsafe) let path = setting
        settings.update { $0[keyPath: path] = hotkey }
        if read(settings.current) { apply() }
    }

    func name(of action: HotkeyAction) -> String {
        (hotkeys[action] ?? Self.agree).displayName
    }

    @discardableResult
    private func read(_ settings: AppSettings) -> Bool {
        let new = Dictionary(
            uniqueKeysWithValues: HotkeyAction.configurable.compactMap { action in
                action.setting.map { (action, settings[keyPath: $0]) }
            })
        defer { hotkeys = new }
        return new != hotkeys
    }

    private func apply() {
        var conflicts: [HotkeyAction: HotkeyConflict] = [:]
        for action in HotkeyAction.configurable { registrar.unregister(action) }
        guard !isRecording else { return }
        var used: [(Hotkey, HotkeyAction)] = [(Self.agree, .agree)]
        for action in HotkeyAction.configurable {
            guard let hotkey = hotkeys[action] else { continue }
            if let other = used.first(where: { $0.0 == hotkey })?.1 {
                conflicts[action] = .gallium(other)
                continue
            }
            used.append((hotkey, action))
            if !registrar.register(hotkey, for: action) {
                conflicts[action] = .otherApp
            } else if registrar.isUsedBySystem(hotkey) {
                conflicts[action] = .system
            }
        }
        self.conflicts = conflicts
        if asked != nil { canAgree = confirmationKeys.start(talk: hotkeys[.talk]) }
    }

    /// The keys are watched only as long as the question is there.
    private func followConfirmation() {
        let id = withObservationTracking {
            model.snapshot.confirmation?.id
        } onChange: { [weak self] in
            Task { @MainActor in self?.followConfirmation() }
        }
        guard id != asked else { return }
        asked = id
        wasTalkSeen = false
        guard id != nil else {
            canAgree = false
            return confirmationKeys.stop()
        }
        canAgree = confirmationKeys.start(talk: hotkeys[.talk])
        // Held talk keys make a spoken yes count, so a program must not hold them for the user.
        if isTalking, !isTalkKeyDown { talk(false) }
    }

    /// The key itself too: a shortcut such as F5 has no modifiers.
    private var isTalkKeyDown: Bool {
        guard let hotkey = hotkeys[.talk] else { return false }
        return isKeyDown(hotkey.keyCode) && hotkey.modifiers.areDown(isKeyDown)
    }

    private func agree() {
        guard !isRecording, let confirmation = model.snapshot.confirmation else { return }
        model.agree(to: confirmation.id)
    }

    private func talk(_ isDown: Bool) {
        if isDown, model.snapshot.confirmation != nil {
            defer { wasTalkSeen = false }
            guard wasTalkSeen else { return }
        }
        isTalking = isDown
        model.send(.talk(isDown))
    }

    private func pressed(_ action: HotkeyAction, isDown: Bool) {
        switch action {
        case .talk: talk(isDown)
        case .micOff: if isDown { model.send(.micOff(!model.snapshot.switches.micOff)) }
        case .voiceOff: if isDown { model.send(.voiceOff(!model.snapshot.switches.voiceOff)) }
        case .agree: break
        }
    }
}

/// Global shortcuts through the system's own service. Needs no permission and sees no other keys.
@MainActor
final class SystemHotkeyRegistrar: HotkeyRegistrar {
    private static let signature: OSType = 0x4761_6C6C  // Gall

    var pressed: (HotkeyAction, Bool) -> Void = { _, _ in }
    private var registered: [HotkeyAction: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    init() {
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &id)
                let isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let number = id.id
                nonisolated(unsafe) let owner = context
                // Hot keys are delivered on the main thread.
                MainActor.assumeIsolated {
                    let registrar = Unmanaged<SystemHotkeyRegistrar>.fromOpaque(owner).takeUnretainedValue()
                    if let action = HotkeyAction(rawValue: number) { registrar.pressed(action, isDown) }
                }
                return noErr
            }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        for reference in registered.values { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ hotkey: Hotkey, for action: HotkeyAction) -> Bool {
        unregister(action)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(hotkey.keyCode), hotkey.modifiers.carbon,
            EventHotKeyID(signature: Self.signature, id: action.rawValue), GetEventDispatcherTarget(),
            OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else { return false }
        registered[action] = reference
        return true
    }

    func unregister(_ action: HotkeyAction) {
        if let reference = registered.removeValue(forKey: action) { UnregisterEventHotKey(reference) }
    }

    func isUsedBySystem(_ hotkey: Hotkey) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else {
            return false
        }
        return entries.contains { entry in
            entry[kHISymbolicHotKeyEnabled] as? Bool == true
                && entry[kHISymbolicHotKeyCode] as? Int == Int(hotkey.keyCode)
                && entry[kHISymbolicHotKeyModifiers] as? Int == Int(hotkey.modifiers.carbon)
        }
    }
}
