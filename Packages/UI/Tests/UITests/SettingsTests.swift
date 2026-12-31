import AppKit
import Core
import Foundation
import Hearing
import LocalModel
import Models
import Session
import Store
import SwiftUI
import Synchronization
import Testing
import Voice

@testable import UI

@MainActor
struct SettingsTests {
    // MARK: Places

    @Test func arrowKeysWalkThroughEverySectionAndStopAtTheEnds() {
        var walked = [SettingsSection.general]
        while let next = walked.last?.neighbor(.down) { walked.append(next) }
        #expect(walked == [.general, .listening, .voice, .model, .privacy, .about])
        while let next = walked.last?.neighbor(.up) { walked.append(next) }
        #expect(walked.last == .general)
        #expect(SettingsSection.voice.neighbor(.left) == nil)
        #expect(SettingsSection.voice.neighbor(.right) == nil)
    }

    @Test func aKeyIsEnteredWhereItsServiceIs() {
        #expect(SettingsSection.holding("ElevenLabs") == .voice)
        #expect(SettingsSection.holding("OpenRouter") == .model)
        #expect(SettingsSection.holding(ModelProvider.custom.name) == .model)
    }

    @Test func aSectionAlwaysBeginsWithItsFirstPage() {
        let place = SettingsPlace()
        place.section = .about
        place.path = [.list]
        // Also when it is open already, as from the menu.
        place.section = .about
        #expect(place.path.isEmpty)
    }

    @Test func cardsAndMenuLeadToTheRightPage() async {
        let source = FakePermissionSource()
        let interface = interface(permissions: source)
        var shown: [NSWindow] = []
        interface.present = { shown.append($0) }
        interface.openSettings(.about)
        #expect(interface.place.section == .about)
        interface.actions.openSettings(.holding("ElevenLabs"))
        #expect(interface.place.section == .voice)
        interface.actions.grant(.screenRecording)
        #expect(interface.place.section == .privacy)
        #expect(interface.permissions.requested == .screenRecording)
        #expect(await eventually { source.requests == [.screenRecording] })
        #expect(shown.count == 3 && Set(shown.map(ObjectIdentifier.init)).count == 1)
        #expect(shown.allSatisfy { !$0.isVisible })
    }

    private func interface(permissions: any PermissionSource) -> GalliumInterface {
        GalliumInterface(
            InterfaceParts(
                session: FakeSessionController(snapshot: SessionSnapshot()), settings: FakeSettingsStore(),
                secrets: FakeSecretStore(), setup: DefaultsSetupStore(inMemory: SetupChoices()),
                services: FakeSetupServices(), voices: FakeVoiceCatalog(), localModel: FakeLocalModel(),
                speechModels: FakeSpeechModels(),
                enrollment: FakeVoiceEnrollment(),
                permissions: permissions))
    }

    // MARK: Listening

    @Test func theNoteOfTheTalkKeySaysWhatIsTrueNow() {
        #expect(TalkKeyUse(listening: .always, isMicrophoneOff: false) == .resting)
        #expect(TalkKeyUse(listening: .always, isMicrophoneOff: true) == .microphoneOff)
        #expect(TalkKeyUse(listening: .whileKeyHeld, isMicrophoneOff: false) == .held)
        #expect(TalkKeyUse(listening: .whileKeyHeld, isMicrophoneOff: true) == .held)
    }

    @Test func closingTheSheetStopsTeachingAndResetsEverything() async {
        let microphone = Microphone(id: "1", name: "Mac")
        let endless = EndlessEnrollment(enrolled: [microphone])
        let enrollment = EnrollmentModel(enrollment: endless)
        let (_, session) = await session(showing: SessionSnapshot())
        enrollment.start(in: Locale.Language(identifier: "en"))
        session.isTeaching = true
        #expect(await eventually { enrollment.isRunning && enrollment.words == 1 })
        EnrollmentSheet.end(enrollment, session)
        #expect(enrollment.phase == .idle)
        #expect(!session.isTeaching)
        #expect(await eventually { endless.wasEnded && enrollment.microphones == [microphone] })
        #expect(enrollment.phase == .idle)
    }

    // MARK: Voice

    private let anna = SpokenVoice(
        id: .system(id: "anna"), name: "Anna", languages: [Locale.Language(identifier: "de-DE")])
    private let ava = SpokenVoice(
        id: .system(id: "ava"), name: "Ava", languages: [Locale.Language(identifier: "en-US")])
    private let river = SpokenVoice(
        id: .preselected, name: "River", languages: [Locale.Language(identifier: "en")])

    @Test func theLanguageOfTheInterfaceComesFirst() {
        func titles(_ language: String) -> [String?] {
            VoiceMenu(
                voices: [anna, ava], chosen: .system(id: nil), language: Locale.Language(identifier: language)
            ).groups.map(\.title)
        }
        #expect(titles("de") == ["Deutsch", "English"])
        #expect(titles("en") == ["English", "Deutsch"])
        #expect(VoiceMenu(voices: [river], chosen: .preselected).groups.map(\.title) == [nil])
    }

