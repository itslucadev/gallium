import Hearing
import Session
import SwiftUI

struct ListeningPage: View {
    let session: SessionModel
    let setup: SetupModel
    let speechModels: SpeechModelSetup
    let enrollment: EnrollmentModel
    let hotkeys: HotkeyCenter
    @State private var isTeaching = false

    var body: some View {
        let isMicrophoneOff = session.snapshot.switches.micOff
        Form {
            Section {
                Picker(
                    selection: Binding {
                        setup.choices.listening
                    } set: { mode in
                        setup.change { $0.listening = mode }
                    }
                ) {
                    RowLabel(title: .ui("mode.always"), note: .ui("mode.always.note")).tag(ListeningMode.always)
                    RowLabel(title: .ui("mode.key"), note: .ui("mode.key.note")).tag(ListeningMode.whileKeyHeld)
                } label: {
                    Text(ui: "settings.mode")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .tint(.amber)
                .accessibilityIdentifier("settings.mode")
                ShortcutRow(
                    center: hotkeys, action: .talk, title: HotkeyAction.talk.title,
                    note: TalkKeyUse(listening: setup.choices.listening, isMicrophoneOff: isMicrophoneOff).note)
            } header: {
                Text(ui: "settings.mode")
            }
            Section {
                SettingsToggle(
                    title: .ui("settings.microphone"), note: .ui("settings.microphone.text"),
                    isOn: Binding {
                        !session.snapshot.switches.micOff
                    } set: {
                        session.send(.micOff(!$0))
                    }
                )
                .accessibilityIdentifier("settings.microphone")
                ShortcutRow(center: hotkeys, action: .micOff, title: .ui("hotkey.title"))
            } header: {
                Text(ui: "switch.microphone")
            }
            voiceID
            SpeechModelSection(model: speechModels)
            SpeechModelSearchSection(model: speechModels)
        }
        .task { await enrollment.load() }
        .sheet(isPresented: $isTeaching) { EnrollmentSheet(enrollment: enrollment, session: session) }
    }

    private var voiceID: some View {
        Section {
            if enrollment.microphones.isEmpty {
                LabeledContent {
                    teach("voiceID.start")
                } label: {
                    Text(ui: "voiceID.none")
                }
            }
            ForEach(enrollment.microphones) { microphone in
                LabeledContent {
                    HStack {
                        Button(role: .destructive) {
                            Task { await enrollment.forget(microphone) }
                        } label: {
                            Text(ui: "enroll.delete")
                        }
                        .accessibilityLabel(Text(ui: "enroll.delete.label \(microphone.name)"))
                        if microphone == enrollment.microphones.last { teach("voiceID.again") }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(verbatim: microphone.name)
                        if enrollment.outdated.contains(microphone) { NoteRow(text: .ui("voiceID.outdated")) }
                    }
                }
            }
            // A voiceprint that could not be deleted. What goes wrong while teaching is shown in the sheet.
            if !isTeaching, case .failed(let problem) = enrollment.phase { ProblemRow(text: problem.message) }
            NoteRow(text: enrollment.microphones.isEmpty ? .ui("voiceID.everyone") : .ui("voiceID.enrolled"))
        } header: {
            Text(ui: "settings.voiceID")
        }
    }

    private func teach(_ label: String.LocalizationValue) -> some View {
        Button {
            isTeaching = true
        } label: {
            Text(ui: label)
        }
        .accessibilityIdentifier("enroll.start")
    }
}

/// What the talk key is good for right now.
enum TalkKeyUse: Equatable {
    /// Gallium listens only while it is held.
    case held
    case microphoneOff
    case resting

    init(listening: ListeningMode, isMicrophoneOff: Bool) {
        self = listening == .whileKeyHeld ? .held : isMicrophoneOff ? .microphoneOff : .resting
    }

    var note: LocalizedStringResource {
        switch self {
        case .held: .ui("talk.held")
        case .microphoneOff: .ui("talk.micOff")
        case .resting: .ui("talk.resting")
        }
    }
}

/// Reading the sentences aloud. It begins at once, and closing it leaves nothing behind.
struct EnrollmentSheet: View {
    let enrollment: EnrollmentModel
    let session: SessionModel
    /// Off only in pictures for review.
    var startsAtOnce = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Text(ui: "voiceID.title").font(.headline)
            EnrollmentView(model: enrollment, session: session)
            if !enrollment.isRunning {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Text(ui: isFinished ? "onboarding.finish" : "card.close")
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("enroll.close")
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        // The way out while the sentences are read is the button of `EnrollmentView`; esc does the same.
        .background {
            Button(role: .cancel) {
                dismiss()
            } label: {
                Text(ui: "enroll.cancel")
            }
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onAppear { if startsAtOnce, !enrollment.isRunning { enrollment.start(in: InterfaceLanguage.language) } }
        .onChange(of: enrollment.phase) { if enrollment.phase == .idle { dismiss() } }
        .onDisappear { Self.end(enrollment, session) }
    }

    private var isFinished: Bool { if case .finished = enrollment.phase { true } else { false } }

    /// Stops listening for sentences and forgets how far they went.
    static func end(_ enrollment: EnrollmentModel, _ session: SessionModel) {
        enrollment.cancel()
        session.isTeaching = false
        // Cancelled right after the last sentence, the model has not read the new voiceprint yet.
        Task { await enrollment.load() }
    }
}
