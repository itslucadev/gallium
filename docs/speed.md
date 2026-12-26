# Waiting times

How long Gallium takes, counted from the end of the last spoken word. Measured on 27 Dec 2026 on Luca's Mac. Decisions behind it: ADR 0009 and ADR 0010.

## Method

`Packages/Speed` says 26 German and English sentences to the whole of Gallium, at the pace of a person. Real: speech models, voice ID, decision model, main model (Claude Code with Haiku 5.5), voice service, safety gate and all waiting times. Pretended: the microphone is fed from memory with system voices, the Mac exists only in memory, and nothing is audible. So nothing moves on the Mac, and it can run beside other work.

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

Compared on 26 Dec 2026: a local model with 2.2 billion parameters, trained in English to turn a sentence and a list of controls into one action, and the decision model used today. The same 26 requests in each language, twice, on a list of 39 controls and 10 apps (`--small-model`, needs a llama.cpp server on port 8091).

| | Right | Passed on | Wrong | Median / p95 |
| --- | --- | --- | --- | --- |
| English, local | 46 of 52 | 2 | 4 | 80 / 135 ms |
| English, today | 49 of 52 | 3 | 0 | 223 / 292 ms |
| German, local | 38 of 52 | 10 | 4 | 77 / 104 ms |
| German, today | 49 of 52 | 3 | 0 | 221 / 287 ms |

Not built in. It saves about 140 ms, but it does not know whether Gallium was meant or whether a step is risky. The decision model has to be asked for that anyway, so nothing would come sooner. And it takes wrong actions where today's model passes the request on.

## Limits

System voices speak clearly and without noise. The pretended Mac answers as fast as an average app, a real one can be slower. The echo of real speakers is only simulated, see ADR 0010.
