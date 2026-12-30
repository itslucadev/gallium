# 0007: Cards about speech that was not taken

- Status: proposed. The live test has not been run.
- Date: 24 Dec 2026
- Changes: "Listening and speaking" in `docs/DECISIONS.md`. Narrows ADR 0005: speech that was not taken is kept in memory for up to 20 s, no longer dropped right after the decision.

## Reason

Gallium ignores speech without a word, and the user cannot see why. The most confusing case: without a key for the decision model all free speech is ignored. But in a room with people ignored speech is normal, so telling about each one would be worse than silence.

## Decision

There are four cards, below the pill, one at a time.

| Card | When | How often at most | The step |
| --- | --- | --- | --- |
| "Did you mean me?" | The decision model said "not for Gallium", but the first or last word was its name, or nearly the same sentence came twice within 20 s | Next one after 20 s (name) or 2 min (repeated), doubled for each card in a row that led to nothing, up to 30 min | Yes runs the words |
| "Want to just speak to me?" | No key for the decision model, and the user spoke or somebody called Gallium | Once, until something was judged again or the reason changed | Enter key |
| "I can't reach OpenRouter right now" | Twice in a row no judgement | Once per outage and once in 10 min; goes away after 20 s | None |
| "Teach me your voice again?" | 3 of the last 5 requests over 1 s in an unsure voice, and the voiceprint is old or from another microphone | Once per start | Settings > Listening |

1. **Never beside anything else**: no card beside a confirmation, a question or a problem, during a request, while Gallium speaks, during a dictation, in a call (also while listening anyway), or with the microphone off. The first card is dropped then, the others wait. Listening goes on beside a card.
2. **"Yes" runs exactly those words, once, as an untrusted request.** A click proves a hand, not a voice, so every risky step is asked about in every confirmation mode. It is a request of its own: it answers no card and ends no pause.
3. **Only the user's own mouse can press that "yes"**, and not in the first 0.6 s, as for a confirmation.
4. **Words are kept in memory only, for 20 s at most** after the last word, whatever happens. "No", or anything that ends the card, drops them at once. Speech over 15 s, during a request or without a judgement is not kept. The card does not show them, because they may be somebody else's, and printing the values in code shows no word.
5. **A lone "yes", "no", "stop", "go on" or "again" gets no card.** It would only be understood as an answer to what came before.
6. **Repeating counts only in a quiet room.** From 5 ignored sentences in 90 s on, people are talking to each other, and only the name counts.
7. **A yes or an answer that did not count says why**, on the card that is open: too short (up to 1 s), or the voice was not recognized for sure. Both say what helps: a click or typing, or the held talk key.
8. **The voiceprint never learns by itself**, not from a claim either. Otherwise a click on somebody else's words would teach Gallium their voice.

A rejected or used-up key has its own message already (ADR 0003), so no card repeats it.

What hearing drops itself stays silent: the sound of the Mac, Gallium's own voice, a dictation.

## Limits

- **Talking about Gallium** at the start or end of a sentence looks like a call. Each ignored card makes the next one wait longer.
- **The claimed words are not shown before the click.** They appear as the request right after it, and esc stops it.
- **Without any voiceprint the voice is never unsure**, so the fourth card cannot come. Settings and onboarding offer it.
- **The claim cannot be pressed with VoiceOver**, like the yes of a confirmation. Saying it again with the talk key held does the same.
- The times and counts are guesses from a simulation, not measured in a real room.
