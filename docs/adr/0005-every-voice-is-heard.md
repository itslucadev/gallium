# 0005: Every voice is heard, only a known one is trusted

- Status: proposed
- Date: 24 Dec 2026
- Changes: "Listening and speaking" and the safety gate in `docs/DECISIONS.md`, and the role of voice ID in ADR 0002.
- Changed by: ADR 0006. During a dictation into another app only the held talk key is heard. ADR 0007: ignored speech is kept in memory for up to 20 s, and a claimed request is untrusted. ADR 0010: what counts while only Gallium itself can be heard.

## Reason

"If Gallium is on, it should listen without a break. Whatever is said, Gallium should listen to it, as long as the microphone is on." (Lucas, translated)

Voice ID was a gate: speech in a voice it rejected was dropped without a word, and so were short answers. ADR 0002 measured 4.5% to 6.6% wrong rejections of the enrolled user on good recordings, and speech under 2 s could not be told at all. So the user was ignored and could not see why.

## Decision

1. **Hearing passes on all speech of people**, recognized on this Mac, with its `VoiceMatch`. The match is information.
2. **The addressee check alone decides whether Gallium is meant.** If the decision model does not answer, speech in an unconfirmed voice is ignored.
3. **Every request carries a `Trust`.** `trusted`: typed, the talk key held, a confirmed voice, or no voice enrolled. `untrusted`: everything else, also when nobody says which it is.
4. **An untrusted request asks before every risky step** (what cannot be taken back, see `docs/DECISIONS.md`), in every confirmation mode, `auto` and `full` included. Its words are never shown to the order judge and name no address that may be opened without asking.
5. **The stricter one counts for everything that belongs together.** Corrections, retries, "go on" and "try again" take over the trust of what they continue, in both directions. An untrusted answer to a question lowers the trust of the running task for good. An untrusted request that was stopped, interrupted, failed or only answered with words stays open (a plain question does not): the main model still reads about it, so the next tasks are untrusted too, whatever their words, until the model has finished one.
6. **A spoken yes and the end of a pause need a confirmed voice or the held talk key.** While the task is paused by the mouse, no untrusted speech starts anything, since a new request would end the pause too. "No" and "stop" count from anyone.

Without an enrolled voice nothing changes.

`VoiceMatch.tooShort` means unsure: too short, or neither close to the enrolled voice nor far from it. It is as untrusted as a rejected voice.

## Who is confirmed

A confirmed voice is trusted with risky steps and may say yes, so a stranger who is confirmed by mistake can do both. Since 24 Dec 2026 speech of 0.5 to 2 s can be confirmed too, and from 3 s on the threshold is 0.35 instead of 0.40 (ADR 0002, "Second measurement"):

| Speech | Others confirmed before | Others confirmed now |
| --- | --- | --- |
| under 0.5 s | never | never |
| 1 s | never | 0.1% |
| 1.5 s | never | 0.2% |
| 2 s | 0.2% | 0.2% |
| 3 s | 0.04% | 0.2% |

That is about 1 in 500 utterances, and 1 in 27 for the most similar of 70 voices at 1 s. These were audiobook readers on other microphones; a relative at the same Mac was not measured and will be confirmed more often. In return a short command of the user is trusted 7 to 9 times in 10 in a quiet room. "Yes" alone is often under 0.5 s and still needs the talk key or a longer answer.

**Several unsure utterances are not added up.** Their mean would confirm the user more often, but it would also carry the voice of the user over to a stranger who speaks right after, and the reverse. A rule against that has to know that both utterances are of the same voice, which is exactly what cannot be told from a second of speech. Every utterance stands alone.

## What the Mac plays

A video must not command the Mac. It is told from a person by where the sound comes from, not by what is said:

| Situation | Rule |
| --- | --- |
| The recording of system audio works | Echo cancelling and the level gate take the sound of the Mac out before voice detection. What is left is a person. |
| Speech begins while the Mac plays on speakers without a recording | Only a confirmed voice counts, as before. |
| The Mac becomes audible during speech, has just stopped, or its recording was never audible (macOS delivers silence without the permission) | A rejected voice is dropped, as before. An unsure one still counts, untrusted. Since the new thresholds that includes 2% to 3% of other voices over 2 s. |
| Gallium's own voice | The same, and text that repeats what Gallium just said is dropped. For a rejected voice half of the words in the same order are enough. |

In the second and third case a real person whom voice ID does not confirm is not heard either. That is the price for keeping videos out.

## Risk

- **Speech of others leaves the Mac.** The decision model in the cloud gets it as text, with window titles and control names, to decide whether Gallium is meant. Settings and onboarding say so. Text that was not taken as a request is not logged and not shown. It is dropped after at most 20 s (ADR 0007).
- **Others can use Gallium** for everything that is not risky: open apps, scroll, ask about what is on the screen and hear the answer.
- **The addressee check is weak** (ADR 0003). More speech reaches it now, so it will be wrong more often and cost more.
- **One barrier less against videos.** If the canceller fails on real speakers, voice ID used to catch the rest. ADR 0002 measured this only in a simulation; the live test has to repeat it without that barrier.
- **What the gate does not find risky is not asked**, for nobody.

## What stays protected

Sending, deleting, buying and paying for an unknown voice, always with a yes that only the user can give. Passwords and command lines stay off limits. What the thresholds let through is under "Who is confirmed".
