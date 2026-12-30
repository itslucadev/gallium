import AppKit
import Core
import CoreGraphics
import Foundation
import Session
import Store
import Testing

@testable import UI

@MainActor
struct HotkeyTests {
    private let registrar = FakeRegistrar()
    /// With the talk key always active.
    private let settings = FakeSettingsStore(.whileKeyHeld)
    private let keys = FakeConfirmationKeys()

    @Test func theDefaultsAreRegistered() async {
        let (_, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        #expect(registrar.registered.count == 3)
        #expect(center.conflicts.isEmpty)
        #expect(center.name(of: .micOff) == "⌃⌥M")
    }

    @Test func conflictsAreNamed() async {
        let (_, model) = await session(showing: SessionSnapshot())
        let defaults = AppSettings()
        registrar.usedBySystem = [defaults.talkHotkey]
        registrar.taken = [defaults.micOffHotkey]
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        #expect(center.conflicts == [.talk: .system, .micOff: .otherApp])
        center.set(defaults.talkHotkey, for: .voiceOff)
        #expect(center.conflicts[.voiceOff] == .gallium(.talk))
        #expect(settings.current.voiceOffHotkey == defaults.talkHotkey)
    }

    @Test func nothingFiresWhileAShortcutIsRecorded() async {
        let (_, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        center.isRecording = true
        #expect(registrar.registered.isEmpty)
        center.isRecording = false
        #expect(registrar.registered.count == 3)
    }

    @Test func shortcutsSendCommands() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        registrar.pressed(.talk, true)
        #expect(await eventually { controller.commands == [.talk(true)] })
        registrar.pressed(.talk, false)
        #expect(await eventually { controller.commands.count == 2 })
        registrar.pressed(.voiceOff, true)
        registrar.pressed(.voiceOff, false)
        #expect(await eventually { controller.commands == [.talk(true), .talk(false), .voiceOff(true)] })
    }

    @Test func theKeysForYesAreWatchedOnlyDuringAConfirmation() async throws {
        let confirmation = Core.Confirmation(kind: .send, target: "Send")
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        #expect(!keys.isWatching && !center.canAgree)

        controller.show(SessionSnapshot(state: .working, confirmation: confirmation))
        #expect(await eventually { center.canAgree })
        #expect(registrar.registered[.agree] == nil)
        // The service for shortcuts does not know who pressed, so it can never say yes.
        model.sawTarget(of: confirmation.id)
        try await Task.sleep(for: .milliseconds(650))
        registrar.pressed(.agree, true)
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        keys.agreed()
        #expect(await eventually { controller.commands == [.confirm(confirmation.id, true)] })

        controller.show(SessionSnapshot())
        #expect(await eventually { !keys.isWatching && !center.canAgree })
    }

    @Test func withoutThePermissionTheShortcutForYesIsOff() async {
        keys.isAllowed = false
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        controller.show(SessionSnapshot(state: .working, confirmation: Core.Confirmation(kind: .pay, target: "Pay")))
        #expect(await eventually { keys.attempts > 0 })
        #expect(!center.canAgree)
    }

    /// Held talk keys make a spoken yes count, so they need the same care.
    @Test func duringAConfirmationOnlyTheUsersOwnTalkKeysCount() async throws {
        let (controller, model) = await session(
            showing: SessionSnapshot(state: .working, confirmation: Core.Confirmation(kind: .pay, target: "Pay")))
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, confirmationKeys: keys)
        center.start()
        registrar.pressed(.talk, true)
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        keys.talkPressed()
        registrar.pressed(.talk, true)
        #expect(await eventually { controller.commands == [.talk(true)] })
    }

    /// F5 alone, nothing down; the default with only its modifiers down; the default held for real.
    @Test(
        arguments: [
            (Hotkey(keyCode: 96, modifiers: []), [], false), (AppSettings().talkHotkey, [59, 58], false),
            (AppSettings().talkHotkey, [59, 58, 49], true),
        ] as [(Hotkey, Set<UInt16>, Bool)])
    func talkKeysHeldByAProgramAreLetGoWhenAConfirmationAppears(
        hotkey: Hotkey, down: Set<UInt16>, isReallyDown: Bool
    ) async throws {
        settings.update { $0.talkHotkey = hotkey }
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(
            settings: settings, registrar: registrar, model: model, confirmationKeys: keys,
            isKeyDown: { down.contains($0) })
        center.start()
        registrar.pressed(.talk, true)
        controller.show(SessionSnapshot(state: .working, confirmation: Core.Confirmation(kind: .pay, target: "Pay")))
        #expect(await eventually { keys.isWatching })
        if isReallyDown {
            #expect(await eventually { controller.commands == [.talk(true)] })
            #expect(await eventually { controller.commands == [.talk(true)] })
            try await Task.sleep(for: .milliseconds(30))
            #expect(controller.commands == [.talk(true)])
        } else {
            #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
        }
    }

