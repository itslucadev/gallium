import Core
import Session
import SwiftUI

/// Orb, line and switches at the top of the screen.
struct PillView: View {
    @Bindable var model: SessionModel
    /// Called after a request was typed, so that the app before gets the keyboard back.
    var releaseKeyboard: () -> Void = {}

    @FocusState private var isTyping: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let snapshot = model.snapshot
        let status = PillStatus(snapshot)
        let isWide = isTyping || !model.draft.isEmpty
        PillLayout(lineWidth: PillMetrics.lineWidth(for: status.text, isTyping: isWide)) {
            OrbView(state: snapshot.state, level: model.level, size: PillMetrics.orb)
        } line: {
            line(status)
        } action: {
            action(snapshot)
        } microphone: {
            SwitchButton(
                isOn: !snapshot.switches.micOff, symbols: ("mic.fill", "mic.slash.fill"),
                label: .ui("switch.microphone"), identifier: "pill.microphone",
                isActive: snapshot.isMicrophoneOpen
            ) { model.send(.micOff(!snapshot.switches.micOff)) }
        } voice: {
            SwitchButton(
                isOn: !snapshot.switches.voiceOff, symbols: ("speaker.wave.2.fill", "speaker.slash.fill"),
                label: .ui("switch.voice"), identifier: "pill.voice"
            ) { model.send(.voiceOff(!snapshot.switches.voiceOff)) }
        }
        .animation(reducesMotion ? nil : .move, value: status)
        .animation(reducesMotion ? nil : .move, value: isWide)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Gallium"))
    }

    private func line(_ status: PillStatus) -> some View {
        ZStack(alignment: .leading) {
            Text(verbatim: status.text)
                .foregroundStyle(status.tone == .invitation ? .secondary : .primary)
                .truncationMode(status.tone == .transcript ? .head : .tail)
                .id(status.tone == .transcript ? "transcript" : status.text)
                .transition(reducesMotion ? .opacity : AnyTransition(.blurReplace))
                .opacity(model.draft.isEmpty ? 1 : 0)
                .accessibilityLabel(Text(ui: "pill.status"))
                .accessibilityValue(Text(verbatim: status.text))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("pill.status")
            TextField(text: $model.draft) { Text(verbatim: "") }
                .textFieldStyle(.plain)
                .focused($isTyping)
                .onSubmit(submit)
                .onExitCommand {
                    model.draft = ""
                    isTyping = false
                    releaseKeyboard()
                }
                .accessibilityLabel(Text(ui: "pill.input"))
                .accessibilityIdentifier("pill.input")
        }
        .font(.system(size: PillMetrics.fontSize, weight: .medium))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func action(_ snapshot: SessionSnapshot) -> some View {
        if !model.draft.isEmpty {
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.onAmber)
            }
            .buttonStyle(AmberRoundStyle())
            .accessibilityLabel(Text(ui: "pill.send"))
            .help(Text(ui: "pill.send"))
        } else if snapshot.pauses.contains(.takeover) {
            SymbolButton(symbol: "play.fill", label: .ui("pill.resume")) { model.send(.resume) }
                .accessibilityIdentifier("pill.resume")
        } else if [.thinking, .working, .speaking].contains(snapshot.state) {
            SymbolButton(symbol: "stop.fill", label: .ui("pill.stop")) { model.send(.stop) }
                .accessibilityIdentifier("pill.stop")
        } else if snapshot.pauses.contains(.call), !snapshot.switches.micOff {
            SymbolButton(symbol: "ear", label: .ui("pill.listenAnyway")) { model.send(.listenDuringCall) }
        } else if case .failed = snapshot.hearing, !snapshot.switches.micOff {
            SymbolButton(symbol: "arrow.clockwise", label: .ui("pill.hearAgain")) { model.send(.micOff(false)) }
        } else {
            // Keeps the capsule even and gives a larger place to click for typing.
            Color.clear.contentShape(.rect).onTapGesture { isTyping = true }.accessibilityHidden(true)
        }
    }

    private func submit() {
        guard model.submitDraft() else { return }
        isTyping = false
        releaseKeyboard()
    }
}

private struct AmberRoundStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: PillMetrics.button, height: PillMetrics.button)
            .background(Color.amber, in: .circle)
            .contentShape(.circle)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.touch, value: configuration.isPressed)
    }
}

/// Mic or voice. Off is a slashed symbol on a solid disc, so it can be told without color.
struct SwitchButton: View {
    let isOn: Bool
    let symbols: (on: String, off: String)
    let label: LocalizedStringResource
    let identifier: String
    /// The microphone is in use right now.
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? symbols.on : symbols.off)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(RoundButtonStyle(size: PillMetrics.button, isSolid: !isOn))
        .overlay(alignment: .topTrailing) {
            if isActive, isOn {
                Circle().fill(Color.amber).frame(width: 6, height: 6).offset(x: -4, y: 4).allowsHitTesting(false)
            }
        }
        .help(Text(resource: isOn ? .ui("switch.turnOff \(label.string)") : .ui("switch.turnOn \(label.string)")))
        .accessibilityLabel(Text(resource: label))
        .accessibilityValue(Text(resource: isOn ? .ui("switch.on") : .ui("switch.off")))
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier(identifier)
    }
}
