import Core
import LocalModel
import Observation
import SwiftUI

/// The switch for the local model and what its download does.
@MainActor
@Observable
final class LocalModelSetup {
    private(set) var state: LocalModelState
    private let control: any LocalModelControl
    private let setup: SetupModel

    init(_ control: any LocalModelControl, setup: SetupModel, state: LocalModelState = .absent) {
        self.control = control
        self.setup = setup
        self.state = state
    }

    /// The choice counts for the whole app, which tells the model.
    var isOn: Bool {
        get { setup.choices.usesLocalModel }
        set { setup.change { $0.usesLocalModel = newValue } }
    }

    /// Without the decision model nobody checks the steps, so it would do nothing.
    var hasKey: Bool { setup.savedKeys.contains(.openRouter) }

    func watch() async { for await state in await control.states() { self.state = state } }

    func tryAgain() { Task { await control.setOn(true) } }

    func delete() {
        isOn = false
        Task { await control.remove() }
    }
}

struct LocalModelSection: View {
    @Bindable var model: LocalModelSetup

    var body: some View {
        Section {
            SettingsToggle(title: .ui("localModel.toggle"), note: .ui("localModel.note"), isOn: $model.isOn)
                .disabled(!model.hasKey && !model.isOn)
                .accessibilityIdentifier("localModel.toggle")
            if !model.hasKey { ProblemRow(text: .ui("localModel.needsKey")) }
            files
            NoteRow(text: .ui("localModel.license"))
        } header: {
            Text(ui: "localModel.title")
        }
        .task { await model.watch() }
    }

    @ViewBuilder private var files: some View {
        switch model.state {
        case .absent: EmptyView()
        case .downloading(let part):
            row {
                ProgressView(value: part).frame(width: 120).tint(.amber).accessibilityHidden(true)
                Text(
                    ui:
                        "localModel.loading \(part.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down)))"
                )
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        case .ready:
            row {
                StatusLabel(text: .ui("localModel.ready"), isGood: true)
                Button(action: model.delete) { Text(ui: "localModel.delete") }
                    .accessibilityIdentifier("localModel.delete")
            }
        case .failed(let problem):
            row(Self.text(of: problem)) {
                Button(action: model.tryAgain) { Text(ui: "next.retry") }
                    .disabled(!model.isOn)
                    .accessibilityIdentifier("localModel.retry")
                Button(action: model.delete) { Text(ui: "localModel.delete") }
            }
        }
    }

    private func row(
        _ problem: LocalizedStringResource? = nil, @ViewBuilder _ content: () -> some View
    ) -> some View {
        LabeledContent {
            HStack { content() }
        } label: {
            RowLabel(title: .ui("localModel.files"), problem: problem)
        }
    }

    static func text(of problem: Problem) -> LocalizedStringResource {
        switch problem {
        case .offline: problem.message
        case LocalModelState.diskFull: .ui("localModel.diskFull")
        default: .ui("localModel.failed")
        }
    }
}
