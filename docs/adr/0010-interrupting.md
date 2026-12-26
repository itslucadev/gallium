# 0010: Interrupting Gallium

- Status: proposed. Measured with a simulated speaker and room; the live test has not been run.
- Date: 26 Dec 2026
- Changes: the table "What the Mac plays" in ADR 0005 and point 5 of ADR 0002.

## Reason

"Gallium goes on talking, and then I can not hear my own voice any more." (Luca, translated)

A simulation showed why. At the start of every answer the recording of the Mac was not there yet, and without access to system audio it never came. Then only a confirmed voice counted, which needs half a second of speech and fails in the echo. A short "stop" was dropped without a trace.

## Decision

1. **Gallium takes its own voice out of the microphone by itself.** It knows what it plays, so this needs no recording and no permission, and works from the first sound.
2. **Its own sound proves nothing about other apps.** While another app plays, ADR 0005 counts unchanged: a recording of the Mac or a confirmed voice. If one begins during the sentence, the sentence needs that proof from then on. Which apps play is looked at four times a second.
3. **The first sign of a voice silences Gallium**, but ends nothing. After a cough, a noise or the talk of others it goes on from the last words, unless that took more than 10 s. As long as somebody speaks, nothing new is spoken either.
4. **Real words of the user end the answer**, whoever they are for. "Mhm" and "okay" do not, except while a question is open.
5. **"Stop" counts at the first pause of 150 ms**, from anyone as before, and ends the task and the answer. Orders to wait mean the same: "go on" continues. If the sentence goes on ("stop the music"), the rest is a new request.
6. **A short word that sounded like "stop" at first is a stop**, even if recognition changes its mind to another single word. Over the sound of a speaker it often does.
7. **"Be quiet" only ends the talking.** The task goes on.

A yes, "go on" and every request need what they needed before.

## Measured

Synthetic voices, the real models, 16 cases, Gallium as loud as the user and 12 dB louder, with and without access to system audio:

| | Before | Now |
| --- | --- | --- |
| "Stop" in the first second of an answer | never noticed | noticed after 0.15 to 0.45 s |
| Any speech without access | hardly ever noticed | noticed after 0.25 to 0.45 s |
| Whole sentence, 12 dB louder, with access | mostly wrong words | right except for the first one or two words |
| Its own voice taken for a person | never | never |

A single "stop" is understood in 8 of 8 cases against a voice as loud as the user, and in 4 of 8 against one 12 dB louder. Gallium falls silent in all of them. If nothing was understood, it goes on after about a second.

## Risk

- **Gallium saying "stop" itself can end its own task**, if nothing but that word comes back through the microphone. A stop is never taken for an echo: not being able to stop would be worse.
- **A video that begins less than a quarter of a second before somebody is heard** may pass for a person. Without a confirmed voice it stays untrusted.
- **Anybody who says "stop" or "wait" near the Mac ends a task.** That was so for "stop"; now there are more words for it.
- **Real speakers distort and rattle.** Then the canceller leaves more, and Gallium may fall silent for its own echo. The system log says so (category "hearing"), without any words.
