import AVFAudio
import Core
import Foundation
import Voice

/// Sends one HTTP request. Tests answer it themselves.
protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (body: Data, status: Int)
}

struct HTTPTransport: Transport {
    private let session = URLSession.private(timeout: 10)

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// The voices in the user's ElevenLabs account.
struct ElevenLabsVoices: Sendable {
    private struct Page: Decodable {
        struct Voice: Decodable {
            struct Language: Decodable {
                let language: String
                let locale: String?
                let previewUrl: String?
            }

            let voiceId: String
            let name: String?
            let labels: [String: String]?
            let previewUrl: String?
            let verifiedLanguages: [Language]?
        }

        let voices: [Voice]
        let hasMore: Bool
        let nextPageToken: String?
    }

    private static let address = URL(string: "https://api.elevenlabs.io/v2/voices")!

    let transport: any Transport

    func list(key: String) async throws -> [SpokenVoice] {
        var voices: [SpokenVoice] = []
        var token: String?
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        repeat {
            var query = [
                URLQueryItem(name: "page_size", value: "100"),
                URLQueryItem(name: "include_total_count", value: "false"),
            ]
            if let token { query.append(URLQueryItem(name: "next_page_token", value: token)) }
            var request = URLRequest(url: Self.address.appending(queryItems: query))
            request.setValue(key, forHTTPHeaderField: "xi-api-key")
            let page = try decoder.decode(Page.self, from: try await load(request))
            // The first page can repeat voices.
            for voice in page.voices.map(Self.voice) where !voices.contains(where: { $0.id == voice.id }) {
                voices.append(voice)
            }
            token = page.hasMore ? page.nextPageToken : nil
        } while token != nil
        return voices
    }

    /// Samples lie at public addresses, so they never get the key.
    func sample(at address: URL) async throws -> [Float] {
        let data = try await load(URLRequest(url: address))
        let file = URL.temporaryDirectory.appending(path: "voice-sample-\(UUID().uuidString).mp3")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try Resampler.samples(of: AVAudioFile(forReading: file))
    }

    private func load(_ request: URLRequest) async throws -> Data {
        let (body, status) = try await transport.send(request)
        guard status == 200 else { throw ElevenLabsMessages.problem(status: status) }
        return body
    }

    private static func voice(_ voice: Page.Voice) -> SpokenVoice {
        var samples: [String: URL] = [:]
        var languages: [String] = []
        for language in voice.verifiedLanguages ?? [] {
            let name = language.locale ?? language.language
            if !languages.contains(name) { languages.append(name) }
            if samples[language.language] == nil { samples[language.language] = secure(language.previewUrl) }
        }
        let own = voice.labels?["language"] ?? "en"
        if samples[own] == nil { samples[own] = secure(voice.previewUrl) }
        if languages.isEmpty { languages = [own] }
        return SpokenVoice(
            id: .elevenLabs(id: voice.voiceId), name: voice.name ?? voice.voiceId,
            languages: languages.map(Locale.Language.init(identifier:)), samples: samples)
    }

    private static func secure(_ address: String?) -> URL? {
        address.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }
}
