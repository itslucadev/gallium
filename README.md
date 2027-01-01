<div align="center">

<img src="docs/assets/icon.png" alt="Gallium icon: three overlapping amber drops" width="112">

# Gallium

**Talk to your Mac. It listens, looks, acts and answers.**

An open-source voice agent for macOS. Say what you want, and it clicks, types and scrolls in your apps.

[Watch the demo](docs/assets/demo.mp4)　 ·　 [Build it](docs/first-run.md)　 ·　 [Decisions](docs/DECISIONS.md)　 ·　 [Plan](docs/plans/v0.1.md)

</div>

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="https://raw.githubusercontent.com/itslucadev/gallium/main/docs/assets/demo.png">
  <img alt="Someone asks for a shopping note. Gallium opens Notes and types it. Asked to delete the note, Gallium asks first and keeps it when told no." src="docs/assets/demo.webp">
</picture>

<sub>A demo animation on a drawn desktop, made with the app's own orb, pointer and texts. It is not a screen recording, and real tasks take a different time.</sub>

> [!NOTE]
> Early development, built in public. There is no download yet, but you can [build it yourself](#try-it).

## What makes it different

- **No wake word.** It listens all the time and reacts only when you mean it. Voice detection and speech recognition run on your Mac.
- **A real conversation.** Talk over it and it stops at once. Ask a follow-up, change your mind, or just ask a question.
- **Starts while you speak.** Harmless steps like opening an app happen before your sentence is over.
- **Asks before it hurts.** Sending, buying, paying and deleting need your yes by default. No answer counts as no, and it never types passwords.
- **Your mouse stays yours.** Gallium has its own amber pointer. If you move the mouse while it types, it pauses.
- **Your choice of model.** Claude Code or Codex with your own sign-in, or an API key. No subscription to us.

## Things to say

- "Open Safari and look for the weather in Hamburg"
- "Write a note called Groceries with milk and bread"
- "What can you see on my screen?"
- "Delete this note" - it asks first
- "Stop"

Would you rather be quiet? Click the orb and type. Two switches turn off the microphone and the voice, each on its own.

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/itslucadev/gallium/main/docs/assets/how-it-works-dark.svg">
    <img alt="You speak, and your Mac hears it. A fast decision model checks whether you mean Gallium and whether the request is simple. A simple step goes straight to the safety gate, a question or task goes to the main model you chose. The main model sends each next step to the safety gate, which allows, asks or refuses. Allowed steps act in your apps, and what changed goes back to the main model. Its answer comes as voice or text." src="docs/assets/how-it-works-light.svg" width="600">
  </picture>
</p>

The safety gate is code, not a line in a prompt. Every step passes through it, whichever model you choose.

### What leaves your Mac

| Goes to | What |
| --- | --- |
| Nobody | Microphone audio, your voiceprint and your keys. Speech is recognized on your Mac. |
| Main model, your choice | Requests and screenshots |
| Fast decision model, TypeSafe through OpenRouter | The text of what is said near the microphone, also by others, to tell whether you mean Gallium. Window titles and names of controls too. No audio, no screenshots. Only with an OpenRouter key. |
| ElevenLabs | The text of spoken answers. Only with a key; otherwise a voice of macOS speaks. |

## Try it

You need a Mac with Apple silicon, macOS 26, Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/itslucadev/gallium.git
cd gallium
xcodegen generate
xcodebuild build -project Gallium.xcodeproj -scheme Gallium -destination 'platform=macOS,arch=arm64' -derivedDataPath build
open build/Build/Products/Debug/Gallium.app
```

Gallium then leads you through permissions, model and voice. [First run](docs/first-run.md) explains every step, and how to sign the build so that macOS remembers the permissions.

## Under the hood

Swift and SwiftUI with Liquid Glass. The orb is a Metal shader. Each module in [`Packages/`](Packages) builds and tests on its own.

[Why it is built this way](docs/adr)　 ·　 [How speed is measured](docs/speed.md)　 ·　 [Third-party licenses](docs/licenses)

## License

[GPL-3.0](LICENSE)
