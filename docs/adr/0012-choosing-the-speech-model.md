# 0012: Choosing the speech recognition model

- Status: proposed. Measured with system voices and with recordings of the user; not yet tried live.
- Date: 30 Dec 2026
- Changes: the line on speech recognition in `docs/DECISIONS.md`. The chain of ADR 0002, first texts (ADR 0009) and interrupting (ADR 0010) stay as they were.

## Reason

Luca wants to choose the model that understands speech, and to know whether Qwen3-ASR understands short commands better than Parakeet.

## Decision

1. **A choice in Settings > Listening**: Parakeet v3, Parakeet Ultra, Qwen3-ASR 1.7B. Each with its size, languages and one honest sentence. A download shows its progress, can be cancelled, and goes on after a lost connection or a restart.
2. **Parakeet v3 stays the standard** until Luca decides otherwise after a live test. The recommendation is Parakeet Ultra, see below.
3. **Only measured models that know German and English.** Pinned versions and checksums, license texts in the app. A new one is one entry in `SpeechEngine.all`, its note and its license.
4. **Changing needs no restart and leaves no gap.** The old model listens until the new one is in memory. If a model does not start or gives up, the same speech goes to the standard at once, and the settings say so. So the standard is always downloaded too. A model with a damaged file is downloaded again.
5. **The standard cannot be deleted**, because it is what everything falls back to. Neither can the model that listens at the moment. Cancelling a download deletes what was loaded of it.
6. **One recognizer at a time.** No second one beside it.

Qwen runs in llama.cpp, in the same way and with the same version as the local model (ADR 0011): a process of its own, on this Mac only, that ends with Gallium. `Packages/LocalRuntime` holds what both need. The program is deleted only when no model needs it any more.

## Measured

Method and commands: `docs/speed.md`, "Speech recognition models". Exactly right means every word, without case and punctuation.

| | Parakeet v3 | Parakeet Ultra | Qwen 0.6B | Qwen 1.7B |
| --- | --- | --- | --- | --- |
| The user, up to 3.5 s (69 recordings) | 56 to 58% | 60 to 62% | 49% | 63 to 64% |
| The user, 3.5 to 6 s (60) | 60% | 63% | 50% (another set, 3 to 6 s) | 61 to 62% |
| System voices (150) | 73 to 74% | 74 to 75% | 60 to 61% | 61% |
| System voices with noise, 10 dB (120) | 65 to 66% | 72% | 52% | 55% |
| Short German commands, system voices | 64% | 70% | 45 to 47% | 45% |
| Time for a short sentence, median / p90 | 93 / 194 ms | 75 / 189 ms | 196 / 273 ms | 394 / 626 ms |
| Piano: pieces of 12 with made-up words | 6 | 2 | 0 | 0 |
| Download | 480 MB | 630 MB | not offered | 2.5 GB |
| Memory | mostly in the Neural Engine, not measured | the same | 1.5 GB | 2.8 GB |

- **The user's recordings are compared with the text of another recognizer**, which makes mistakes too. The rows compare the models with each other; they are no true error rates, and German and English are not told apart. Before the standard changes, sentences read aloud by Luca have to be compared with what was really said.
- **On the user's voice the three offered models cannot be told apart.** Paired on the same recordings, every difference may be chance (p from 0.33 to 0.79 for short ones).
- **System voices are not the user's voice.** Qwen is clearly worse on them, and is not on the recordings.
- Songs make every model write words, street noise and typing nearly none, silence and fans none.
- The Mac was busy with other work, so times are upper-end values. One of the runs with Ultra was far slower (688 / 1670 ms) and is left out of the table; repeated, it was 75 / 189. On a calmer Mac Qwen 1.7B took 203 / 377 ms for the short German commands.

**Qwen3-ASR does not understand short commands measurably better, and takes about three to four times as long.** Ultra is never worse than v3 here, a little better with noise, and as fast.

### Not offered

- **Qwen3-ASR 0.6B**: worse than 1.7B on the user's recordings (p = 0.02).
- **Names as hints for Qwen**: names in system voices went from 50 to 69% right. But for one recording the model wrote far more words than were said, probably the list itself, and once it made words out of street noise. Words nobody said are worse than a name heard wrong.

## What changes with the model

First texts, first steps during the sentence, interrupting and voice ID work with all three. Measured with system voices, the real chain and a pretended Mac: 15 sentences each, all right, and five interruptions, all silent and stopped. The numbers are in `docs/speed.md`.

- **Voice ID** has a model of its own and hears the sound, not the text. It gave the same results with Ultra and with Qwen.
- **The end of a sentence** takes as long as before with every model, because the 750 ms of silence last longer than the recognition.
- **With Qwen first texts come later**, by about 0.3 s, and so does everything that uses them: "stop" took 400 to 414 ms instead of 305 to 320 ms after the last word. In one of 15 sentences, the first after loading, the text came after 2.5 s.
- With v3 and Qwen a "Wait, stop!" let the first step through that was already under way. That is a matter of a few hundredths of a second, not of the model.

## Qwen and the language

Of a short German command Qwen often takes the language wrong, up to Arabic or Russian. If it is less than 90% sure, or guesses a language that the Mac is not set to, it answers again in each of the languages of the user, and the surest text counts. This only chooses between texts of the model; it is no rule about what may be said. From 4 s on a guest may speak another language. The clips of ADR 0002 are only for Parakeet.

Speech over 14 s is cut where it is quietest, and what lies before is not heard again. Otherwise every first text would take longer than the one before.

## Risk

- Memory: Qwen and the local model of ADR 0011 together need about 4 GB. On a Mac with 8 GB that is too much.
- Energy with Qwen was not measured. It works on the graphics processor four times a second while somebody speaks.
- An answer of Qwen that takes more than 10 s counts as a failure, and Gallium goes back to the standard until the user tries again or restarts.
