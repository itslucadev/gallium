# Licenses

Everything Gallium contains or downloads. The `.txt` files are the full texts; the app bundles this folder and shows them in Settings > About Gallium. Add a row and a text with every new dependency, and its license to `LicenseNotice`. What only the website uses has its text in `website/`, which the app does not show.

## Packages

| Component | Version | License | GPL-3.0-compatible | Used by |
| --- | --- | --- | --- | --- |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | 0.18.8 | Apache-2.0; contains fastcluster (BSD-2-Clause) and VBx (Apache-2.0) | yes | Hearing |
| [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow) | 3.1.0 | MIT | yes | UI |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | 2.11.0 | MIT; contains bsdiff (BSD-2-Clause), sais-lite (MIT), ed25519 (zlib) and SUSignatureVerifier (BSD-2-Clause) | yes | app |
| [Funnel Display](https://github.com/Dicotype/Funnel) | 5.3.1 | OFL-1.1 | yes | website |
| [Funnel Sans](https://github.com/Dicotype/Funnel) | 5.3.1 | OFL-1.1 | yes | website |

FluidAudio is built with only its `Diarizer` trait. That leaves out its speech output and its text normalization, a prebuilt Rust library.

## Models

Chosen in ADR 0002. A model gets a row here, with the source of its license, before the app downloads it. FluidAudio's own license does not cover the models it can load: its Sortformer model, for example, is under the NVIDIA Open Model License, which Gallium does not use.

| Model | License | Verified | Used by |
| --- | --- | --- | --- |
| Silero VAD | MIT | yes, ADR 0002 | Hearing |
| Parakeet TDT 0.6B v3 (NVIDIA), Core ML version | CC-BY-4.0, attribution needed | yes, ADR 0002 | Hearing |
| [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) (moondream), trained further from Parakeet TDT 0.6B v3, Core ML version | CC-BY-4.0, attribution to moondream, NVIDIA and Fluid Inference needed. Downloaded only if chosen | yes, model cards of the pinned revision, ADR 0012 | Hearing |
| [Qwen3-ASR 1.7B](https://huggingface.co/Qwen/Qwen3-ASR-1.7B) (Alibaba Cloud), GGUF version of ggml-org | Apache-2.0. Downloaded only if chosen | yes, model cards of the pinned revision, ADR 0012 | Hearing |
| WeSpeaker ResNet34-LM, Core ML version | CC-BY-4.0, attribution to WeSpeaker, pyannote and Fluid Inference needed | yes, ADR 0002 | Hearing |
| LocalVQE 1.3 | Apache-2.0 | yes, ADR 0002 | Hearing |
| [Swooplet-Omni-2B](https://huggingface.co/kareemgameel/Swooplet-Omni-2B), made from LFM3-Omni-2B (Liquid AI) | LFM Open License 1.0: not open source, free below 10 million US dollars of yearly revenue. Never bundled, downloaded only if switched on | yes, `LICENSE` and `NOTICE` of the pinned revision, ADR 0011 | LocalModel |

## Programs

Downloaded only with a model that needs it, and run as a process of their own.

| Program | Version | License | Used by |
| --- | --- | --- | --- |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | b13368 | MIT | LocalModel, Hearing (Qwen3-ASR) |

Their texts are in `Packages/LocalModel/Sources/LocalModelLive/Resources` and shown in the same window.
