# 0008: Ask about consequences, not about doubt

- Status: accepted
- Date: 25 Dec 2026, for decisions of 24 Dec 2026
- Changes: the safety gate in `docs/DECISIONS.md`, "Models and cost", and the rule for a missing risk judgement in ADR 0003.

## Reason

Gallium asked whenever it did not know a step or got no judgement about it. Most of these questions were about harmless steps. Who is asked all the time stops reading and says yes to the one that matters.

## Decision

1. **The consequence decides.** Gallium asks before a step that is hard to undo, commits the user to something, or weakens what protects them. The app, the way the step is done and how well Gallium knows it do not matter.
2. **The way there is free**, in every mode and for every voice. A step that only leads somewhere is asked about only if it could itself have a consequence.
3. **Missing knowledge is no consequence.** Without a judgement the rules in code decide alone.
4. **Doubt about the request raises the care.** If the voice is not confirmed, or the request as a whole was judged risky, a missing judgement counts as a risk. The risky step is asked about, not the request.
5. **The user chooses how often Gallium asks.** The choice counts only for their own requests.
6. **Hard limits are no questions.** No mode and no yes lifts them.

A new case is decided by these rules, not by adding it to a list here.

## What this means today

| Rule | Today |
| --- | --- |
| Consequences | Sending, buying, paying, deleting, agreeing to something, settings that protect the Mac |
| Free | Opening a page, searching, scrolling, filling in, closing windows and quitting apps (the app itself asks about unsaved changes) |
| Free steps that can have a consequence | Addresses that act by themselves, disguise where they lead, bring a program or could carry private data away |
| How often | Always (default); when unclear: only if the user did not clearly order the step, and always before buying and paying; never |
| Hard limits | Typing passwords, command lines |

## Risk

- A consequence that neither the rules nor the decision model recognize happens without a question. It weighs more now that doubt alone does not ask.
- In the mode "never" that holds for every consequence the user's own request leads to.

## Open

Some rules still ask only because they cannot read something: names in other scripts, unknown pages of System Settings, unknown shortcuts in mail and chat apps, files that Finder does not tell. Each may hide a consequence. They stay until each is decided.
