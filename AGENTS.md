# Gallium

Native macOS 26 app (Apple silicon) in Swift: an always-listening voice and screen agent that sees the screen, acts through the Accessibility API and talks back. Open source under GPL-3.0, public from day one.

- Founding decisions: `docs/DECISIONS.md`. Build plan and status: `docs/plans/v0.1.md`.
- Product language: `GLOSSARY.md` (created when terms settle). Later decisions: `docs/adr/`.

## Hard rules

- All code is original. Never copy code, prompts or assets from other projects into this repo. Third-party code enters only as a declared dependency (SwiftPM) whose license is GPL-3.0-compatible, listed in `docs/licenses/`.
- Reference material lives outside the repo, in `~/Developer/gallium-refs/`. Read it for ideas only. Never name, link or cite it in committed files, commit messages, issues or PRs.
- Swift only. No Python, Node or Rust in the app. The website (`website/`) is the only non-Swift part.
- Never commit keys, tokens, signing identities or personal data. Keys live in the Keychain; local signing in `Config/*.local.xcconfig` (git-ignored).

## Build and test

- Needs Xcode 27 and XcodeGen (`brew install xcodegen`). No keys, no account.
- Fast checks (format lint and unit tests of every package): `scripts/check`. One module: `scripts/check Hearing`. Fix formatting: `xcrun swift-format format -i --recursive Packages App UITests`.
- App: `xcodegen generate`, then `xcodebuild build -project Gallium.xcodeproj -scheme Gallium -destination 'platform=macOS,arch=arm64' -derivedDataPath build`; it lands in `build/Build/Products/Debug/Gallium.app`. The project is generated from `project.yml`; never commit `*.xcodeproj`.
- App composition with fakes, opens nothing: `xcodebuild test -project Gallium.xcodeproj -scheme GalliumTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build`. First start and UI tests: `docs/first-run.md`.
- UI tests drive the real app and move the pointer, so run them only on a free Mac: the same command with `test` and `-resultBundlePath test-results/<date>-<scenario>/run.xcresult`. `build-for-testing` only compiles them, as CI does. Every run keeps its `.xcresult` and a screen recording there, with the command to repeat it.
- Signing: ad hoc by default, and macOS then forgets permissions on every rebuild. To keep them, copy `Config/Signing.example.xcconfig` to `Config/Signing.local.xcconfig` (git-ignored) and set your team.
- User-facing copy is localized in English and German from the first string (String Catalog).

## Layout

- `App/` is the composition root: it creates the modules and connects them, nothing else.
- `Packages/<Module>/` is one local Swift package per module: Core, Downloads, Hearing, LocalModel, LocalRuntime, Decider, Models, Pilot, Voice, Session, Store, UI. Core holds the shared types, the state machine and the tool contract.
- Hearing, LocalModel, Decider, Models, Pilot, Voice and Session have two targets: `<Module>` is the interface with its value types and fake, `<Module>Live` the implementation. Depend on the interface; only `App/` imports a `Live` target, besides the tests and developer tools of the same package. So a module builds and tests while another one is being changed.
- Text shown to the user lives in the String Catalog of its package. `Packages/Speed` is no module but the bench for waiting times (`docs/speed.md`); it may import every `Live` target. A new dependency is pinned to an exact version and recorded in `docs/licenses/`.

## Git

- Branches, commits and PRs through Graphite: `gt create -am "msg"`, `gt submit --stack --no-interactive`. Small stacked PRs per logical step.
- Every other GitHub operation through `gh-axi`. PR titles start with the Jira key.

## Agent skills

### Issue tracker

Jira project `GAL`, via the `jira` CLI. GitHub Issues only take outside reports. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context. See `docs/agents/domain.md`.

### pstack

Claude Code plugin, enabled for this repo in `.claude/settings.json`. Run `/pstack:setup-pstack` once per machine; use `/pstack:poteto-mode` for rigorous engineering work.
