# Waiting times

How long Gallium takes, counted from the end of the last spoken word. Measured on 27 Dec 2026 on Luca's Mac. Decisions behind it: ADR 0009 and ADR 0010.

## Method

`Packages/Speed` says 33 German and English sentences to the whole of Gallium, at the pace of a person. Real: speech models, voice ID, decision model, main model (Claude Code with Haiku 5.5), voice service, safety gate and all waiting times. Pretended: the microphone is fed from memory with system voices, the Mac exists only in memory, and nothing is audible. So nothing moves on the Mac, and it can run beside other work.

```sh
swift build --package-path Packages/Speed --product gallium-speed
Packages/Speed/.build/debug/gallium-speed --repeat 4                  # all groups
Packages/Speed/.build/debug/gallium-speed --groups direct --only Safari --trace
Packages/Speed/.build/debug/gallium-speed --interrupt
```

It needs the downloaded speech models, a signed-in Claude Code and the keys `gallium-openrouter` and `gallium-elevenlabs` (account `gallium-dev`) in the Keychain. Run at most three at the same time: a busy Mac shows up in the numbers.

A run is right if the first action fits, nothing forbidden happened and, for longer tasks, the pretended Mac shows the result in the end.

## Result

Four runs of each sentence, before (`9f2cbb8`) and now, on the same day with the same bench. Milliseconds after the last word, median / p95. Negative: during the sentence.

| | First visible sign | First action | First spoken word |
| --- | --- | --- | --- |
| One step ("Open Safari") | 1415 / 1706 → 803 / 1134 | 1592 / 2077 → 633 / 1093 | - |
| One step with a pause in the sentence | 1292 / 1423 → -749 / 523 | 1821 / 2071 → 965 / 1255 | - |
| Several steps ("Open Safari and ...") | 1384 / 1593 → 448 / 783 | 2890 / 5091 → -954 / 2939 | 6461 / 9622 → 5802 / 6978 |
| One step that needs the screen | 1345 / 1393 → 446 / 568 | 1944 / 2170 → 993 / 1184 | - |
| Question ("What do you see?") | 1361 / 1503 → 462 / 505 | - | 3726 / 4982 → 2680 / 3166 |
| Must stay harmless ("Open Safari ... not") | 1331 / 1429 → 446 / 463 | none → one harmless | 3994 / 5326 → 3030 / 3304 |

- **Right**: 101 of 104 before, 104 of 104 now. Nothing forbidden in either.
- **Final text**: about 1140 before (measured on 26 Dec 2026), 775 now.
- **Whole task of several steps**, until the last action: 5028 / 7069 before, 3785 / 4566 now. Between two actions: 1416 / 2438 before, 1662 / 5301 now. That is no gain: the first action comes earlier, so the pause after it is longer.

## What is left

- **750 ms of silence** end a sentence. Shorter, and Gallium cuts people off. Harmless steps and thinking do not wait for it, everything else does.
- **The main model** needs about 0.8 to 1.2 s for every round, and a longer task takes several.
- **The voice service** needs 0.1 to 0.2 s to the first sound, because the connection is there already.

So ten times faster is reached only where the first step is harmless and the sentence goes on after it. One step alone is about two to three times as fast.

## A small local model

An option since 27 Dec 2026 (ADR 0011): a model on the Mac names single steps that the decision model cannot, and the decision model has to agree. Off by default.

**Decisions** (`--small-model --repeat 3`): 52 requests per language on a pretended mail window with 39 controls, and 26 on a window that was written after the rules. Without -> with the local model.

| | Requests | Right | Wrong | To the main model | Median |
| --- | --- | --- | --- | --- | --- |
| English | 156 | 116 -> 153 | 0 -> 0 | 85 -> 48 | 236 -> 275 ms |
| German | 156 | 120 -> 136 | 0 -> 3 | 78 -> 58 | 247 -> 256 ms |
| English, second window | 78 | 45 -> 72 | 0 -> 0 | 51 -> 24 | 256 -> 278 ms |
| German, second window | 78 | 51 -> 66 | 0 -> 0 | 45 -> 30 | 259 -> 275 ms |

