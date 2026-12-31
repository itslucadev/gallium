# Founding decisions

Settled on 22 Dec 2026 before any code. Later changes get an ADR in `docs/adr/` that names the decision it replaces.

## Product

- **Gallium** is a Mac agent you talk to. It sees the screen, clicks and types for you, answers out loud and holds a flowing conversation: you can interrupt it, ask follow-ups or just ask a question without any action.
- macOS 26 or later on Apple silicon only. Works in every country, with no US account and no subscription to us.
- Mascot and the symbol in the top pill: the liquid-metal orb (`design/orb/liquid-orb.wgsl` is the original shader, to be ported to Metal).
- Logo and app icon: three see-through amber drops that overlap, drawn with the light of the orb (`design/icon/main.swift`). They are glass layers in `App/AppIcon.icon`, so macOS can show the icon light, dark, clear and tinted (Lucas, 24 Dec 2026).
- UI is native SwiftUI with Liquid Glass. Interaction details are studied from recorded real-app patterns before building.
- UI languages: English and German. Speech in any language the recognizer supports; Gallium answers in the language you spoke.

## Listening and speaking

- Always listening, no wake word. Whatever is said near the open microphone is listened to (Lucas, 24 Dec 2026). Four layers keep it sane:
  1. Voice activity detection runs locally and gates everything else.
  2. Echo cancellation, so Gallium never hears itself or media playing on the Mac.
  3. Voice ID: a local voiceprint, so Gallium knows whether it is the enrolled user. It is information, not a gate (ADR 0005). It is learned from three German and three English sentences, whatever the interface language; one of the languages can be skipped (ADR 0002).
  4. An addressee check by the fast decision model: is this utterance meant for Gallium? It alone decides that, for every voice.
- While a voice is enrolled, a request in a voice that is not confirmed is untrusted: it may ask for anything, but every risky step needs a yes, in every confirmation mode. A spoken yes and the end of a pause need the confirmed voice or the held talk key; "no" and "stop" count from anyone (ADR 0005), except during a dictation (ADR 0006).
- Gallium begins while the user still speaks (Luca, 26 Dec 2026, ADR 0009): harmless steps that are easy to undo happen at once, everything else is only prepared until the sentence is over.
- Fixed sentences come before every model (Luca, 30 Dec 2026): tabs, back, reload, zoom, top and bottom of a page, undo, select all, minimizing, and a search whose place was said ("search the web for"). Only whole sentences count, one word more is for a model. The decision model still judges whether Gallium is meant; it does not judge the risk of these keys, because the code knows them and none loses anything.
- "The browser", "my mail app" and the like mean the default app chosen in macOS (Luca, 27 Dec 2026), unless an app is really called that. Closing is about the one that is open.
- Whoever speaks silences Gallium at once, and "stop" counts without waiting for the end of speech (Luca, 26 Dec 2026, ADR 0010).
- A small model on the Mac can do single steps that the decision model cannot name, as an option that is off by default (Luca, 27 Dec 2026, ADR 0011). The decision model still judges, and the gate is the same.
- Default hotkeys, all configurable: talk Control-Option-Space, Mic off Control-Option-M, Voice off Control-Option-V.
- The talk key is active only while it has a use; the rest of the time other apps get the keys (Lucas, 24 Dec 2026): when Gallium listens only while it is held, when the microphone is switched off, while the user dictates into another app (ADR 0006), and while a confirmation or question is open. The last one because a short "yes" is often under the half second that voice ID needs, so with an enrolled voice the key is the sure way to say it.
- At rest only the orb is on the screen. The switches appear while the pointer is over it, a field for typing after a click, status text only while there is something to say. Status and field hang below the orb, the switches appear on both sides, and the orb never moves (Luca, 25 Dec 2026). Everything around the orb turns light or dark with what lies behind it, not with the setting of the Mac.
- When Gallium cannot hear or work (microphone off, a call, a dictation, no sign-in, offline), the orb turns gray but keeps moving and can still be clicked (Lucas, 24 Dec 2026). A dictation shows nothing else, not even under the pointer (Luca, 25 Dec 2026).
- Gallium opens websites in a new tab and never over a page the user has open (Luca, 26 Dec 2026): in the browser in front, otherwise in the default one, which it brings to the front.
- Gallium's own pointer is an amber arrowhead in a soft glow. It comes out of the orb, swings to its target on a curve with the tip ahead and rocks while the model thinks. With Reduce Motion it only jumps.
- Two independent switches beside the orb, in the menu bar and as hotkeys:
  - **Mic off**: Gallium hears nothing and releases the microphone. Holding the talk key opens it for just that long, and the switch stays off.
  - **Voice off**: Gallium answers only as a text overlay (a café, a meeting room).
- Order after the hearing prototype (ADR 0002): echo cancellation, a level gate, voice detection, voice ID, recognition, addressee check. Always-on is the default (Lucas, 24 Dec 2026), ahead of the live test; holding the talk key alone is a choice in the settings.
- The mic pauses automatically during calls.
- While the user dictates into another app, Gallium is quiet (Lucas, 24 Dec 2026, ADR 0006): nothing said counts, nothing is said aloud, a running task goes on. It is told from the other app opening the microphone, never from what is said. The held talk key still means Gallium. Apps that hold the mic permanently must not break listening, and a browser never counts as dictating.
- When Gallium heard something and did not take it, a card says so only where there is a reason and something helps: it was called by name or the sentence came twice, no key, no connection, a voiceprint that often fails. "Yes, I meant you" runs exactly those words once, always untrusted. Words are kept for 20 s at most, in memory only. The voiceprint never learns by itself (ADR 0007).
- Speech recognition: Parakeet, on device. Speech under 1.5 s is also recognized after a short German and English clip, and the surest text counts. The system voices of the Mac make the clips in memory; none are shipped (ADR 0002). The user can choose another measured model in the settings (ADR 0012) or add one by its address on Hugging Face, which Gallium marks as not checked (ADR 0013; both Luca, 30 Dec 2026). Parakeet v3 stays the standard; Qwen3-ASR was measured and is not offered.
- Speech output: ElevenLabs by default, system voice as fallback; Fish Audio and OpenRouter voices follow in v0.2.

