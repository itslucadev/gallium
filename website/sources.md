# Sources for the comparison

Every statement about another product on the website comes from one of these pages.
All were read on 2026-12-23.
Each heading is the id used in `src/i18n/comparison.ts`.

Rules:

- State only what the maker of the product publishes. Leave out what has no source.
- Read every page again before the section goes live and after any change, then update the date here and `SOURCES_READ_ON`.
- Lucas approves the text before `SHOW_COMPARISON=true` is set.

## skydive-help

OpenAI Help Center, "Using Skydive on Mac and Windows":
https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows (read 2026-12-23)

- Runs in the ChatGPT desktop app for Mac or Windows; on a Mac it needs macOS 26 or later.
- Included in Pro 100, 200 and 500 except in the EEA, the United Kingdom and Switzerland; with a Business Premium seat anywhere ChatGPT is available.
- Holiday trial for Plus and Business Standard, ends January 2, 2027, 10 a.m. PT. **Remove that sentence from the page after this date.**
- Requests are typed or spoken, and new instructions can be given while it works.
- "We do not retain any video or audio data from the Skydive app, and we do not train on any data from the Skydive app."

## skydive-launch

OpenAI, "Meet Skydive":
https://openai.com/index/meet-skydive/ (read 2026-12-23)

- Asks for review and pauses for a few seconds before certain actions, like sending a message or permanently deleting files.
- May retain a transcript, a text-based summary of the screen and a record of actions if a safety check flags a concern.

## claude-computer-use

Claude Help Center, "Let Claude use your computer in Cowork":
https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork (read 2026-12-23)

- Available for Pro, Max and Ultra in Claude Desktop on macOS and Windows, and in Claude Code in the terminal on a Mac; beta on Team and Enterprise once an owner turns it on.
- Asks for permission before accessing each application.
- "Trained and instructed to check with you about actions your request doesn't clearly cover, such as sending a message or submitting a form."
- Screenshots are saved with the chat, task or session.

## apple-voice-control

Apple, Mac User Guide, "Use Voice Control commands to interact with your Mac":
https://support.apple.com/guide/mac-help/use-voice-control-commands-mh40719/mac (read 2026-12-23)

- Spoken commands, for example "Open Mail", "Scroll Down" or "Click Done".
- Names, numbers or a numbered grid can be shown on the screen to pick a target.

## apple-accessibility

Apple, "Accessibility on your Mac":
https://support.apple.com/guide/mac-pro/accessibility-apd4c143b3c5/mac (read 2026-12-23)

- "All audio processing for Voice Control happens on your Mac, so your personal data is kept private."
- Turned on in System Settings, under Accessibility.

## gallium-plan

`docs/DECISIONS.md` in this repository. Everything about Gallium is a plan and is marked as planned.

## Left out because no source confirmed it

- How Claude computer use is controlled by voice.
- Whether Voice Control asks before risky actions, and what it costs.
- Speed, quality and price comparisons of any kind.
