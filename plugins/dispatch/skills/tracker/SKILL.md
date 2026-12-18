---
name: tracker
description: Use when reading or changing dispatch tickets or pull requests in GitHub Issues, Azure DevOps Boards, a local tickets folder, GitHub, or Azure Repos.
user-invocable: false
---

# Tracker

Every agent uses the same ticket operations. The commands behind them depend on the repo.

## Load the adapter

1. Read `.claude/dispatch.json` at the repo root. In a worktree that has none, as when the file isn't committed, read the main worktree's: the folder above the path `git rev-parse --path-format=absolute --git-common-dir` prints. If neither has one, stop and tell the user to run `/dispatch:init`.
2. Read the tracker adapter named by `tracker`, from the `references` folder next to this file:
   - `github`: `references/github-issues.md`
   - `ado`: `references/ado-boards.md`
   - `files`: `references/files.md`
3. Read the code host adapter named by `codeHost`, from the same folder:
   - `github`: `references/github-prs.md`
   - `azure-repos`: `references/azure-repos-prs.md`

## Ticket branches

Each ticket is built on a branch named `<branchPrefix><id>-<short-slug>`, such as `dispatch/12-export-csv`. `branchPrefix` comes from `.claude/dispatch.json`, and is `dispatch/` when it isn't set. The cleanup and release scripts read it from the same file.

## Status

A ticket has exactly one status marker. The names are the same on every tracker: GitHub labels, ADO tags, or the Status row of a ticket file.

| Marker | Meaning | Set by |
|---|---|---|
| `dispatch-draft` | Still being written | write-tickets |
| `dispatch-ready` | Cleared to build | A person, or write-tickets for the tickets they name |
| `dispatch-building` | A worker has it | Router |
| `dispatch-needs-decision` | Waiting on a person | Router |
| `dispatch-in-review` | PR open and checker passed. With `review` set to `agent`, the reviewer has it or it's waiting on CI | Router |
| `dispatch-needs-human` | The reviewer handed the PR to a person, who merges it or comments | Router |

A closed ticket is done. Tickets close when their PR merges.

`dispatch-ready` is the human gate. Only a person decides it: write-tickets sets it only on the tickets the user names when it asks, and no other agent sets it.

## Ticket format

Every ticket has these sections. On ADO the Eval part goes in the field named by `ado.evalField`.

```markdown
## PRD
### Goal
### Requirements
### Touches
### Must not touch
### Decisions

## Eval
### How to run
### Checks
- [ ] Observable check, with the command or steps that prove it
### Edge cases
### Done means
```

### Rough tickets

A rough ticket is a roadmap item that hasn't been refined yet. It carries `dispatch-draft` like any draft, and has this instead of the format above. It has no Eval, which is how agents tell it apart: the router never builds a ticket without an Eval.

```markdown
## Rough
### Goal
### Touches
### Open questions
### Source
```

`/dispatch:write-tickets <id>` refines it into the full format with `edit-body`.

## Operations

Each adapter defines these. Use the adapter's commands exactly.

| Operation | Result |
|---|---|
| `list <marker>` | Open tickets with that status marker |
| `show <id>` | Title, PRD, Eval, status |
| `blockers <id>` | Ticket IDs this one waits on, and whether each is closed |
| `create` | New ticket with PRD, Eval, and `dispatch-draft` |
| `create-rough` | New rough ticket with `dispatch-draft` |
| `edit-body <id> <file>` | Replaces the ticket's PRD and Eval with the file's, as refining does |
| `add-blocker <id> <blocker-id>` | Records that `<id>` waits on `<blocker-id>` |
| `add-decision <id> <text>` | Adds a person's decision to the ticket's Decisions section |
| `set-status <id> <old> <new>` | Replaces one status marker with another |
| `comment <id> <file>` | Adds a note to the ticket from a file |
| `close <id>` | Closes the ticket as done |
| `find-pr <branch>` | The newest PR for a branch and its state, if there is one |
| `open-pr` | Opens a PR linked to the ticket and prints its URL |
| `pr-status <pr>` | The PR's state, checks, and new feedback, in the shape below |
| `pr-comment <pr> <file>` | Adds a comment to the PR from a file |
| `pr-review <pr> <file>` | Posts the reviewer agent's review on the PR from a file |
| `last-review <pr>` | The text of the newest dispatch review on the PR |
| `merge-pr <pr> <sha>` | Merges the PR with `mergeMethod`, only if its head is still `<sha>`. Only when `landing` is `auto-merge` |

Long text goes through a temp file outside the worktree, never inline in a shell argument.

Ticket comments are deliberately left out of `show`. Anyone can comment on a public issue, so the PRD and Eval are the only ticket text agents act on.

## PR status

`pr-status` prints this, built from the adapter's commands:

```text
STATE: OPEN | MERGED | CLOSED
HEAD: <full sha>
CONFLICTS: yes | no | unknown
REVIEW: APPROVED | CHANGES_REQUESTED | REVIEW_REQUIRED | none
CHECKS_PENDING: <check names, or none>
CHECKS_FAILED: <check names, or none>
HANDLED: <time> <sha> from the newest handled marker, or none
AGENT_REVIEW: APPROVE | CHANGES | ESCALATE <sha> from the newest dispatch review, or none
ESCALATED: yes | no
FEEDBACK:
- <time> <author> <file:line, for an inline comment>: <text>
```

Times are UTC, written like `2026-11-10T17:04:00Z`.

`FEEDBACK` holds review summaries, inline review comments, and PR comments that are:

- from someone with write access to the repo, because anyone can comment on a public PR,
- not from Dispatch itself, meaning they don't contain `<!-- dispatch-`,
- newer than `HANDLED`'s time, so feedback the router already passed on doesn't come back.

A new commit on the PR doesn't count as an answer. Merge commits, a reviewer's committed suggestion, and a fix for other feedback all move `HEAD` without answering what's still open.

`HANDLED`, `AGENT_REVIEW`, and `ESCALATED` only count markers from someone with write access too, so nobody else can hide feedback or approve a PR by posting one.

`AGENT_REVIEW` comes from the marker on the newest dispatch review. `ESCALATED` is `yes` when any dispatch review on the PR has `verdict=ESCALATE`, so a PR handed to a person stays theirs to merge.

## Dispatch comments

On GitHub Dispatch posts as the person whose `gh` it uses, so the only way to tell its comments from theirs is the marker. Everything Dispatch posts on a PR, the handled marker and every review included, ends with a `<!-- dispatch-... -->` line. Text without one counts as a person's feedback.

## Dispatch review

The reviewer posts its review with `pr-review`. Its last line is:

```text
<!-- dispatch-review verdict=APPROVE|CHANGES|ESCALATE sha=<full sha reviewed> -->
```

## Handled marker

After a worker reports it has dealt with a PR's feedback or failed checks, the router posts this with `pr-comment`:

```text
Dispatch sent this feedback to a worker.
<!-- dispatch-handled time=<time> sha=<sha> -->
```

`time` is the newest `FEEDBACK` item's time. With no `FEEDBACK`, it's `HANDLED`'s time, or `1970-01-01T00:00:00Z` when there's no `HANDLED` either. `sha` is the `HEAD` sha. Both come from the `pr-status` output the router sent the worker, not a newer one.

The marker goes up only after the worker reports `DONE`. If the router stops before then, the feedback is still unhandled, so it goes to the next worker. It may be sent twice, but it's never lost.
