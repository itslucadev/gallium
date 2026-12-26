# 0006: Quiet while the user dictates into another app

- Status: accepted (Lucas, 24 Dec 2026). The live test has not been run.
- Date: 24 Dec 2026
- Changes: "Listening and speaking" in `docs/DECISIONS.md` (when listening pauses, when the talk key is active) and the case of a dictation app in ADR 0002. Narrows ADR 0005: "no" and "stop" from anyone, and "every voice is heard", do not hold during a dictation.

## Reason

Whoever dictates a mail talks to the other app and not to Gallium. Without a rule every dictated sentence reaches the addressee check, so it leaves the Mac as text and may start something. Dictation apps that keep playing sound were also taken for a call.

## Decision

1. **Another app opens the microphone: Gallium is quiet at once**, whether or not that app also plays sound.
2. **The same app records and plays for 3 s: it is a call**, as before. A call counts before a dictation.
3. **An app that always has the microphone open is no reason to be quiet.** That is an app that had it open when Gallium looked first, or has had it open for 5 minutes, until it closes the microphone for more than 10 s.
4. **A browser never counts as dictating.** It uses the microphone for whatever a page wants. A call in it is noticed after 3 s, as before.
5. **While quiet:** nothing is recognized, kept or judged, nothing is said aloud, answers are text, and a running task goes on. Esc, a click and typing work as always.
6. **The held talk key always means Gallium**, so it is active during a dictation.
7. **The microphone stays open**, unlike in a call. So the next sentence is not cut off.

Only which app uses the microphone or plays sound is looked at, four times a second. That needs no permission. What is said to the other app is never looked at.

## The edges

| Moment | What counts |
| --- | --- |
| Speech that began more than 0.5 s before Gallium noticed the dictation | It is finished and judged like any speech |
| Speech that began later | Dropped |
| Words that go on after the end | Belong to the dictation until a block of 256 ms without voice, for 3 s at most |
| The next sentence | Counts if it begins about a quarter of a second after the other app closed the microphone |

## Known apps

The rule needs no list. `KnownApps` only names exceptions, and only what was measured or is in the source of the app:

| App | Exception | Basis |
| --- | --- | --- |
| Wispr Flow | It is no call, although it keeps playing for about 30 s | measured |
| Wispr Flow, VoiceInk | They open the microphone only to dictate. So Gallium is quiet even if it starts in the middle, and for up to 25 minutes | measured; source |
| `replayd` of macOS, which records the screen for other apps, Gallium too | Never dictates | seen with the microphone open for no known dictation |
| Browsers | Never dictate (4) | decision; the names of their processes were not measured |

Which apps are covered by the rule itself:

| App | Opens the microphone for each dictation |
| --- | --- |
| Handy | yes by default (source); it can be set to keep it open, always or for 30 s more |
| Superwhisper, Aqua Voice, MacWhisper, Willow Voice, dictation of macOS | assumed, not measured |

## Limits

- **An app that always has the microphone open hides its dictations.** Then only the addressee check protects.
- **Any other app that records counts as dictating**, a voice memo for example. For at most 5 minutes.
- **A call shows as a dictation for its first 3 s**, because nobody can tell them apart before. Gallium is quiet either way.
- **Dictating into a web page is not noticed.**
- **An unknown dictation app that keeps playing sound** is shown as a call after 3 s. Gallium is still quiet, but listens again up to 2 s late.
- **Unknown apps: a dictation over 5 minutes is heard from then on**, and so is the rest of one that ran when Gallium started.
- **Where Gallium listens only while the talk key is held**, it does not look for dictations, as it does not for calls. So it may speak meanwhile.
- 5 minutes is a guess.
