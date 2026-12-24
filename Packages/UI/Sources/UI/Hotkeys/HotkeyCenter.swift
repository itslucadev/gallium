import AppKit
import Carbon.HIToolbox
import Core
import Hearing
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

    /// When it is active, if not always.
    var note: LocalizedStringResource? { self == .talk ? .ui("hotkey.talk.note") : nil }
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
///
/// The talk key is registered only while it has a use: Gallium listens only while it is held, the microphone is switched
/// off, the user dictates into another app, or Gallium asks something. A short yes is too short for voice ID, so the key
/// must be there for it. The rest of the time other apps get the keys.
@MainActor
@Observable
final class HotkeyCenter {
    /// Yes to a confirmation. Two modifiers, so that nobody presses it by accident.
    nonisolated static let agree = Hotkey(keyCode: UInt16(kVK_Return), modifiers: [.command, .option])

    private(set) var conflicts: [HotkeyAction: HotkeyConflict] = [:]
    /// Set while the user records a new shortcut; the old ones must not fire then.
    var isRecording = false { didSet { if isRecording != oldValue { apply() } } }

    private(set) var hotkeys: [HotkeyAction: Hotkey] = [:]
    private var listening = SetupChoices().listening
    /// What the system knows right now.
    @ObservationIgnored private var registered: [HotkeyAction: Hotkey] = [:]
    @ObservationIgnored private var isTalkActive = false
    @ObservationIgnored private let settings: any SettingsStore
    @ObservationIgnored private let registrar: any HotkeyRegistrar
    @ObservationIgnored private let model: SessionModel
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private let confirmationKeys: any ConfirmationKeys
    @ObservationIgnored private let isKeyDown: (UInt16) -> Bool
    @ObservationIgnored private let isKeyDownInSession: (UInt16) -> Bool
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private let workspace: NotificationCenter
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var asked: UUID?
    @ObservationIgnored private var isTalking = false
    @ObservationIgnored private var holding: Task<Void, Never>?
    /// The user's own hand pressed the talk keys during the current confirmation.
    @ObservationIgnored private var wasTalkSeen = false
    /// Whether the shortcut for yes works right now.
    private(set) var canAgree = false

