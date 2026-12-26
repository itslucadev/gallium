import Core
import Foundation

/// The messages of ElevenLabs' dialogue socket, as documented for `/v1/text-to-dialogue/stream-input`.
enum ElevenLabsMessages {
    static let service = "ElevenLabs"

    // MARK: To the server

    static func open(voice: String) -> String { encode(Request(voices: [voice])) }

    /// `flush` starts the sentence right away and gets it its own end mark.
    static func say(_ text: String, voice: String) -> String {
        encode(Request(inputs: [.init(text: text, voiceID: voice)], flush: true))
    }

    static let keepAlive = encode(Request(keepAlive: true))
    static let close = encode(Request(closeSocket: true))

    private struct Request: Encodable {
        struct Input: Encodable {
            let text: String
            let voiceID: String

            enum CodingKeys: String, CodingKey {
                case text
                case voiceID = "voice_id"
            }
        }

        var voices: [String]?
        var inputs: [Input]?
        var flush: Bool?
        var keepAlive: Bool?
        var closeSocket: Bool?

        enum CodingKeys: String, CodingKey {
            case voices, inputs, flush
            case keepAlive = "keep_alive"
            case closeSocket = "close_socket"
        }
    }

    private static func encode(_ request: Request) -> String {
        (try? JSONEncoder().encode(request)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: From the server

    struct Reply: Decodable {
        struct Alignment: Decodable {
            let characters: [String]
            /// Counted from the start of the chunk.
            let starts: [Int]

            enum CodingKeys: String, CodingKey {
                case characters = "chars"
                case starts = "char_start_times_ms"
            }
        }

        let audio: String?
        let alignment: Alignment?
        /// The sentence is complete.
        let isEndOfTurn: Bool?
        /// Everything is complete.
        let isFinal: Bool?
        let error: String?

        enum CodingKeys: String, CodingKey {
            case audio, alignment, error
            case isEndOfTurn = "is_final_audio_for_turn"
            case isFinal = "is_final"
        }

        /// 16 bit, little endian, one channel.
        var samples: [Float] {
            guard let data = audio.flatMap({ Data(base64Encoded: $0) }) else { return [] }
            return data.withUnsafeBytes { bytes in
                (0..<bytes.count / 2).map {
                    Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32_768
                }
            }
        }
    }

    // MARK: Problems

    static func problem(code: String) -> Problem {
        switch code {
        case "invalid_api_key", "missing_permissions", "authentication_required", "needs_authorization":
            .invalidKey(service: service)
        case "quota_exceeded", "insufficient_credits", "payment_required", "subscription_required":
            .usageLimit(service: service)
        default: .unavailable(service: service)
        }
    }

    static func problem(status: Int) -> Problem {
        switch status {
        case 401, 403: .invalidKey(service: service)
        case 402: .usageLimit(service: service)
        default: .unavailable(service: service)
        }
    }

    static func problem(_ error: any Error) -> Problem {
        if let problem = error as? Problem { return problem }
        let error = error as NSError
        let offline: [Int] = [
            NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed,
            NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
        ]
        let isOffline =
            error.domain == NSURLErrorDomain && offline.contains(error.code)
            || error.domain == NSPOSIXErrorDomain && [ENETDOWN, ENETUNREACH].contains(Int32(error.code))
        return isOffline ? .offline : .unavailable(service: service)
    }
}
