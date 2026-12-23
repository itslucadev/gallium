import Hearing
import SwiftUI

/// Reading a few sentences aloud.
struct EnrollmentView: View {
    let model: EnrollmentModel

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
        .onDisappear { if model.isRunning { model.cancel() } }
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
            Text(verbatim: sentence)
                .font(.system(size: 19, weight: .medium))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .id(number)
                .transition(.opacity)
            Text(resource: hint?.text ?? .ui("enroll.read"))
                .font(.system(size: 12, weight: hint == nil ? .regular : .medium))
                .foregroundStyle(hint == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.amberInk))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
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