    /// - Parameters:
    ///   - isKeyDown: Whether a real key is down.
    ///   - isKeyDownInSession: The same with keys that other apps press.
    ///   - interval: How often a held talk key is looked at, in case nobody tells that it went up.
    init(
        settings: any SettingsStore, registrar: any HotkeyRegistrar, model: SessionModel,
        confirmationKeys: any ConfirmationKeys,
        isKeyDown: @escaping (UInt16) -> Bool = { CGEventSource.keyState(.hidSystemState, key: $0) },
        isKeyDownInSession: @escaping (UInt16) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: $0) },
        checkingEvery interval: Duration = .milliseconds(250),
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.settings = settings
        self.registrar = registrar
        self.model = model
        self.confirmationKeys = confirmationKeys
        self.isKeyDown = isKeyDown
        self.isKeyDownInSession = isKeyDownInSession
        self.interval = interval
        self.workspace = workspace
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
        followSession()
        // The key goes up unseen then.
        observers = [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification].map {
            workspace.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.letGo() }
            }
        }
    }

    isolated deinit {
        following?.cancel()
        holding?.cancel()
        for observer in observers { workspace.removeObserver(observer) }
        confirmationKeys.stop()
        for action in HotkeyAction.configurable { registrar.unregister(action) }
    }

    func set(_ hotkey: Hotkey, for action: HotkeyAction) {
        guard let setting = action.setting else { return }
        nonisolated(unsafe) let path = setting
        settings.update { $0[keyPath: path] = hotkey }
        if read(settings.current) { apply() }
    }

    /// Gallium hears only while the talk key is held.
    var needsTalkKey: Bool { listening == .whileKeyHeld || model.snapshot.switches.micOff }

    func name(of action: HotkeyAction) -> String {
        (hotkeys[action] ?? Self.agree).displayName
    }

    @discardableResult
    private func read(_ settings: AppSettings) -> Bool {
        let new = Dictionary(
            uniqueKeysWithValues: HotkeyAction.configurable.compactMap { action in
                action.setting.map { (action, settings[keyPath: $0]) }
            })
        let mode = settings.listening.flatMap(ListeningMode.init) ?? SetupChoices().listening
        defer { (hotkeys, listening) = (new, mode) }
        return new != hotkeys || mode != listening
    }

    private func apply() {
        // Once it is not registered, nobody tells that it goes up.
        if isTalking, isRecording || registered[.talk] != hotkeys[.talk] { endTalk() }
        // A held one stays until it goes up.
        if !isTalking { isTalkActive = isTalkUseful }

        var conflicts: [HotkeyAction: HotkeyConflict] = [:]
        var wanted: [HotkeyAction: Hotkey] = [:]
        var used: [(Hotkey, HotkeyAction)] = [(Self.agree, .agree)]
        for action in HotkeyAction.configurable where !isRecording && (action != .talk || isTalkActive) {
            guard let hotkey = hotkeys[action] else { continue }
            if let other = used.first(where: { $0.0 == hotkey })?.1 {
                conflicts[action] = .gallium(other)
                continue
            }
            used.append((hotkey, action))
            wanted[action] = hotkey
        }
        // Only what changed: a key that is down right now would fire again.
        for (action, hotkey) in registered where wanted[action] != hotkey {
            registrar.unregister(action)
            registered[action] = nil
        }
        guard !isRecording else { return }
        for (action, hotkey) in wanted {
            if registered[action] == nil, registrar.register(hotkey, for: action) { registered[action] = hotkey }
            if registered[action] == nil {
                conflicts[action] = .otherApp
            } else if registrar.isUsedBySystem(hotkey) {
                conflicts[action] = .system
            }
        }
        self.conflicts = conflicts
        if asked != nil { canAgree = confirmationKeys.start(talk: hotkeys[.talk]) }
    }

    private var isTalkUseful: Bool {
        needsTalkKey || model.snapshot.confirmation != nil || model.snapshot.question != nil
            || model.snapshot.pauses.contains(.dictation)
    }

    private func updateTalkKey() {
        if !isTalking, isTalkActive != isTalkUseful { apply() }
    }

    private func followSession() {
        let id = withObservationTracking {
            _ = isTalkUseful
            return model.snapshot.confirmation?.id
        } onChange: { [weak self] in
            Task { @MainActor in self?.followSession() }
        }
        updateTalkKey()
        followConfirmation(id)
    }

    /// The keys are watched only as long as the question is there.
    private func followConfirmation(_ id: UUID?) {
        guard id != asked else { return }
        asked = id
        wasTalkSeen = false
        guard id != nil else {
            canAgree = false
            return confirmationKeys.stop()
        }
        canAgree = confirmationKeys.start(talk: hotkeys[.talk])
        // Held talk keys make a spoken yes count, so a program must not hold them for the user.
        if isTalking, !isTalkKeyDown { letGo() }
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

    private func beginTalk() {
        guard isTalkActive else { return }
        if model.snapshot.confirmation != nil {
            defer { wasTalkSeen = false }
            guard wasTalkSeen else { return }
        }
        isTalking = true
        model.send(.talk(true))
        watchHeldKey()
    }

    private func endTalk() {
        holding?.cancel()
        guard isTalking else { return }
        isTalking = false
        model.send(.talk(false))
    }

    private func letGo() {
        endTalk()
        updateTalkKey()
    }

    /// A key-up can get lost, and then the microphone would stay open.
    private func watchHeldKey() {
        holding?.cancel()
        guard let key = hotkeys[.talk]?.keyCode else { return }
        // Pressed by the user or by another app. If neither shows, only the key-up can end it.
        let isDown = isKeyDown(key) ? isKeyDown : isKeyDownInSession
        guard isDown(key) else { return }
        holding = Task { [weak self, interval] in
            while (try? await Task.sleep(for: interval)) != nil, !Task.isCancelled {
                if !isDown(key) {
                    self?.letGo()
                    return
                }
            }
        }
    }

    private func pressed(_ action: HotkeyAction, isDown: Bool) {
        switch action {
        case .talk: if isDown { beginTalk() } else { letGo() }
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
