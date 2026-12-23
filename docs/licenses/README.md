# Licenses

Everything Gallium contains or downloads. The `.txt` files are the full texts; the app bundles this folder and shows them in the About window. Add a row and a text with every new dependency.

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

No model is used yet. A model gets a row here, with the source of its license, before the app downloads it. FluidAudio's own license does not cover the models it can load: its Sortformer model, for example, is under the NVIDIA Open Model License, which Gallium does not use.

| Model | License | Verified | Used by |
| --- | --- | --- | --- |
