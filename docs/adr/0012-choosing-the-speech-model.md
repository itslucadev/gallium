# 0012: Choosing the speech recognition model

- Status: proposed. Measured with system voices and with recordings of the user; not yet tried live.
- Date: 30 Dec 2026
- Changes: the line on speech recognition in `docs/DECISIONS.md`. The chain of ADR 0002, first texts (ADR 0009) and interrupting (ADR 0010) stay as they were.

## Reason

Luca wants to choose the model that understands speech, and to know whether another one understands short commands better than Parakeet v3.

## Decision

1. **A choice in Settings > Listening**: Parakeet v3 and Parakeet Ultra, each with its size, languages and one honest sentence. Models from Hugging Face come on top (ADR 0013). A download shows its progress, can be cancelled, and goes on after a lost connection or a restart.
2. **Parakeet v3 stays the standard.** Nothing measured was better at short commands.
3. **Gallium offers only measured models that know German and English.** Pinned versions and checksums, license texts in the app. A new one is one entry in `SpeechEngine.all`, its note and its license.
4. **Changing needs no restart and leaves no gap.** The old model listens until the new one is in memory. If a model does not start or gives up, the same speech goes to the standard at once, and the settings say so. So the standard is always downloaded too. A model with a damaged file is downloaded again. A choice that Gallium does not know (any more) is the standard, without a message.
5. **The next choice waits for nobody.** The Neural Engine can prepare a new model for many minutes. Choosing something else ends the waiting, and after 15 minutes it counts as failed.
6. **The standard cannot be deleted**, because it is what everything falls back to. Neither can the model that listens at the moment. Cancelling a download deletes what was loaded of it.
7. **One recognizer at a time.** No second one beside it.

## Measured

Method and commands: `docs/speed.md`, "Speech recognition models". Exactly right means every word, without case and punctuation. Everything was measured on a calm Mac, Parakeet twice.

| | Parakeet v3 | Parakeet Ultra | Qwen3-ASR 1.7B | TinyASR |
| --- | --- | --- | --- | --- |
| The user, up to 3.5 s (69 recordings) | 60% | 60% | 63% | 57% |
| The user, 3.5 to 6 s (60) | 60% | 63% | 61% | 63% |
| System voices (150) | 83% | 78 to 79% | 61% | 50% |
| Short German commands of these (48) | 95% | 83 to 85% | 45% | 39% |
| Short English commands (36) | 100% | 100% | 100% | 83% |
| German and English in one sentence (15) | 33% | 33% | 26% | 20% |
| System voices with noise, 10 dB (120) | 71% | 74% | 55% | 52% |
| Music: pieces of 36 with made-up words | 21 | 14 | 17 | 0 |
| Time for the user's short recordings, median / p90 | 50 / 150 ms | 50 / 150 ms | 267 / 362 ms | 45 / 63 ms |
| Memory | mostly in the Neural Engine, not measured | the same | 2.8 GB | 0.16 GB |
| Download | 480 MB | 630 MB | 2.5 GB | about 70 MB |

- **On the user's voice no difference can be proven.** Paired on the same recordings, every difference may be chance (p at least 0.57).
- **The user's recordings are compared with the text of another recognizer**, which makes mistakes too. The rows compare the models with each other; they are no true error rates. 125 of the 129 are German.
- **System voices are not the user's voice.** They speak clearly, and two of the three German ones sound tinny.
- The first numbers came from a busy Mac, where the clips for short speech were left out most of the time. They made v3 look much worse than it is and Ultra like the better standard. The cause is mended, see ADR 0002.

### Not offered

- **Qwen3-ASR** (Luca, 30 Dec 2026). It was measured: no provable advantage on the user's recordings, worse at short German commands, and about five times as slow. The 0.6B version understood even less.
- **TinyASR.** It is tiny, fast and makes no words out of music. But it heard nothing at all in 30 of the 150 system voices, takes a short German command for another language (39% right, 62% if told that it is German), and knows only one language per sentence. Its runtime is a Rust library that was one day old. The way in would be a small program of its own beside Gallium, like llama.cpp in ADR 0011: the price is building, signing and maintaining it, for a format nobody else uses. Worth another look for Macs with little memory once the library has settled.

## What changes with the model

First texts, first steps during the sentence, interrupting and voice ID work with both. Measured with system voices, the real chain and a pretended Mac: 15 sentences each, all right, and five interruptions, all silent and stopped. The numbers are in `docs/speed.md`.

- **Voice ID** has a model of its own and hears the sound, not the text. It gave the same results with Ultra.
- **The end of a sentence** takes as long as before, because the 750 ms of silence last longer than the recognition.

## Open until the live test

- Whether short commands are understood better with the real microphone, now that a busy Mac no longer leaves out the clips.
- Sentences read aloud by the user, compared with what was really said, before the standard ever changes.
