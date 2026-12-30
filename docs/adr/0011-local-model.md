# 0011: A small model on the Mac for single steps

- Status: proposed. Measured with pretended screens; not yet tried live.
- Date: 27 Dec 2026
- Refines ADR 0003: the decision model stays the judge, a second model may name the step.

## Reason

The decision model cannot name every step: it cannot type or press keys, and it is not told the names of text fields, because they can contain what the user wrote. "Type hello" and "click on the subject" therefore go to the main model, which takes about 2 s longer.

## Decision

1. **An option, off by default** (Settings > Model). Switching it on downloads Swooplet-Omni-2B (1.1 GB) and llama.cpp (18 MB) from pinned versions with pinned checksums. Neither is in the repository or in the app.
2. **It only proposes.** Both models are asked at the same time. The proposal counts only if
   - the decision model answered, takes Gallium as the addressee, sees a task and no risk, and would otherwise pass the request on,
   - no fixed phrase fits (they come first),
   - the code can account for every word of the request: each belongs to the command, says nothing, or is part of the name of exactly one control. A part of the name is enough for a row, a link or a field, but not for a button: "Reply" is not "Reply all". Typed text must have been said word for word. Negations, corrections, conditions, further steps and descriptions of the text are left to the main model,
   - the decision model agrees in a second question that this step is exactly and completely what was asked for: 0.8, in German 0.9, because the local model was trained in English.
   Anything else goes to the main model as before, also if the decision model is sure of another action, also when the second answer takes more than 0.5 s longer than the first.
3. **The same gate.** The step runs through the same toolbox and safety gate as every other one and is checked afterwards. A field shows by itself whether it has the cursor or the text.
4. **Only a few steps**: click, double click, right click, typing into a field, scrolling, undo, redo, select all, and in browsers a new tab and reload. No Return, no deleting, no closing. The keys go beyond the first idea (open, click, type, scroll), because they undo themselves or are harmless. **Opening apps** is left out on purpose: the decision model and the phrases do it already, and a list of apps made the local model confuse "the mail from Robin" with the app Mail.
5. **What leaves the Mac**: the second question holds the request, the step, the app and the window title. The name of a field goes along only as far as the user said it.

## A process of its own, not a library

- A crash or a memory error in the runtime does not take Gallium with it.
- Ending the process gives all of its memory back at once.
- As a library it would have to be in the app or be loaded into it later, which the hardened runtime of releases forbids for foreign signatures.

What that needs:

- It listens on 127.0.0.1 only, on a port that macOS chooses, with a new random key for every start. The key is in its environment, not in its arguments. Its output is thrown away.
- It ends with Gallium, also after a crash: a shell holds a pipe whose other end only Gallium has. When that closes, it ends the program, after 2 s by force.
- The checksums of the program are checked before every start, those of the weights before the first one after Gallium was opened (about a second). A changed file is unpacked or downloaded again.

## Memory

About 1.3 GB while loaded. It is loaded when somebody begins to speak (about 2 s, the first time longer), and leaves after 10 minutes in which nobody asked Gallium for anything. If it was loaded for nothing, as during a meeting or with the television on, it stays away until the next request to Gallium. After a crash it rests for 5 minutes. While macOS warns that memory gets short, 30 seconds are enough. When it gets critical, it leaves at once and stays away for 5 minutes. A warning alone is no reason to do without it: with 16 GB and many open apps it comes often. Requests never wait for it to load.

## Licenses

The weights are under the LFM Open License 1.0: free, but companies with a revenue of 10 million US dollars or more need a license from Liquid AI. That is no open-source license, so the weights are never part of Gallium; the user downloads them, and the switch says so. llama.cpp is MIT.

Neither is a SwiftPM package, as the rules for third-party code ask for. That is an exception: nothing of them is in the repository or the app, and the user decides about the download.

## Also changed without the switch

- A double or right click is passed on instead of being done as a plain click.
- Whether a click into a field or typing worked is read from the screen where that is possible, instead of asking.

## Measured

See `docs/speed.md`, "A small local model".

## Risk

- The first request after a pause may come before the model is loaded and then takes the old way.
- Descriptions sound like dictation: "type something nice". The rules know the usual words, the second question catches most of the others.
- Windows with more than 80 controls are left to the main model.
- The screen reader stops after 250 elements or when its time is up. A second control of the same name beyond that is not known to the rules; the main model has the same gap.
- The second question costs extra. The shown costs leave it out, like those of the other checks.