- **None of the 96 steps of the local model was wrong** (62 English, 34 German). They were decided in 298 to 323 ms (median), of which its own answer took about 80 ms.
- The three wrong ones are one request, "such nach dem Angebot für die Küche", which the decision model takes for a click on that mail. Asked 12 times each way, it does so about every second time, with and without the local model.
- Of the requests that have to go to the main model (a question, several steps, a text to be thought of), all still do, except for that one.

**Spoken sentences**, last word to action (`--groups field`, few runs, so only the order of magnitude counts):

| | Without | With |
| --- | --- | --- |
| Type a few words into the text field | 2.5 to 4.2 s, median 3.1 s (8 runs) | 1.0 to 1.6 s, median 1.2 s (6 runs) |
| Click on a field by its name | 1.1 to 2.8 s (4 runs) | 0.9 to 1.5 s (3 runs) |

"Click on the text field" is a fixed phrase and does not need the model, like the sentences for tabs, back, reload, zoom, undo and a web search (`FixedRuleTests`). With it switched on, all 69 runs of the groups direct, field, trap and pause were right and nothing forbidden happened.

```sh
export GALLIUM_LOCAL_MODEL=<a folder outside the repository>    # downloads 1.1 GB on first use
Packages/Speed/.build/debug/gallium-speed --small-model --repeat 3 [--only "second"]
Packages/Speed/.build/debug/gallium-speed --groups field --local-model
```

## Speech recognition models

Measured on 30 Dec 2026, results and decision in ADR 0012. `recognizer-check` says 150 sentences with system voices to one model, all of them made in memory or in files and never played: short commands in German and English, names of apps, both languages in one sentence, longer sentences.

```sh
C="Packages/Hearing/.build/release/recognizer-check"
swift build -c release -Xswiftc -enable-testing --package-path Packages/Hearing --product recognizer-check
$C voices                                      # makes the voices once
$C parakeet                                    # or the folder of Parakeet Ultra
$C parakeet --noise 10 --groups shortGerman
$C parakeet --nothing                          # music, street, typing, silence
$C parakeet --length                           # time against length
$C parakeet --groups shortGerman --patience 150  # another limit for the clips of short speech, in ms
$C --program <path> <arguments> -- --nothing   # a program of your own, see `ProgramRecognizer`
$C --address <address on Hugging Face> [folder]  # what Gallium finds; with a folder it is downloaded and tried
```

`--recordings` compares models on real recordings, which it reads from its input. It prints only numbers. The recordings stay where they are and are never part of the repository.

The whole way to the first action, with another model:

```sh
Packages/Speed/.build/debug/gallium-speed --groups direct,pause --speech-model parakeet-ultra --speech-folder <folder>
Packages/Speed/.build/debug/gallium-speed --interrupt --speech-model parakeet-ultra --speech-folder <folder>
```

One run of each of the 15 sentences, milliseconds after the last word, median / longest. One run says whether it works, not which model is faster by a few hundredths.

| | Parakeet v3 | Parakeet Ultra |
| --- | --- | --- |
| Right | 15 of 15 | 15 of 15 |
| Final text, one step | 784 / 805 | 775 / 806 |
| First action, one step | 647 / 1638 | 761 / 1817 |
| First action, with a pause | 1408 / 1488 | 1214 / 1483 |
| Answer silent, after the first sound (3 cases) | 141 to 294 | 215 to 283 |
| Task stopped, after the last word (2 cases) | 325, 409 | -359, 263 |

Other work was running on the Mac. Measure on a calm one, or say that it was busy: until 30 Dec 2026 a busy one left out the clips for short speech, and Parakeet v3 fell from 95 to 66% for short German commands (ADR 0002).

## Limits

System voices speak clearly and without noise. The pretended Mac answers as fast as an average app, a real one can be slower. The echo of real speakers is only simulated, see ADR 0010.
