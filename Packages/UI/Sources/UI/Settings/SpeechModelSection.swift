import Core
import Foundation
import Hearing
import Observation
import SwiftUI

/// The list of speech models and what happens to each of them.
@MainActor
@Observable
final class SpeechModelSetup {
    /// Nil until the models told their state.
    private(set) var snapshot: SpeechModelsSnapshot?
    let search: SpeechModelSearch
    private let control: any SpeechModelControl
    private let setup: SetupModel

    init(
        _ control: any SpeechModelControl, setup: SetupModel, snapshot: SpeechModelsSnapshot? = nil,
        search: SpeechModelSearch? = nil
    ) {
        self.search = search ?? SpeechModelSearch(control)
        self.control = control
        self.setup = setup
        self.snapshot = snapshot
    }

    func watch() async { for await snapshot in await control.snapshots() { self.snapshot = snapshot } }

    /// The choice counts for the whole app, which tells the models. A model that is missing is downloaded for it.
    func use(_ id: String) {
        guard let snapshot else { return }
        if id == snapshot.chosen {
            // Once more, after a failure. Nothing changes in the settings, so nobody would tell the models.
            Task { await control.use(id) }
        } else {
            setup.change { $0.speechModel = id == snapshot.standard ? nil : id }
        }
    }

    /// Puts what was found on the list and uses it.
    func addFound() {
        Task {
            guard let id = await search.add() else { return }
            setup.change { $0.speechModel = id }
        }
    }

    /// Also ends a download.
    func delete(_ id: String) {
        guard let snapshot else { return }
        if snapshot.chosen == id {
            let next = snapshot.inUse.flatMap { $0 == id ? nil : $0 } ?? snapshot.standard
            setup.change { $0.speechModel = next == snapshot.standard ? nil : next }
        }
        Task { await control.delete(id) }
    }
}

/// What a row offers and says.
enum SpeechModelRow: Equatable {
    case inUse
    /// Chosen, but nothing listens yet or it is just being loaded.
    case chosen
    /// `canDelete` is false for the standard, and for the one that still understands speech.
    case downloading(Double, canDelete: Bool)
    case ready(canDelete: Bool)
    /// One that the user added can be taken off the list.
    case absent(canDelete: Bool)
    /// Deleting takes away what has arrived.
    case failed(Problem, canDelete: Bool)
    case broken

    init(_ entry: SpeechModelsSnapshot.Entry, in snapshot: SpeechModelsSnapshot) {
        let isChosen = entry.id == snapshot.chosen
        let isStandard = entry.id == snapshot.standard
        self =
            switch entry.state {
            case .downloading(let part): .downloading(part, canDelete: !isStandard)
            case .failed(let problem): .failed(problem, canDelete: !isStandard)
            case .broken: .broken
            case .ready where isChosen: entry.id == snapshot.inUse ? .inUse : .chosen
            case .ready: .ready(canDelete: snapshot.canDelete(entry.id))
            case .absent: isChosen ? .chosen : .absent(canDelete: entry.model.origin != nil)
            }
    }
}

struct SpeechModelSection: View {
    let model: SpeechModelSetup

    var body: some View {
        Section {
            if let snapshot = model.snapshot {
                ForEach(snapshot.entries) { entry in row(entry, SpeechModelRow(entry, in: snapshot), snapshot) }
            }
            NoteRow(text: .ui("speechModel.note"))
        } header: {
            Text(ui: "speechModel.title")
        }
        .task { await model.watch() }
    }

    private func row(
        _ entry: SpeechModelsSnapshot.Entry, _ row: SpeechModelRow, _ snapshot: SpeechModelsSnapshot
    ) -> some View {
        LabeledContent {
            HStack { controls(entry.model, row) }
        } label: {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(verbatim: entry.model.name)
                NoteRow(text: Self.facts(entry.model))
                NoteRow(text: entry.model.note)
                if let problem = Self.problem(row, snapshot) { ProblemRow(text: problem) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speechModel.\(entry.id)")
    }

    @ViewBuilder private func controls(_ item: SpeechModel, _ row: SpeechModelRow) -> some View {
        switch row {
        case .inUse: StatusLabel(text: .ui("speechModel.inUse"), isGood: true)
        case .chosen: Text(ui: "speechModel.chosen").foregroundStyle(.secondary)
        case .downloading(let part, let canDelete):
            ProgressView(value: part).frame(width: 80).tint(.amber).accessibilityHidden(true)
            Text(verbatim: Self.percent(part)).monospacedDigit().foregroundStyle(.secondary)
            if canDelete { delete(item, "speechModel.cancel") }
        case .ready(let canDelete):
            use(item, "speechModel.use")
            if canDelete { delete(item, "speechModel.delete") }
        case .absent(let canDelete):
            use(item, "speechModel.download")
            if canDelete { delete(item, "speechModel.delete") }
        case .failed(_, let canDelete):
            use(item, "next.retry")
            if canDelete { delete(item, "speechModel.delete") }
        case .broken:
            use(item, "next.retry")
            delete(item, "speechModel.delete")
        }
    }

    private func use(_ item: SpeechModel, _ title: String.LocalizationValue) -> some View {
        Button {
            model.use(item.id)
        } label: {
            Text(ui: title)
        }
        .accessibilityIdentifier("speechModel.use.\(item.id)")
    }

    private func delete(_ item: SpeechModel, _ title: String.LocalizationValue) -> some View {
        Button {
            model.delete(item.id)
        } label: {
            Text(ui: title)
        }
        .accessibilityIdentifier("speechModel.delete.\(item.id)")
    }

    private static func percent(_ part: Double) -> String {
        part.formatted(
            .percent.precision(.fractionLength(0)).rounded(rule: .down).locale(InterfaceLanguage.locale))
    }

    static func facts(_ model: SpeechModel) -> LocalizedStringResource {
        if let languages = model.languages { return .ui("speechModel.facts \(size(model.size)) \(languages)") }
        guard let origin = model.origin else { return .ui("speechModel.size \(size(model.size))") }
        let license = SpeechModelSearchSection.license(origin.license).string
        return .ui("speechModel.facts.added \(size(model.size)) \(origin.repository) \(license)")
    }

    static func size(_ bytes: Int) -> String {
        Int64(bytes).formatted(.byteCount(style: .file).locale(InterfaceLanguage.locale))
    }

    static func problem(_ row: SpeechModelRow, _ snapshot: SpeechModelsSnapshot) -> LocalizedStringResource? {
        switch row {
        case .failed(.offline, _): Problem.offline.message
        case .failed(SpeechModelState.diskFull, _): .ui("localModel.diskFull")
        case .failed: .ui("localModel.failed")
        case .broken: .ui("speechModel.broken \(snapshot[snapshot.inUse ?? snapshot.standard]?.model.name ?? "")")
        default: nil
        }
    }
}
