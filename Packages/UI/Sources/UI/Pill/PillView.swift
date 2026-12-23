import Core
import Session
import SwiftUI

/// The orb at the top of the screen. It says something only while there is something to say, and shows the two switches
/// only while the pointer is over it or after a click.
struct PillView: View {
    let model: SessionModel
    @State private var isOpen: Bool
    @State private var isHovered = false
    /// Counts clicks on the orb, so that each one starts the time anew.
    @State private var clicks = 0

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    /// How long the switches stay when the pointer slips off, and after a click without a pointer over them.
    private static let leaving = Duration.milliseconds(350)
    private static let afterClick = Duration.seconds(4)

    init(model: SessionModel, isOpen: Bool = false) {
        self.model = model
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        let snapshot = model.snapshot
        let status = PillStatus(snapshot)
        // Without a pointer nobody could find what appears only under it.
        let showsSwitches = isOpen || hasVoiceOver || hasSwitchControl
        let showsLine = PillStatus.isShown(for: snapshot, isOpen: showsSwitches, wasRead: wasRead)
        PillLayout(
            lineWidth: showsLine ? PillMetrics.lineWidth(for: status.text) : nil, showsSwitches: showsSwitches
        ) {
            Button {
                isOpen = true
                clicks += 1
            } label: {
                OrbView(state: snapshot.state, level: model.level, size: PillMetrics.orb)
                    .frame(width: PillMetrics.height, height: PillMetrics.height)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "Gallium"))
            .accessibilityValue(Text(verbatim: status.text))
            .accessibilityIdentifier("pill.orb")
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
        // The gaps between the drops belong to it, or the switches would go away on the way to them.
        .contentShape(.rect)
        .onHover { isInside in
            isHovered = isInside
            if isInside { isOpen = true }
        }
        .task(id: Closing(isHovered: isHovered, clicks: clicks)) {
            guard isOpen, !isHovered else { return }
            let wait = clicks > 0 ? Self.afterClick : Self.leaving
            guard (try? await Task.sleep(for: wait)) != nil else { return }
            isOpen = false
            clicks = 0
        }
        .onChange(of: isHovered) { if !isHovered { clicks = 0 } }
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: status)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: showsLine)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: showsSwitches)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Gallium"))
    }

    private struct Closing: Equatable {
        let isHovered: Bool
        let clicks: Int
    }

    /// The answer that says how the request ended was closed.
    private var wasRead: Bool { model.latestAnswer != nil && !model.showsAnswer }

    private func line(_ status: PillStatus) -> some View {
        Text(verbatim: status.text)
            .truncationMode(status.tone == .transcript ? .head : .tail)
            .id(status.tone == .transcript ? "transcript" : status.text)
            .transition(reducesMotion ? .opacity : AnyTransition(.blurReplace))
            .accessibilityLabel(Text(ui: "pill.status"))
            .accessibilityValue(Text(verbatim: status.text))
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("pill.status")
            .font(.system(size: PillMetrics.fontSize, weight: .medium))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func action(_ snapshot: SessionSnapshot) -> some View {
        if snapshot.pauses.contains(.takeover) {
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
            Color.clear.accessibilityHidden(true)
        }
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
