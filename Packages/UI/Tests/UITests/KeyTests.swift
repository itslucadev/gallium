import Core
import Foundation
import Session
import Store
import Testing

@testable import UI

@MainActor
struct HotkeyTests {
    private let registrar = FakeRegistrar()
    private let settings = FakeSettingsStore()

    @Test func theDefaultsAreRegistered() async {
        let (_, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model)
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
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model)
        center.start()
        #expect(center.conflicts == [.talk: .system, .micOff: .otherApp])
        center.set(defaults.talkHotkey, for: .voiceOff)
        #expect(center.conflicts[.voiceOff] == .gallium(.talk))
        #expect(settings.current.voiceOffHotkey == defaults.talkHotkey)
    }

    @Test func nothingFiresWhileAShortcutIsRecorded() async {
        let (_, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model)
        center.start()
        center.isRecording = true
        #expect(registrar.registered.isEmpty)
        center.isRecording = false
        #expect(registrar.registered.count == 3)
    }

    @Test func shortcutsSendCommands() async {
        let (controller, model) = await session(showing: SessionSnapshot())
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model)
        center.start()
        registrar.pressed(.talk, true)
        #expect(await eventually { controller.commands == [.talk(true)] })
        registrar.pressed(.talk, false)
        #expect(await eventually { controller.commands.count == 2 })
        registrar.pressed(.voiceOff, true)
        registrar.pressed(.voiceOff, false)
        #expect(await eventually { controller.commands == [.talk(true), .talk(false), .voiceOff(true)] })
    }

    @Test func yesNeedsTheRealKeysAndAMoment() async throws {
        let confirmation = Core.Confirmation(kind: .send, target: "Send")
        let (controller, model) = await session(showing: SessionSnapshot())
        var isDown = false
        let center = HotkeyCenter(settings: settings, registrar: registrar, model: model, isKeyDown: { _ in isDown })
        center.start()
        #expect(registrar.registered[.agree] == nil)

        controller.show(SessionSnapshot(state: .working, confirmation: confirmation))
        #expect(await eventually { registrar.registered[.agree] != nil })
        isDown = true
        registrar.pressed(.agree, true)  // too early
        try await Task.sleep(for: .milliseconds(650))
        isDown = false
        registrar.pressed(.agree, true)  // sent by a program
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.commands.isEmpty)
        isDown = true
        registrar.pressed(.agree, true)
        #expect(await eventually { controller.commands == [.confirm(confirmation.id, true)] })

        controller.show(SessionSnapshot())
        #expect(await eventually { registrar.registered[.agree] == nil })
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
