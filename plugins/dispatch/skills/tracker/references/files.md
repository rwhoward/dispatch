# Files adapter

Tickets are Markdown files in a folder on this machine, so nothing goes to a hosted tracker. Use it to keep tickets local, such as while a client's board isn't ready for them.

Every operation is a call to the tracker script. Run it from inside the repo, in any of its worktrees:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/tickets.sh" <operation> <arguments>
```

`TICKETS` below stands for `bash "${CLAUDE_PLUGIN_ROOT}/scripts/tickets.sh"`.

## Settings

From `.claude/dispatch.json`:

| Setting | Holds |
|---|---|
| `files.dir` | The tickets folder: an absolute path, or one relative to the repo's main worktree, such as `../myrepo-tickets`. Every worktree uses the same folder. Keep it outside the repo, so a ticket's status never changes with the branch |
| `files.idPrefix` | The start of each ticket ID, such as `FL-`. New tickets are numbered after the highest one in the folder: `FL-07`, `FL-08` |

The script finds `.claude/dispatch.json` in the current worktree, or in the main worktree when the current one has none. A repo that keeps its tracker local can therefore leave the file uncommitted.

## A ticket file

Each ticket is `<id>-<slug>.md` in the folder:

```markdown
# FL-07 Export the report as CSV

| | |
|---|---|
| Status | dispatch-ready |
| Waits on | FL-03, FL-05 |
| Size | M |

## PRD
...

## Eval
...

## Log

### 2026-11-10T17:04:00Z

Comments, oldest first.
```

- The first line is `# <id> <title>`.
- The table before the first `##` heading holds the ticket's fields. `Status` is its status marker, or `closed` once it's done. `Waits on` lists the tickets it waits on, or `none`; any text in it other than ticket IDs, such as "Frier Levitt's answer", is a note and is ignored. Other rows are for people and the script leaves them alone.
- The body is `## PRD` and `## Eval`, or `## Rough` for a rough ticket.
- `## Log` holds comments. `show` leaves it out, as other trackers leave comments out of `show`.

People can edit the files by hand, including setting `dispatch-ready`. Keep the table's two columns and the headings as they are.

## list

```bash
TICKETS list <marker>
```

Prints `<id>`, a tab, and the title, one ticket a line.

## show

```bash
TICKETS show <id>
```

Prints the title, the table with the status, and the PRD and Eval, or the rough sections.

## blockers

```bash
TICKETS blockers <id>
```

Prints each blocker's ID, a tab, and `open`, `closed`, or `missing`. The ticket is unblocked when every blocker prints `closed`. A `missing` blocker has no file in the folder: tell the user, and hold the ticket.

## create

Write the PRD and Eval, as Markdown, to one file outside the worktree, then:

```bash
TICKETS create "<title>" <file>
```

Prints the new ticket's ID. It starts as `dispatch-draft`, waiting on nothing.

## create-rough

The same as `create`, with the rough ticket as the body:

```bash
TICKETS create-rough "<title>" <file>
```

## edit-body

Write the new PRD and Eval to a file, then:

```bash
TICKETS edit-body <id> <file>
```

The title, the table and the comments stay as they are.

## add-blocker

```bash
TICKETS add-blocker <id> <blocker-id>
```

## add-decision

```bash
TICKETS add-decision <id> "<decision>"
```

Adds the decision as the last item under `### Decisions`.

## set-status

```bash
TICKETS set-status <id> <old> <new>
```

Refuses, and changes nothing, when the ticket's status isn't `<old>`.

## comment

Write the comment to a file outside the worktree, then:

```bash
TICKETS comment <id> <file>
```

## close

Nothing closes a ticket by itself when its PR merges. The router closes it.

```bash
TICKETS close <id>
```
