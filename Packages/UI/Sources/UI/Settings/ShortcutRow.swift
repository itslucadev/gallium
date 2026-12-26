import AppKit
import Store
import SwiftUI

/// A shortcut as a row of a form. A conflict takes the place of the note.
struct ShortcutRow: View {
    let center: HotkeyCenter
    let action: HotkeyAction
    let title: LocalizedStringResource
    var note: LocalizedStringResource?

    var body: some View {
        LabeledContent {
            ShortcutRecorder(center: center, action: action)
        } label: {
            RowLabel(title: title, note: note, problem: center.conflicts[action]?.text)
        }
    }
}

/// Shows a shortcut and records another one; macOS has no control for it.
struct ShortcutRecorder: View {
    let center: HotkeyCenter
    let action: HotkeyAction
    @State private var recording: Any?

    var body: some View {
        Button {
            recording == nil ? record() : stop()
        } label: {
            if recording == nil {
                Text(verbatim: center.name(of: action))
            } else {
                Text(ui: "hotkey.press").foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(Text(ui: "hotkey.change \(action.title.string)"))
        .accessibilityValue(Text(verbatim: center.name(of: action)))
        .accessibilityIdentifier("hotkey.\(action)")
        .onDisappear(perform: stop)
    }

    private func record() {
        guard !center.isRecording else { return }
        center.isRecording = true
        recording = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let hotkey = Hotkey(keyCode: event.keyCode, modifiers: Hotkey.Modifiers(event.modifierFlags))
            MainActor.assumeIsolated {
                if event.keyCode == 53, hotkey.modifiers.isEmpty { return stop() }
                guard hotkey.isAllowed else { return NSSound.beep() }
                center.set(hotkey, for: action)
                stop()
            }
            return nil
        }
    }

    private func stop() {
        guard let recording else { return }
        NSEvent.removeMonitor(recording)
        self.recording = nil
        center.isRecording = false
    }
}
