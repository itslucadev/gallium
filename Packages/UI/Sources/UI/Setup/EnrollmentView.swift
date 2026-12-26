import Hearing
import SwiftUI

/// Reading a few sentences aloud.
struct EnrollmentView: View {
    let model: EnrollmentModel
    let session: SessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            switch model.phase {
            case .idle:
                if model.microphones.isEmpty {
                    start("enroll.start", .primary)
                } else {
                    enrolled
                }
            case .preparing(let progress):
                VStack(alignment: .leading, spacing: Space.small) {
                    Text(ui: "enroll.preparing").font(.system(size: 13))
                    ProgressView(value: progress).tint(.amber)
                }
                cancel
            case .reading(let sentence, let number, let count, let hint):
                reading(sentence, number, count, hint)
                if let language = model.skippable { skip(language) }
                cancel
            case .finished(let microphone):
                Label {
                    Text(ui: "enroll.finished \(microphone.name)")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.amberInk)
                }
                .font(.system(size: 13, weight: .medium))
                start("enroll.again", .secondary)
            case .failed(let problem):
                CheckLine(check: .failed(problem.message))
                start("enroll.again", .secondary)
            }
        }
        .animation(.move, value: model.phase)
        .task { await model.load() }
        .onChange(of: model.isRunning, initial: true) { session.isTeaching = model.isRunning }
        .onDisappear {
            if model.isRunning { model.cancel() }
            session.isTeaching = false
        }
    }

    private func start(_ label: String.LocalizationValue, _ kind: CapsuleButtonStyle.Kind) -> some View {
        Button {
            model.start(in: InterfaceLanguage.language)
        } label: {
            Text(ui: label)
        }
        .buttonStyle(CapsuleButtonStyle(kind: kind))
        .accessibilityIdentifier("enroll.start")
    }

    private var cancel: some View {
        Button(action: model.cancel) { Text(ui: "enroll.cancel") }.buttonStyle(.quiet).padding(.leading, -Space.small)
    }

    /// For someone who speaks only one of the two languages, with what it costs.
    private func skip(_ language: Locale.Language) -> some View {
        let isGerman = language.languageCode?.identifier == "de"
        return VStack(alignment: .leading, spacing: Space.hair) {
            Button(action: model.skipLanguage) { Text(ui: isGerman ? "enroll.skip.german" : "enroll.skip.english") }
                .buttonStyle(.quiet)
                .padding(.leading, -Space.small)
                .accessibilityIdentifier("enroll.skip")
            Text(ui: "enroll.skip.note")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reading(_ sentence: String, _ number: Int, _ count: Int, _ hint: EnrollmentHint?) -> some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            HStack(spacing: 5) {
                ForEach(1...count, id: \.self) { index in
                    Capsule().fill(index < number ? Color.amber : .primary.opacity(index == number ? 0.35 : 0.12))
                        .frame(height: 4)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(ui: "enroll.progress \(number) \(count)"))
            Text(marked(sentence))
                .font(.system(size: 19, weight: .medium))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .animation(.easeOut(duration: 0.2), value: model.words)
                .accessibilityLabel(Text(verbatim: sentence))
                .id(number)
                .transition(.opacity)
            HStack(spacing: Space.small) {
                VoiceBars(level: session.level, isActive: model.isSpeaking)
                Text(resource: feedback(hint))
                    .font(.system(size: 12, weight: isNews(hint) ? .medium : .regular))
                    .foregroundStyle(isNews(hint) ? AnyShapeStyle(Color.amberInk) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("enroll.feedback")
            }
            .animation(.touch, value: model.isSpeaking)
            .animation(.touch, value: model.isPraised)
        }
        .padding(Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
    }

    /// The words that were understood take the color of the orb.
    private func marked(_ sentence: String) -> AttributedString {
        var text = AttributedString()
        for (index, word) in EnrollmentSentences.words(in: sentence).enumerated() {
            var part = AttributedString(index == 0 ? word : " " + word)
            if index < model.words { part.foregroundColor = .amberInk }
            text += part
        }
        return text
    }

    /// What happens right now comes before what was wrong, or a hint would stay while the sentence goes well.
    private func feedback(_ hint: EnrollmentHint?) -> LocalizedStringResource {
        if model.isSpeaking { return .ui("enroll.hearing") }
        if model.words > 0 { return .ui("enroll.goOn") }
        if let hint { return hint.text }
        return model.isPraised ? .ui("enroll.good") : .ui("enroll.read")
    }

    private func isNews(_ hint: EnrollmentHint?) -> Bool {
        model.isSpeaking || model.words > 0 || model.isPraised || hint != nil
    }

    private var enrolled: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            VStack(spacing: 0) {
                ForEach(model.microphones) { microphone in
                    HStack {
                        Label {
                            Text(verbatim: microphone.name)
                        } icon: {
                            Image(systemName: "waveform")
                        }
                        Spacer()
                        Button {
                            Task { await model.forget(microphone) }
                        } label: {
                            Text(ui: "enroll.delete")
                        }
                        .buttonStyle(.quiet)
                        .accessibilityLabel(Text(ui: "enroll.delete.label \(microphone.name)"))
                    }
                    .font(.system(size: 13))
                    .padding(.leading, Space.medium)
                    .padding(.trailing, Space.hair)
                    .frame(height: 40)
                }
            }
            .group()
            start("enroll.again", .secondary)
        }
    }
}

/// How loud the microphone is, so that the user sees at once whether it works.
private struct VoiceBars: View {
    let level: OrbLevel
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// The middle ones reach higher, as in a voice.
    private static let shares: [CGFloat] = [0.45, 0.75, 1, 0.7, 0.5]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            HStack(spacing: 2.5) {
                ForEach(Self.shares.indices, id: \.self) { index in
                    Capsule().frame(width: 3, height: height(index))
                }
            }
            .animation(reducesMotion ? nil : .easeOut(duration: 0.09), value: level.value)
        }
        .foregroundStyle(isActive ? AnyShapeStyle(Color.amber) : AnyShapeStyle(.tertiary))
        .frame(width: 26, height: 18)
        .accessibilityHidden(true)
    }

    private func height(_ index: Int) -> CGFloat { 3 + 15 * CGFloat(level.value) * Self.shares[index] }
}