    @Test func aShortcutMustNotTakeAwayALetter() {
        #expect(!Hotkey(keyCode: 0, modifiers: []).isAllowed)
        #expect(!Hotkey(keyCode: 0, modifiers: [.option, .shift]).isAllowed)
        #expect(Hotkey(keyCode: 0, modifiers: [.control]).isAllowed)
        #expect(Hotkey(keyCode: 96, modifiers: []).isAllowed)
    }

    @Test func returnAloneIsNeverAYes() {
        #expect(HotkeyCenter.agree.modifiers.contains([.command, .option]))
    }
}

/// When the talk key is ours and when other apps get it.
@MainActor
struct TalkKeyTests {
    private nonisolated static let talk = AppSettings().talkHotkey
    private let registrar = FakeRegistrar()
    private let keys = FakeConfirmationKeys()
    private let keyboard = FakeKeyboard()
    private let workspace = NotificationCenter()

    private func center(_ settings: FakeSettingsStore, _ model: SessionModel) -> HotkeyCenter {
        let center = HotkeyCenter(
            settings: settings, registrar: registrar, model: model, confirmationKeys: keys,
            isKeyDown: { [keyboard] in keyboard.down.contains($0) },
            isKeyDownInSession: { [keyboard] in keyboard.pressedByPrograms.contains($0) },
            checkingEvery: .milliseconds(5), workspace: workspace)
        center.start()
        return center
    }

    private var isRegistered: Bool { registrar.registered[.talk] != nil }

    private func press() {
        keyboard.down = [59, 58, 49]
        registrar.pressed(.talk, true)
    }

    private func letGo() {
        keyboard.down = []
        registrar.pressed(.talk, false)
    }

    @Test func inTheModeWhileHeldItIsAlwaysActive() async {
        for isOff in [false, true] {
            let (_, model) = await session(showing: SessionSnapshot(switches: Switches(micOff: isOff)))
            let center = center(FakeSettingsStore(.whileKeyHeld), model)
            #expect(isRegistered && center.needsTalkKey)
        }
    }

    @Test func handsFreeItBelongsToOtherApps() async {
        let (_, model) = await session(showing: SessionSnapshot())
        for settings in [FakeSettingsStore(), FakeSettingsStore(.always)] {
            let center = center(settings, model)
            #expect(!isRegistered && !center.needsTalkKey)
            #expect(registrar.registered.count == 2)
        }
    }

