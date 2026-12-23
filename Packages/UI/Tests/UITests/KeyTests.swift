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
    private let settings = FakeSettingsStore()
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
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands == (isReallyDown ? [.talk(true)] : [.talk(true), .talk(false)]))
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