## Models and cost

1. **Fast decision model ("System 1")**: TypeSafe Jev does simple actions itself (open an app, click a named button, scroll), routes the rest, and judges addressee and risk.
2. **Main model**: any provider, default Claude Haiku 5.5 through Claude Code. Two routes: installed agents on the user's own sign-in (Claude Code, Codex, any ACP agent such as Antigravity, Cursor and OpenCode, and Pi), or an API key for OpenRouter or any OpenAI-compatible address. Agents run unmodified with their own loop and get only Gallium's tools, through a local MCP server or the agent's own tool interface (ADR 0004); the safety gate sits inside those tools, and the agents' own shell, file and web tools stay off. Harder or stuck jobs may escalate to a bigger model.
3. **Local**: an MLX provider for a fully offline mode (v0.2).
- Safety gate in code, not only in the prompt: sending, buying, paying and deleting need confirmation, and no answer counts as no. Closing windows and quitting apps need none, since the app itself asks about unsaved changes.
- Only what cannot be taken back deserves a question (Luca, 27 Dec 2026): sending, buying, paying, deleting, and what is as final (agreeing to terms, giving access, cancelling a contract, weakening the protection of the Mac), also personal data in an address the model wrote. That a step, field or button is unknown is never a reason, for no voice and in no mode.
- Every provider offers its models in the settings, installed agents too (Luca, 27 Dec 2026).
- Gallium asks because of what a step causes, never because it is unsure (Lucas, 24 Dec 2026, ADR 0008): when a step is hard to undo, commits the user to something or weakens what protects them.
- Everything that only leads there is free, for every voice: looking, opening, searching, moving about, filling in. It is asked about only if it could itself have such an effect.
- Doubt about who is asking, or a request that is risky as a whole, makes Gallium more careful. The user chooses how often it asks. That choice counts only for their own requests and never lifts a hard limit.
- The mouse belongs to the user (Lucas, 25 Dec 2026). Using it means taking over only while Gallium itself types or scrolls, and not while it thinks or waits. A step that needs the mouse or keys waits until the user has let go of the mouse.
- "Open Google" and other well-known websites open at once, without the main model. An app of that name comes first.
- Gallium can be seen in screenshots and shared screens (Lucas, 25 Dec 2026). Only the pictures it takes for the model leave it out.
- Done things stay silent: after an action Gallium says something only if it is news, a question or a failure.
- A plan is a checklist on the screen: for longer tasks or on request, ticked off step by step.
- Passwords: Gallium never types them; at a login it hands over to the user. Password manager support is deferred.

- The settings do not show usage or cost (Lucas, 24 Dec 2026).

## Settings

- Six pages: General, Listening, Voice, Model, Privacy and, at the very bottom, About Gallium (Lucas, 24 Dec 2026). Permissions and where the data goes share the Privacy page; "Open at login" is in General and not in the menu; version, links, updates and licenses are on About, which is no window of its own.
- One pop-up for the voice, with a play button. A sample is spoken in the language of the voice, or of the interface if the voice speaks all; there is no choice of a sample language.
- Native controls, in Gallium's amber whatever the accent of the Mac.

## Onboarding

- First launch: the orb greets, then permissions with drag-the-app-into-the-list panels (PermissionFlow) for Accessibility and Screen Recording, system prompts for Microphone and System Audio, voice enrollment, then model access (an installed agent or an API key) and optional Jev and voice keys.

## Scope

- **v0.1 (launch)**: onboarding, orb pill, always-on listening with all four layers, both switches, Parakeet, Jev, main model through installed agents or an API key, ElevenLabs, safety gate, text input as an alternative to voice.
- **v0.2**: Fish Audio and OpenRouter voices, MLX and local-only mode, guide mode (point and explain without acting), per-app notes learned from mistakes.

## Code and repository

- Swift only, written from scratch. No fork; no code, prompts or assets from other projects. Reference material stays outside the repo and is never named in it.
- License: GPL-3.0. Switch to MIT only if a sponsor requires it.
- Distribution: notarized DMG with Sparkle updates from GitHub Releases. No Mac App Store (incompatible with GPL).
- Repo `itslucadev/gallium`, public from day one, on the personal account for the portfolio; may move to an organization later (GitHub redirects).
- Xcode project generated by XcodeGen from `project.yml`.
- Tests: XCUITest, also against real apps; every run keeps `.xcresult` plus a screen recording.

## Website

- Astro, static, in `website/`, English and German, the orb as a live WebGL shader in the hero, a waitlist through Resend with double opt-in.
- Hosted on Cloudflare Pages (`*.pages.dev` until the domain exists). Domain `getgallium.app` is bought when v0.1 ships.
- Comparisons with other products state only what public sources confirm.

## Growth

- Build in public from now on, through Lucas's personal X and LinkedIn. Every post is drafted, approved by Lucas, then posted through the browser.
- Launch on Product Hunt, Show HN, r/macapps and r/LocalLLaMA with a 30 to 60 second demo video.
- Sponsorship and open-source credit requests to OpenRouter, TypeSafe, ElevenLabs, Fish Audio and Anthropic through their web forms, after the first demo video. Each request is approved by Lucas before sending.
