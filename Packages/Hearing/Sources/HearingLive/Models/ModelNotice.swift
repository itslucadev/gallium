import Foundation

/// What the About window must show for a model Gallium downloads.
public struct ModelNotice: Sendable, Equatable, Identifiable {
    public let name: String
    public let license: String
    /// Attribution, source, changes and the license or its address. Legal text, so it is English only.
    public let text: String
    public var id: String { name }

    public static let all = [
        ModelNotice(
            name: "LocalVQE 1.3", license: "Apache-2.0",
            text: """
                Echo cancellation. Copyright 2024-2026 Richard Sherwood Palethorpe.
                https://huggingface.co/LocalAI-io/LocalVQE
                Converted to Core ML by Fluid Inference: https://huggingface.co/FluidInference/localvqe-coreml

                """ + resource("Apache-2.0")),
        ModelNotice(
            name: "Parakeet TDT 0.6B v3", license: "CC-BY-4.0",
            text: """
                Speech recognition by NVIDIA, licensed under CC BY 4.0.
                https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
                Changed: converted to Core ML and quantized by Fluid Inference.
                https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml
                License: https://creativecommons.org/licenses/by/4.0/legalcode
                Provided as is, without warranties of any kind.
                """),
        ModelNotice(
            name: "Parakeet Ultra", license: "CC-BY-4.0",
            text: """
                Speech recognition by moondream, trained further from Parakeet TDT 0.6B v3 by NVIDIA, licensed under
                CC BY 4.0. Downloaded only if it is chosen.
                https://huggingface.co/moondream/parakeet-ultra
                https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
                Changed: converted to Core ML and quantized by Fluid Inference.
                https://huggingface.co/FluidInference/parakeet-ultra-coreml
                License: https://creativecommons.org/licenses/by/4.0/legalcode
                Provided as is, without warranties of any kind.
                """),
        ModelNotice(
            name: "Qwen3-ASR 1.7B", license: "Apache-2.0",
            text: """
                Speech recognition by the Qwen team, Alibaba Cloud. Downloaded only if it is chosen.
                https://huggingface.co/Qwen/Qwen3-ASR-1.7B
                Changed: converted to GGUF and quantized to 8 bits by ggml-org.
                https://huggingface.co/ggml-org/Qwen3-ASR-1.7B-GGUF

                """ + resource("Apache-2.0")),
        ModelNotice(
            name: "Silero VAD", license: "MIT",
            text: """
                Voice detection.
                https://github.com/snakers4/silero-vad
                Converted to Core ML by Fluid Inference: https://huggingface.co/FluidInference/silero-vad-coreml

                """ + resource("Silero-MIT")),
        ModelNotice(
            name: "WeSpeaker ResNet34-LM", license: "CC-BY-4.0",
            text: """
                Voice ID by WeSpeaker, published by pyannote, licensed under CC BY 4.0.
                https://huggingface.co/pyannote/wespeaker-voxceleb-resnet34-LM
                Changed: converted to Core ML with fixed input shapes and reduced to 8-bit weights by Fluid Inference.
                https://huggingface.co/FluidInference/speaker-diarization-coreml
                License: https://creativecommons.org/licenses/by/4.0/legalcode
                Provided as is, without warranties of any kind.
                """),
    ]

    private static func resource(_ name: String) -> String {
        Bundle.module.url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
