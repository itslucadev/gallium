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

- The Xcode project is generated: `xcodegen generate` from `project.yml`. Never commit `*.xcodeproj`.
- Tests: unit tests plus XCUITest UI tests that also drive real apps (Notes, Safari, …). Every UI test run keeps its `.xcresult` and a screen recording under `test-results/<date>-<scenario>/` with the command to repeat it.
- User-facing copy is localized in English and German from the first string (String Catalog).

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
