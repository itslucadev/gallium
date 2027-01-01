# 0009: Acting while the user speaks

- Status: proposed. Measured with synthetic speech and a pretended Mac; the live test has not been run.
- Date: 26 Dec 2026
- Changes: "Listening and speaking" in `docs/DECISIONS.md`. Every check of ADRs 0003, 0005, 0006 and 0008 stays as strict as it was.

## Reason

"It is simply far too slow and does not act already while I am talking." (Luca, translated)

Everything waited for the end of speech, which is certain only after 750 ms of silence. Then came recognition, the decision, the first message of the main model and the connection of the voice, one after the other.

## Decision

1. **Hearing tells what was said so far**: about four times a second, and at once when somebody pauses for 150 ms. The final text still needs 750 ms of silence.
2. **Harmless first steps happen during the sentence**: open or bring forward an app, open a website in a new tab, scroll. Only if the words name such a step completely, and the decision model has judged exactly these words like a whole sentence: Gallium is meant, and it is harmless.
3. **A pause starts the request on trial.** It thinks and looks, but everything that can be seen, heard or changed waits for the final text. If that is the same, from the same voice, the request goes on. If not, it is withdrawn without a trace, also in the memory of the main model. One thing can be seen earlier: Gallium's own pointer may already fly to its target, also while the risk of the step is still being judged. It touches nothing. If that step needs a yes, the pointer rests at the target during the question, and a no hides it.
4. **Nothing else before the end of the sentence.** No click, no key, no text, no closing, no question to the user. The pilot itself refuses it (`Clearance`), in the same place where the safety gate sits, right before the action.
5. **Nothing happens twice.** A first step that is part of the final sentence counts as done. If the sentence turns out not to be for Gallium, the app that was in front comes back, also if the step was still on its way.
6. **What is needed later is prepared earlier**: the look at the screen, the process of the main model and the connection to the voice.

## What stays the same

- The addressee check judges first steps too. Without its answer nothing happens early.
- Trust belongs to the voice. A request on trial never becomes more trusted than the final utterance.
- During a dictation and in a call nothing is recognized, so nothing happens early.
- While a task runs, a question is open or Gallium speaks, or an earlier sentence is still being judged, only whole sentences count, with one exception: a stop (ADR 0010).

## Risk

- **"Open Safari ... not" opens Safari.** The app that was in front comes back. A page stays open in its tab.
- **More questions to the decision model**, about two to four times as many for each sentence, and text of unfinished sentences reaches it.
- **More energy while somebody speaks**, because recognition runs four times a second in the first 10 s of a sentence.