    @Test func aSampleIsSpokenInALanguageTheVoiceKnows() {
        let german = Locale.Language(identifier: "de")
        let foreign = VoiceMenu(voices: [anna, ava], chosen: ava.id, language: german)
        #expect(foreign.sample?.voice == ava)
        #expect(foreign.sample?.language.languageCode == .english)
        // Those of ElevenLabs speak every language.
        #expect(VoiceMenu(voices: [river], chosen: river.id, language: german).sample?.language == german)
        #expect(VoiceMenu(voices: [], chosen: .system(id: nil), language: german).sample?.language == german)
    }

    @Test func aChosenVoiceThatIsGoneIsStillShown() {
        let menu = VoiceMenu(voices: [anna], chosen: .system(id: "deleted"))
        #expect(menu.isMissing)
        #expect(menu.sample == nil)
        #expect(!VoiceMenu(voices: [anna], chosen: anna.id).isMissing)
        #expect(!VoiceMenu(voices: [anna], chosen: .system(id: nil)).isMissing)
    }

    // MARK: Model

    @Test func everyResultOfTheModelCheckHasItsStatus() {
        func agent(_ status: AgentStatus?) -> ModelStatus {
            ModelStatus(provider: .claudeCode, agent: status, check: .open)
        }
        #expect(agent(nil) == .checking)
        #expect(agent(.ready(.plan)) == .ready(.plan))
        #expect(agent(.signedOut) == .signedOut)
        #expect(agent(.notInstalled) == .notInstalled)
        func api(_ check: SetupModel.Check) -> ModelStatus {
            ModelStatus(provider: .openRouter, agent: nil, check: check)
        }
        #expect(api(.open) == .open)
        #expect(api(.checking) == .checking)
        #expect(api(.ready(.metered)) == .ready(.metered))
        #expect(api(.failed("no")) == .failed)
        #expect(ModelStatus(provider: nil, agent: nil, check: .open) == .open)
        #expect(ModelStatus(provider: .codex, agent: .signedOut, check: .open, isLooking: true) == .checking)
    }

    @Test func onlyWhatDidNotWorkCanBeCheckedAgain() {
        for status in [ModelStatus.signedOut, .notInstalled, .failed] { #expect(status.canCheckAgain) }
        for status in [ModelStatus.open, .checking, .ready(.plan)] { #expect(!status.canCheckAgain) }
    }

    // MARK: Privacy

    @Test func thePageNamesWhoGetsTheDataRightNow() async {
        let secrets = FakeSecretStore()
        let setup = SetupModel(
            store: DefaultsSetupStore(inMemory: SetupChoices()), secrets: secrets, services: FakeSetupServices(),
            catalog: FakeVoiceCatalog())
        func recipient(_ id: String) -> String? { DataFlow.all(setup).first { $0.id == id }?.recipient.string }
        let here = recipient("kept")
        #expect(recipient("voice") == here)
        #expect(recipient("quick") == LocalizedStringResource.ui("switch.off").string)
        let nobody = recipient("requests")
        for (provider, company) in [
            (ModelProvider.claudeCode, "Anthropic"), (.codex, "OpenAI"), (.antigravity, "Google"),
            (.openRouter, "OpenRouter"),
        ] {
            setup.choose(provider)
            #expect(recipient("requests") == company)
        }
        setup.choose(.custom)
        #expect(![nobody, "API", here].contains(recipient("requests")))
        #expect(await setup.save("sk-test", as: .elevenLabs))
        #expect(await setup.save("sk-test", as: .openRouter))
        #expect(recipient("voice") == "ElevenLabs")
        #expect(recipient("quick") == "TypeSafe")
    }

    // MARK: About

    @Test func everyLinkHasAnAddress() {
        #expect(ProjectLink.all.map(\.id) == ["github", "website", "x", "linkedin"])
        // A typing error in a path would leave the row without its icon.
        for mark in [BrandMark.github, .x, .linkedIn] { #expect(mark.image?.isValid == true) }
        for link in ProjectLink.all { #expect(URL(string: link.address)?.scheme == "https", "\(link.id)") }
    }

    /// A new dependency needs its license in the code too, and the same as in the table.
    @Test func everyLicenseTextHasTheLicenseOfTheTable() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../docs/licenses").standardized
        let table = try String(contentsOf: folder.appending(path: "README.md"), encoding: .utf8)
        let notices = try LicenseNotice.load(from: folder)
        #expect(notices.filter { $0.kind == .gallium }.map(\.license) == ["GPL-3.0"])
        for notice in notices where notice.kind == .component {
            let row = try #require(table.split(separator: "\n").first { $0.contains("[\(notice.name)]") })
            #expect(!notice.license.isEmpty && row.contains("| \(notice.license)"), "\(notice.name)")
        }
    }
}

/// Goes on until nobody listens any more.
private final class EndlessEnrollment: VoiceEnrollment {
    private let enrolled: [Microphone]
    private let ended = Mutex(false)
    var wasEnded: Bool { ended.withLock { $0 } }

    init(enrolled: [Microphone]) { self.enrolled = enrolled }

    func enroll(in language: Locale.Language) -> AsyncThrowingStream<EnrollmentEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in self.ended.withLock { $0 = true } }
            continuation.yield(.read(sentence: "One two", number: 1, of: 5))
            continuation.yield(.hearing(isSpeaking: true, words: 1))
        }
    }

    func skipSentences(in language: Locale.Language) async {}
    func outdatedMicrophones() async throws -> [Microphone] { [] }
    func enrolledMicrophones() async throws -> [Microphone] { enrolled }
    func forgetVoice(for microphone: Microphone?) async throws {}
}
