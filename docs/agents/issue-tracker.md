# GitHub issue workflow

GitHub Issues in `itslucadev/gallium` are the source of truth for requests, specifications, and ticket status.
Run every GitHub operation through `gh-axi`, which accepts `gh`-style subcommands and infers the repository from the checkout.
Request JSON fields only when a workflow needs structured output.
A bare GitHub number can name an issue or pull request, so resolve ambiguous references with `gh-axi pr view <number>` and then `gh-axi issue view <number>`.

When a skill says **publish to the issue tracker**, create a GitHub issue.
When a skill says **fetch the relevant ticket**, read the issue and its comments before acting.
Sub-issues: create the child with `--parent <parent>`, or put `Part of #<parent>` at the top of the child body.
Blocking: use GitHub issue dependencies, or a `Blocked by: #<n>` line at the top of the body.

## Triage labels

Use these canonical labels directly:

| Label             | Meaning                                 |
| ----------------- | --------------------------------------- |
| `needs-triage`    | Maintainer evaluation is required       |
| `needs-info`      | Reporter input is required              |
| `ready-for-agent` | Fully specified for an autonomous agent |
| `ready-for-human` | Human implementation is required        |
| `wontfix`         | The request will not be actioned        |

A triage update is complete when the issue body and comments contain the current evidence, exactly one current-state label applies, and any obsolete state label has been removed.

## Pull requests

Pull requests are review artifacts, not a request or triage surface.
Branches, commits and PR submission go through Graphite (`gt`); see `AGENTS.md`.