    @Test func handsFreeItFollowsTheMicrophoneSwitch() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.always), model)
        controller.show(SessionSnapshot(switches: Switches(micOff: true)))
        #expect(await eventually { isRegistered })
        #expect(center.needsTalkKey)
        controller.show(SessionSnapshot())
        #expect(await eventually { !isRegistered })
        // Registering again a key that is down would press it once more.
        #expect(registrar.registrations[.micOff] == 1)
    }

    /// Without it nobody could talk to Gallium while another app has the microphone.
    @Test func handsFreeItIsActiveDuringADictation() async throws {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.always), model)
        controller.show(SessionSnapshot(state: .paused, hearing: .ready, pauses: [.dictation]))
        #expect(await eventually { isRegistered })
        #expect(!center.needsTalkKey)
        press()
        controller.show(SessionSnapshot())
        #expect(await eventually { model.snapshot.pauses.isEmpty })
        try await Task.sleep(for: .milliseconds(30))
        #expect(isRegistered, "a held key stays until it goes up")
        letGo()
        #expect(await eventually { !isRegistered })
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
    }

    @Test func itFollowsTheMode() async {
        let (_, model) = await session(showing: SessionSnapshot())
        let settings = FakeSettingsStore(.always)
        let center = center(settings, model)
        settings.update { $0.listening = "whileKeyHeld" }
        #expect(await eventually { isRegistered && center.needsTalkKey })
        settings.update { $0.listening = "always" }
        #expect(await eventually { !isRegistered && !center.needsTalkKey })
    }

    @Test(arguments: [
        SessionSnapshot(state: .working, confirmation: Core.Confirmation(kind: .send, target: "Send")),
        SessionSnapshot(state: .working, question: "Which Anna?"),
    ])
    func handsFreeItIsActiveWhileGalliumAsks(_ asking: SessionSnapshot) async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.always), model)
        controller.show(asking)
        #expect(await eventually { isRegistered })
        // The voice alone can answer as well.
        #expect(!center.needsTalkKey)
        keys.talkPressed()
        press()
        #expect(await eventually { controller.commands == [.talk(true)] })
        letGo()
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
        controller.show(SessionSnapshot())
        #expect(await eventually { !isRegistered })
    }

    @Test func aForgedPressDoesNotCountDuringAConfirmationHandsFree() async throws {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.always), model)
        controller.show(
            SessionSnapshot(state: .working, confirmation: Core.Confirmation(kind: .send, target: "Send")))
        #expect(await eventually { isRegistered && keys.isWatching })
        registrar.pressed(.talk, true)
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        withExtendedLifetime(center) {}
    }

    /// Without the registration nobody would tell that the key went up.
    @Test func aHeldKeyStaysOursUntilItGoesUp() async throws {
        let (controller, model) = await session(showing: SessionSnapshot(switches: Switches(micOff: true)))
        let center = center(FakeSettingsStore(.always), model)
        press()
        controller.show(SessionSnapshot())
        #expect(await eventually { !center.needsTalkKey })
        try await Task.sleep(for: .milliseconds(30))
        #expect(isRegistered)
        letGo()
        #expect(await eventually { !isRegistered })
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
    }

    @Test func changingTheModeWhileHeldEndsWithTheKey() async throws {
        let (controller, model) = await session(showing: SessionSnapshot())
        let settings = FakeSettingsStore(.whileKeyHeld)
        let center = center(settings, model)
        press()
        settings.update { $0.listening = "always" }
        #expect(await eventually { !center.needsTalkKey })
        #expect(isRegistered)
        letGo()
        #expect(await eventually { !isRegistered && controller.commands == [.talk(true), .talk(false)] })
    }

    @Test func recordingAShortcutLetsTheKeyGo() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.whileKeyHeld), model)
        press()
        center.isRecording = true
        #expect(!isRegistered)
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
        center.isRecording = false
        #expect(isRegistered)
    }

    @Test func anotherShortcutLetsTheOldOneGo() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.whileKeyHeld), model)
        press()
        center.set(Hotkey(keyCode: 96, modifiers: []), for: .talk)
        #expect(registrar.registered[.talk]?.keyCode == 96)
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
    }

    @Test func aLostKeyUpIsNoticed() async throws {
        let (controller, model) = await session(showing: SessionSnapshot(switches: Switches(micOff: true)))
        let center = center(FakeSettingsStore(.always), model)
        press()
        #expect(await eventually { controller.commands == [.talk(true)] })
        try await Task.sleep(for: .milliseconds(40))
        #expect(controller.commands == [.talk(true)])
        keyboard.down = [59, 58]
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
        // The one that comes late after all says nothing new.
        registrar.pressed(.talk, false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(controller.commands.count == 2)
        withExtendedLifetime(center) {}
    }

    /// Tools that press shortcuts for the user do not move a real key.
    @Test func aKeyPressedByAnotherAppIsHeldUntilThatAppLetsGo() async throws {
        let (controller, model) = await session(showing: SessionSnapshot(switches: Switches(micOff: true)))
        let center = center(FakeSettingsStore(.always), model)
        keyboard.pressedByPrograms = [49]
        registrar.pressed(.talk, true)
        #expect(await eventually { controller.commands == [.talk(true)] })
        try await Task.sleep(for: .milliseconds(40))
        #expect(controller.commands == [.talk(true)])
        keyboard.pressedByPrograms = []
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
        withExtendedLifetime(center) {}
    }

    @Test(arguments: [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification])
    func sleepAndAnotherUserLetTheKeyGo(_ name: Notification.Name) async {
        let (controller, model) = await session(showing: SessionSnapshot(switches: Switches(micOff: true)))
        let center = center(FakeSettingsStore(.always), model)
        press()
        workspace.post(name: name, object: nil)
        #expect(await eventually { controller.commands == [.talk(true), .talk(false)] })
        withExtendedLifetime(center) {}
    }

    @Test func onlyAnActiveKeyHasAConflict() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let settings = FakeSettingsStore(.always)
        settings.update { $0.voiceOffHotkey = Self.talk }
        let center = center(settings, model)
        #expect(center.conflicts.isEmpty)
        controller.show(SessionSnapshot(switches: Switches(micOff: true)))
        #expect(await eventually { center.conflicts == [.voiceOff: .gallium(.talk)] })
        controller.show(SessionSnapshot())
        #expect(await eventually { center.conflicts.isEmpty })
        #expect(registrar.registered[.voiceOff] == Self.talk)
    }

    @Test func aKeyOfAnotherAppIsNamedOnlyWhileActive() async {
        registrar.taken = [Self.talk]
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = center(FakeSettingsStore(.always), model)
        #expect(center.conflicts.isEmpty)
        controller.show(SessionSnapshot(switches: Switches(micOff: true)))
        #expect(await eventually { center.conflicts == [.talk: .otherApp] })
    }

    /// The key-up must never overtake the press.
    @Test func quickPressesArriveInOrder() async {
        let slow = SlowController()
        let model = SessionModel(session: slow)
        for _ in 0..<5 {
            model.send(.talk(true))
            model.send(.talk(false))
        }
        #expect(await eventually { slow.finished.count == 10 })
        #expect(slow.finished == (0..<10).map { .talk($0.isMultiple(of: 2)) })
    }
}

