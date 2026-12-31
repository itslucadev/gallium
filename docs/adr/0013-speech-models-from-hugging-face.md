# 0013: Speech models from Hugging Face

- Status: proposed. Tried with real repositories; not yet tried live.
- Date: 30 Dec 2026
- Changes: "only measured models" of ADR 0012 now holds for what Gallium offers, not for what the user adds.

## Reason

Luca wants to try out speech models: Gallium offers only a few, and a field takes any address on Hugging Face.

## Decision

1. **Every address is taken and checked.** The page of a repository, `/tree/`, `/blob/`, `/resolve/` and plain `owner/name`. Only https and huggingface.co; downloads may be redirected only to its file servers. Nothing is downloaded before the user has seen the repository, the license, the format, the size and the free space. With several versions the user chooses, and one is suggested.
2. **What does not work is said plainly**: which format it is and which ones work. No sign-in: protected repositories are not supported.
3. **The formats are one list**, `SpeechFormat.all`. An entry knows how to find its models among the files of a repository and how to start them.
   - Parakeet TDT for Core ML, in the root or in folders, the way FluidAudio reads it.
   - GGUF with an mmproj file that says it can hear. llama.cpp knows how to ask each of these models; Gallium has no special case for any.
4. **Only weights and data are used, never a script or program of a repository.** The commit is kept when a model is added, so it stays the same whatever the owner changes later. Every file is compared with the checksum Hugging Face names, and its SHA-256 is kept on the Mac. A path that would leave the folder of the model is refused. There is nothing to unpack.
5. **A silent trial before the first use.** The model has to write nothing long for silence, and at least half of the words of one of two sentences by system voices, in memory only. This also stops models that answer what they hear instead of writing it down: Gallium would act on words nobody said. If the trial fails, the model in use stays. On a Mac without German and English system voices only the silence is tried.
6. **Marked as added by the user and not checked by Gallium**, with its repository and license. Deleting it takes it off the list.

`Downloads` holds all that knows nothing about speech: the address (`ModelAddress`), the repository (`HuggingFace`), the checked download (`ModelStore`) and the list of added models (`AddedModels`). The local model of ADR 0011 can use the same parts later.

## Risk

- **Weights from strangers are read by large programs.** Core ML reads them inside Gallium, llama.cpp in a process of its own that may do whatever the user may do. A flaw there could be used by a file made for it. The checksum only proves that the file is the one on Hugging Face, not that it is harmless.
- What llama.cpp writes is not read, because it repeats texts from the model file. Gallium asks macOS on which port the program listens.
- **The trial does not say how good a model is.** It may still be slow, wrong or make up words.
- **The first start can take many minutes** while the Neural Engine prepares a model. The old one listens meanwhile.
- The clips for short speech (ADR 0002) are not used with GGUF models, because nobody measured what they do there.
- The license is shown as the owner gave it, unchecked.

## Not built

- whisper.cpp, Safetensors, ONNX and TinyASR. Each needs a runtime of its own; whisper.cpp would be the next one worth it, because many models exist for it.
- The same field for the local model.
