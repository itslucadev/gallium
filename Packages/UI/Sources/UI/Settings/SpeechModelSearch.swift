import Core
import Hearing
import Observation
import SwiftUI

/// The field for a model that Gallium does not offer, and what was found at the address in it.
@MainActor
@Observable
final class SpeechModelSearch {
    enum Phase: Equatable {
        case idle
        case looking
        case found(SpeechModelOffer)
        case refused(SpeechModelRefusal)
    }

    var address = "" {
        didSet { if address != oldValue { clear() } }
    }
    private(set) var phase: Phase
    /// Which of the found ones is meant.
    var variant: SpeechModelOffer.Variant?
    private let control: any SpeechModelControl
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(_ control: any SpeechModelControl, address: String = "", phase: Phase = .idle) {
        self.control = control
        self.address = address
        self.phase = phase
        if case .found(let offer) = phase { variant = offer.variants.first }
    }

    var canLook: Bool { phase != .looking && !address.trimmingCharacters(in: .whitespaces).isEmpty }

    func look() {
        guard canLook else { return }
        phase = .looking
        looking = Task { [address] in
            let result: Phase
            do {
                result = .found(try await control.look(at: address))
            } catch {
                result = .refused(error as? SpeechModelRefusal ?? .problem(.unexpected(detail: "speech model address")))
            }
            // Something else was typed meanwhile.
            guard !Task.isCancelled else { return }
            if case .found(let offer) = result { variant = offer.variants.first }
            phase = result
        }
    }

    /// Takes back what was found; the address stays.
    func clear() {
        looking?.cancel()
        looking = nil
        phase = .idle
        variant = nil
    }

    /// Puts the found one on the list. Returns its name for the settings, nil if that did not work.
    func add() async -> String? {
        guard case .found(let offer) = phase, let variant, offer.fits(variant) else { return nil }
        do {
            let id = try await control.add(variant, of: offer)
            address = ""
            return id
        } catch {
            phase = .refused(error as? SpeechModelRefusal ?? .problem(.unexpected(detail: "speech model")))
            return nil
        }
    }
}

struct SpeechModelSearchSection: View {
    let model: SpeechModelSetup

    var body: some View {
        @Bindable var search = model.search
        Section {
            VStack(alignment: .leading, spacing: Space.hair) {
                HStack {
                    TextField(text: $search.address, prompt: Text(verbatim: "https://huggingface.co/...")) {
                        Text(ui: "speechModel.address")
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit(search.look)
                    .accessibilityIdentifier("speechModel.address")
                    if search.phase == .looking { ProgressView().controlSize(.small) }
                    Button(action: search.look) { Text(ui: "speechModel.look") }
                        .fixedSize()
                        .disabled(!search.canLook)
                        .accessibilityIdentifier("speechModel.look")
                }
                if case .refused(let refusal) = search.phase { ProblemRow(text: Self.message(refusal)) }
            }
            if case .found(let offer) = search.phase { found(offer) }
            NoteRow(text: .ui("speechModel.address.note"))
        } header: {
            Text(ui: "speechModel.address")
        }
    }

    @ViewBuilder private func found(_ offer: SpeechModelOffer) -> some View {
        @Bindable var search = model.search
        if offer.variants.count > 1 {
            Picker(selection: $search.variant) {
                ForEach(offer.variants) { variant in
                    Text(verbatim: "\(variant.name), \(SpeechModelSection.size(variant.size))").tag(Optional(variant))
                }
            } label: {
                Text(ui: "speechModel.variant")
            }
            .accessibilityIdentifier("speechModel.variant")
        }
        LabeledContent {
            HStack {
                Button {
                    model.addFound()
                } label: {
                    Text(ui: "speechModel.download")
                }
                .disabled(search.variant.map { !offer.fits($0) } ?? true)
                .accessibilityIdentifier("speechModel.add")
                Button(action: search.clear) { Text(ui: "speechModel.cancel") }
            }
            .fixedSize()
        } label: {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(verbatim: offer.repository)
                if let variant = search.variant { NoteRow(text: Self.room(variant, offer)) }
                NoteRow(text: Self.license(offer.license))
                NoteRow(text: .ui("speechModel.format \(offer.format)"))
                if let variant = search.variant, !offer.fits(variant) {
                    ProblemRow(text: .ui("localModel.diskFull"))
                }
            }
        }
    }

    private static func room(_ variant: SpeechModelOffer.Variant, _ offer: SpeechModelOffer) -> LocalizedStringResource
    {
        let size = SpeechModelSection.size(variant.size)
        guard let free = offer.freeSpace else { return .ui("speechModel.size \(size)") }
        return .ui("speechModel.room \(size) \(SpeechModelSection.size(free))")
    }

    static func license(_ license: String?) -> LocalizedStringResource {
        license.map { .ui("speechModel.license \($0)") } ?? .ui("speechModel.license.none")
    }

    static func message(_ refusal: SpeechModelRefusal) -> LocalizedStringResource {
        if case .problem(let problem) = refusal { return problem.message }
        return refusal.message ?? Problem.unexpected(detail: "").message
    }
}