/// The events are made but never posted.
struct KeyVerdictTests {
    private static let talk = AppSettings().talkHotkey
    private static let bothDown: Set<UInt16> = [55, 58]

    private func event(
        _ code: UInt16 = 36, _ flags: CGEventFlags = [.maskCommand, .maskAlternate], pid: Int64 = 0,
        isRepeat: Bool = false
    ) throws -> CGEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
        event.flags = flags
        event.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return event
    }

    private func verdict(_ event: CGEvent, down: Set<UInt16> = bothDown) -> KeyVerdict {
        KeyVerdict.of(event, talk: Self.talk) { down.contains($0) }
    }

    @Test func theUsersOwnKeysCount() throws {
        #expect(verdict(try event()) == .agree)
        // On the right side too, and with Caps Lock on.
        #expect(verdict(try event(36, [.maskCommand, .maskAlternate, .maskAlphaShift]), down: [54, 61]) == .agree)
    }

    @Test func aKeyThatGalliumPressesNeverReachesItsOwnFields() throws {
        let own = try #require(NSEvent(cgEvent: try event(0, [], pid: Int64(getpid()))))
        let user = try #require(NSEvent(cgEvent: try event(0, [])))
        #expect(InputOrigin.isOwnKey(own))
        #expect(!InputOrigin.isOwnKey(user))
    }

    @Test func aPressMadeByAProgramIsDropped() throws {
        #expect(verdict(try event(pid: 4711)) == .drop)
        let marked = try event()
        marked.setIntegerValueField(.eventSourceUserData, value: 1)
        #expect(verdict(marked) == .drop)
    }

    @Test(arguments: [[], [55], [58]] as [Set<UInt16>])
    func bothModifiersMustReallyBeDown(_ down: Set<UInt16>) throws {
        #expect(verdict(try event(), down: down) == .drop)
    }

    @Test func aHeldKeyIsNotAYes() throws { #expect(verdict(try event(isRepeat: true)) == .drop) }

    @Test func otherKeysAreLeftAlone() throws {
        #expect(verdict(try event(36, [])) == .pass)
        #expect(verdict(try event(36, [.maskCommand])) == .pass)
        #expect(verdict(try event(36, [.maskCommand, .maskAlternate, .maskShift])) == .pass)
        #expect(verdict(try event(0)) == .pass)
    }

    @Test func forgedTalkKeysAreDropped() throws {
        let flags: CGEventFlags = [.maskControl, .maskAlternate]
        #expect(verdict(try event(49, flags), down: [59, 58]) == .talk)
        #expect(verdict(try event(49, flags, isRepeat: true), down: [59, 58]) == .pass)
        #expect(verdict(try event(49, flags, pid: 4711), down: [59, 58]) == .drop)
        #expect(verdict(try event(49, flags), down: []) == .drop)
    }
}

@MainActor
struct EscapeTests {
    @Test func onlyTwoQuickPressesCount() {
        var presses = DoublePress()
        let results = [1, 2, 2.4, 2.5].map { presses.press(at: $0) }
        #expect(results == [false, false, true, false])
    }

    @Test func onceSaysNoAndTwiceStops() async {
        let confirmation = Core.Confirmation(kind: .pay, target: "Pay")
        let (controller, model) = await session(
            showing: SessionSnapshot(state: .working, confirmation: confirmation))
        let watcher = EscapeWatcher(model: model)
        watcher.pressed(at: 1)
        #expect(await eventually { controller.commands == [.confirm(confirmation.id, false)] })
        watcher.pressed(at: 1.3)
        #expect(await eventually { controller.commands.contains(.stop) })
    }
}
