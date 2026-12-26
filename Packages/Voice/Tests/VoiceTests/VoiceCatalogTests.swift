import Core
import Foundation
import Testing
import Voice

@testable import VoiceLive

struct VoiceCatalogTests {
    private static func page(_ ids: [String], next: String? = nil) -> Data {
        let voices = ids.map { id in
            """
            {"voice_id":"\(id)","name":"Voice \(id)","labels":{"language":"en"},"preview_url":"https://example.com/\(id).mp3",
             "verified_languages":[{"language":"de","locale":"de-DE","preview_url":"https://example.com/\(id)-de.mp3"},
             {"language":"fr","locale":null,"preview_url":"http://example.com/insecure.mp3"}]}
            """
        }
        let token = next.map { "\"\($0)\"" } ?? "null"
        return Data(
            "{\"voices\":[\(voices.joined(separator: ","))],\"has_more\":\(next != nil),\"next_page_token\":\(token)}"
                .utf8)
    }

    @Test func listsAllVoicesOfTheAccount() async throws {
        let transport = StubTransport { request in
            let isSecond = request.url?.query()?.contains("next_page_token=more") == true
            return (isSecond ? Self.page(["a", "b"]) : Self.page(["a"], next: "more"), 200)
        }
        let voices = try await Bench(server: nowhere, transport: transport).voice.voices(from: .elevenLabs)
        #expect(voices.map(\.id) == [.elevenLabs(id: "a"), .elevenLabs(id: "b")])
        #expect(voices[0].name == "Voice a")
        #expect(voices[0].samples["en"]?.lastPathComponent == "a.mp3")
        #expect(voices[0].samples["de"]?.lastPathComponent == "a-de.mp3")
        #expect(voices[0].samples["fr"] == nil)
        #expect(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "xi-api-key") == "test-key" })
    }

    @Test func saysWhyThereIsNoList() async throws {
        await #expect(throws: Problem.notSignedIn(service: "ElevenLabs")) {
            try await Bench(server: nowhere, key: nil).voice.voices(from: .elevenLabs)
        }
        let rejecting = StubTransport { _ in (Data(), 401) }
        await #expect(throws: Problem.invalidKey(service: "ElevenLabs")) {
            try await Bench(server: nowhere, transport: rejecting).voice.voices(from: .elevenLabs)
        }
        let offline = StubTransport { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: Problem.offline) {
            try await Bench(server: nowhere, transport: offline).voice.voices(from: .elevenLabs)
        }
    }

    @Test func listsSystemVoicesWithoutTheJokes() async throws {
        let voices = try await Bench(server: nowhere, key: nil).voice.voices(from: .system)
        #expect(voices.contains { $0.languages.first?.languageCode == .english })
        #expect(!voices.contains { $0.name == "Bad News" })
    }

    @Test func previewsWithoutARecordingSpeakInThatLanguage() async throws {
        let server = try await ScriptedServer()
        let bench = Bench(server: server.base)
        let voice = SpokenVoice(id: .elevenLabs(id: "a"), name: "A")
        var events: [SpeechEvent] = []
        for try await event in bench.voice.preview(voice, in: Locale.Language(identifier: "de-DE")) {
            events.append(event)
        }
        #expect(events == [.started, .spoke("Hallo, ich bin Gallium."), .spoke("So klinge ich.")])
    }

    @Test func previewsNeverUseAnotherVoice() async throws {
        let bench = Bench(server: nowhere)
        let voice = SpokenVoice(
            id: .elevenLabs(id: "a"), name: "A", samples: ["en": URL(string: "https://example.com/a.mp3")!])
        await #expect(throws: Problem.unavailable(service: "ElevenLabs")) {
            for try await _ in bench.voice.preview(voice, in: Locale.Language(identifier: "en")) {}
        }
        await #expect(throws: Problem.self) {
            for try await _ in bench.voice.preview(voice, in: Locale.Language(identifier: "de")) {}
        }
        #expect(bench.systemTexts.isEmpty)
    }

    @Test(arguments: [VoiceChoice.preselected, .system(id: nil), .system(id: "com.apple.voice.Anna")])
    func choicesSurviveSaving(choice: VoiceChoice) throws {
        #expect(VoiceChoice(rawValue: choice.rawValue) == choice)
        #expect(try JSONDecoder().decode([VoiceChoice].self, from: JSONEncoder().encode([choice])) == [choice])
        #expect(VoiceChoice(rawValue: "other:x") == nil)
    }

    @Test func asksForTheRightModel() {
        let address = ElevenLabsSpeech().address(language: Locale.Language(identifier: "de-DE")).absoluteString
        #expect(address.hasPrefix("wss://api.elevenlabs.io/v1/text-to-dialogue/stream-input?"))
        for part in ["model_id=eleven_v4_turbo", "output_format=pcm_24000", "language_code=de"] {
            #expect(address.contains(part))
        }
    }
}
