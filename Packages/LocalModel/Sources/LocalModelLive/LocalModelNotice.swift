import Foundation

/// What the About window must show for what the local model downloads, and for the program it shares with hearing.
/// Legal text, so it is English only.
public struct LocalModelNotice: Sendable, Equatable {
    public let name: String
    public let license: String
    public let text: String

    public static let all = [
        LocalModelNotice(
            name: "llama.cpp", license: "MIT",
            text: "Runs the local model and speech models that the user added. Downloaded only with one of them.\n"
                + "https://github.com/ggml-org/llama.cpp\n\n" + resource("Runtime-MIT")),
        LocalModelNotice(
            name: "Swooplet-Omni-2B", license: "LFM Open License 1.0",
            text: "Single steps on this Mac. Downloaded only if it is switched on.\n"
                + "https://huggingface.co/kareemgameel/Swooplet-Omni-2B\n\n" + resource("Model-NOTICE") + "\n\n"
                + resource("LFM-Open-License")),
    ]

    private static func resource(_ name: String) -> String {
        Bundle.module.url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
