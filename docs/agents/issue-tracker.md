# Issue workflow

Jira project `GAL` (https://itslucadev.atlassian.net) is the source of truth for specs, tickets and their status.
Use the `jira` CLI with `-p GAL`, or the Jira tools in `composio` where the CLI is missing.

- Read a ticket with its comments: `jira issue view GAL-<n> --comments 20 --plain`.
- Create: `jira issue create -p GAL -t Task -P <epic> -s "<title>" -T <body.md> -l <label> --no-input`.
- Blocking: `jira issue link <blocker> <blocked> Blocks`. A ticket can start once every ticket that blocks it is Done.
- Move: `jira issue move GAL-<n> "In Progress"`, then `Done` once its PR is merged.

When a skill says **publish to the issue tracker**, create a Jira issue: a spec is an Epic, its tickets are Tasks with that Epic as parent.
When a skill says **fetch the relevant ticket**, read the Jira issue, its comments, its parent and its blockers before acting.
Name the key in the PR title, for example `GAL-6: App skeleton with CI`.

GitHub Issues are only for reports from outside contributors. Triage one there, then create the Jira ticket for the work.

## Triage labels

Use these canonical labels directly, in Jira and on GitHub:

| Label             | Meaning                                 |
| ----------------- | --------------------------------------- |
| `needs-triage`    | Maintainer evaluation is required       |
| `needs-info`      | Input from Lucas or the reporter is required |
| `ready-for-agent` | Fully specified for an autonomous agent |
| `ready-for-human` | A human has to do it                    |
| `wontfix`         | The request will not be actioned        |

`ready-for-agent` means nothing is missing except the tickets that block it. A ticket that still needs a key, a decision or an account from Lucas is `needs-info` and says what is missing.
Exactly one of these labels applies at a time.

## Pull requests

Pull requests are review artifacts, not a request or triage surface.
Branches and commits go through plain `git`, PRs through `gh-axi`; see `AGENTS.md`.
