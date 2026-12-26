import AppKit
import Core
import Session
import SwiftUI

/// The orb at the top of the screen. It says something only while there is something to say, shows the two switches while
/// the pointer is over it, and opens a field for typing after a click.
struct PillView: View {
    @Bindable var model: SessionModel
    var keyboard = PillKeyboard()
    private let talkKeys: String
    /// Gallium listens only while the talk key is held.
    private let needsTalkKey: Bool
    @State private var isOpen: Bool
    @State private var isHovered = false
    /// The field is there, whether or not it has the keyboard.
    @State private var isTyping: Bool
    @FocusState private var isFocused: Bool

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    /// How long the switches stay when the pointer slips off.
    private static let leaving = Duration.milliseconds(350)

    init(
        model: SessionModel, keyboard: PillKeyboard = PillKeyboard(), talkKeys: String = "", needsTalkKey: Bool = true,
        isOpen: Bool = false, isTyping: Bool = false
    ) {
        self.model = model
        self.keyboard = keyboard
        self.talkKeys = talkKeys
        self.needsTalkKey = needsTalkKey
        _isOpen = State(initialValue: isOpen)
        _isTyping = State(initialValue: isTyping)
    }

    var body: some View {
        let snapshot = model.snapshot
        let status = PillStatus(snapshot)
        // Without a pointer nobody could find what appears only under it.
        let showsSwitches = isOpen || hasVoiceOver || hasSwitchControl
        let showsStatus = PillStatus.isShown(for: snapshot, isOpen: showsSwitches, wasRead: wasRead)
        let hint = showsStatus ? nil : model.hint?.text(talkKeys: talkKeys, needsKey: needsTalkKey)
        let text = hint ?? status.text
        PillLayout(showsLine: showsStatus || hint != nil || isTyping, showsSwitches: showsSwitches) {
            orb(snapshot.state, status)
        } line: {
            HStack(spacing: 0) {
                Group {
                    if isTyping { field(prompt: showsStatus ? status.text : hint) } else { line(text, status.tone) }
                }
                .frame(width: isTyping ? PillMetrics.typingWidth : PillMetrics.lineWidth(for: text))
                .padding(.leading, 14)
                let action = PillAction(snapshot, hasDraft: isTyping && !model.draft.isEmpty)
                if let action { button(action).padding(.horizontal, 4) } else { Color.clear.frame(width: 14) }
            }
            .fixedSize(horizontal: true, vertical: false)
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
        .task(id: isHovered) {
            guard isOpen, !isHovered, (try? await Task.sleep(for: Self.leaving)) != nil else { return }
            isOpen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            // The user went on in another app. What they have written stays.
            if note.object is PillPanel, model.draft.isEmpty { isTyping = false }
        }
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: status)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: showsStatus)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: hint)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: showsSwitches)
        .animation(reducesMotion ? .easeOut(duration: 0.15) : .move, value: isTyping)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Gallium"))
    }

    /// The answer that says how the request ended was closed.
    private var wasRead: Bool { model.latestAnswer != nil && !model.showsAnswer }

    private func orb(_ state: AppState, _ status: PillStatus) -> some View {
        Button {
            if isTyping { stopTyping() } else { startTyping() }
        } label: {
            OrbView(state: state, isUnable: model.snapshot.isUnable, level: model.level, size: PillMetrics.orb)
                .frame(width: PillMetrics.height, height: PillMetrics.height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(Text(ui: "pill.type"))
        .accessibilityLabel(Text(verbatim: "Gallium"))
        .accessibilityValue(Text(verbatim: status.text))
        .accessibilityHint(Text(ui: "pill.type"))
        .accessibilityIdentifier("pill.orb")
    }

    private func line(_ text: String, _ tone: PillStatus.Tone) -> some View {
        Text(verbatim: text)
            .truncationMode(tone == .transcript ? .head : .tail)
            .id(tone == .transcript ? "transcript" : text)
            .transition(reducesMotion ? .opacity : AnyTransition(.blurReplace))
            .accessibilityLabel(Text(ui: "pill.status"))
            .accessibilityValue(Text(verbatim: text))
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("pill.status")
            .font(.system(size: PillMetrics.fontSize, weight: .medium))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Typing

    /// - Parameter prompt: What Gallium has to say meanwhile.
    private func field(prompt: String?) -> some View {
        TextField(text: $model.draft) { Text(verbatim: prompt ?? LocalizedStringResource.ui("pill.prompt").string) }
            .textFieldStyle(.plain)
            .font(.system(size: PillMetrics.fontSize, weight: .medium))
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit(submit)
            .onExitCommand(perform: stopTyping)
            .accessibilityLabel(Text(ui: "pill.input"))
            .accessibilityIdentifier("pill.input")
    }

    private func startTyping() {
        keyboard.take()
        isTyping = true
    }

    private func stopTyping() {
        model.draft = ""
        endTyping()
    }

    private func submit() {
        guard model.submitDraft() else { return }
        endTyping()
    }

    private func endTyping() {
        isFocused = false
        isTyping = false
        keyboard.release()
    }

    // MARK: The one action

    @ViewBuilder private func button(_ action: PillAction) -> some View {
        switch action {
        case .send:
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.onAmber)
            }
            .buttonStyle(AmberRoundStyle())
            .accessibilityLabel(Text(ui: "pill.send"))
            .help(Text(ui: "pill.send"))
        case .resume:
            SymbolButton(symbol: "play.fill", label: .ui("pill.resume")) { model.send(.resume) }
                .accessibilityIdentifier("pill.resume")
        case .stop:
            SymbolButton(symbol: "stop.fill", label: .ui("pill.stop")) { model.send(.stop) }
                .accessibilityIdentifier("pill.stop")
        case .listenAnyway:
            SymbolButton(symbol: "ear", label: .ui("pill.listenAnyway")) { model.send(.listenDuringCall) }
        case .hearAgain:
            SymbolButton(symbol: "arrow.clockwise", label: .ui("pill.hearAgain")) { model.send(.micOff(false)) }
        }
    }
}

/// What the button at the end of the line does.
enum PillAction: Equatable {
    case send, resume, stop, listenAnyway, hearAgain

    init?(_ snapshot: SessionSnapshot, hasDraft: Bool) {
        if hasDraft {
            self = .send
        } else if snapshot.pauses.contains(.takeover) {
            self = .resume
        } else if [.thinking, .working, .speaking].contains(snapshot.state) {
            self = .stop
        } else if snapshot.pauses.contains(.call), !snapshot.switches.micOff {
            self = .listenAnyway
        } else if case .failed = snapshot.hearing, !snapshot.switches.micOff {
            self = .hearAgain
        } else {
            return nil
        }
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
            // Also while it is switched off and the talk key opens it.
            if isActive {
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
