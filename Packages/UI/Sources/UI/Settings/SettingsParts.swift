import AppKit
import Store
import SwiftUI

/// Rows that belong together, with a title above and an explanation below.
struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringResource
    var footer: LocalizedStringResource?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text(resource: title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }.group()
            if let footer {
                Text(resource: footer)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A title and a sentence over something larger than a row.
struct SettingsBlock<Content: View>: View {
    let title: LocalizedStringResource
    let text: LocalizedStringResource?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text(resource: title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if let text {
                Text(resource: text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
    }
}

struct SettingsDivider: View {
    var body: some View { Divider().padding(.leading, Space.medium) }
}

struct SettingsLine<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    var body: some View {
        HStack {
            Text(resource: title)
            Spacer(minLength: Space.medium)
            content.foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .padding(.horizontal, Space.medium)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

struct SettingsToggle: View {
    let title: LocalizedStringResource
    let text: LocalizedStringResource
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(resource: title).font(.system(size: 13))
                    Text(resource: text).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.medium)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(.amber)
        .padding(.horizontal, Space.medium)
        .padding(.vertical, 10)
    }
}

/// A shortcut, its conflict if there is one, and a way to record another.
struct HotkeyRow: View {
    let center: HotkeyCenter
    let action: HotkeyAction
    @State private var recording: Any?

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(resource: action.title).font(.system(size: 13))
                if let note = action.note {
                    Text(resource: note)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let conflict = center.conflicts[action] {
                    Text(resource: conflict.text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.amberInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.medium)
            Button {
                recording == nil ? record() : stop()
            } label: {
                Text(
                    verbatim: recording == nil
                        ? center.name(of: action) : LocalizedStringResource.ui("hotkey.press").string
                )
                .monospacedDigit()
            }
            .buttonStyle(.secondary)
            .accessibilityLabel(Text(ui: "hotkey.change \(action.title.string)"))
            .accessibilityValue(Text(verbatim: center.name(of: action)))
            .accessibilityIdentifier("hotkey.\(action)")
        }
        .padding(.horizontal, Space.medium)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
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
