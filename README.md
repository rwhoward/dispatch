# Dispatch

A Claude Code plugin for the router + workers pattern. You talk to one router session. It takes tickets from GitHub Issues or Azure DevOps Boards, hands each one to a worker in its own git worktree, and comes back with pull requests. You review them yourself, or let Dispatch's reviewer review and merge them and send you only the ones that need a person.

## How it works

```text
You
 │  one conversation
 ▼
Router ◄──► Tracker (GitHub Issues, ADO Boards, or a local folder)
 │  picks ready tickets, judges results, asks you only for decisions
 ├──► Worker (own worktree) ──► Tester
 ├──► Worker (own worktree) ──► Tester
 ├──► Merger (updates the branch, pushes, opens the PR)
 ├──► Checker (verifies the pushed branch from a clean checkout)
 ├──► Reviewer (reviews the PR's code, when review is set to agent)
 └──► Watchdog script (flags worktrees that go quiet, and wakes the router to check open PRs)
```

Tickets carry a status marker: a label on GitHub, a tag on ADO, or the Status row in a local ticket file.

| Marker | Meaning |
|---|---|
| `dispatch-draft` | Still being written |
| `dispatch-ready` | Cleared to build. Only a person sets this |
| `dispatch-building` | A worker has it |
| `dispatch-needs-decision` | Waiting on a person |
| `dispatch-in-review` | PR open and checker passed |
| `dispatch-needs-human` | The reviewer handed the PR to a person |

A ticket is done when it closes, which happens when its PR merges.

While a PR is in review, the router checks it each time the watchdog exits, about every nine minutes:

- **Review comments and failed CI** go back to the ticket's worker. The fix lands through the merger and checker again.
- **Merge conflicts** go to the merger.
- **A merged PR** closes the ticket if the code host didn't, and its worktree is removed.
- **A PR closed without merging** becomes a decision for you.

On GitHub, only comments from people with write access to the repo count as feedback, and approvals don't count. Once a worker has dealt with the feedback, the router posts a short "Dispatch sent this feedback to a worker" comment on the PR, so the same feedback isn't sent twice. If the router stops before posting it, the feedback goes to the next worker, so it may be sent again but it isn't lost.

Commits that others push to a PR's branch, such as a reviewer's committed suggestion, are merged in before the worker or merger continues.

## Agent review

With `review` set to `agent`, a reviewer agent reads each PR once the checker passes it. The checker has already shown the change does what the ticket's Eval says, so the reviewer looks at the rest: bugs, security, tests that prove nothing, the repo's own rules, and the calls the worker made without asking. It posts its review on the PR and ends with one of three verdicts:

- **Approve.** With `landing` set to `auto-merge`, the router merges once CI passes, using `mergeMethod`, and only if nobody pushed after the review.
- **Changes.** The findings go back to the ticket's worker, which still has its context. The fix goes through the merger and checker again, and a new reviewer reviews the result, so no reviewer judges its own earlier advice. That's one of the worker's three rounds.
- **Needs a person.** The ticket moves to `dispatch-needs-human` and the router tells you why. You merge it, or comment and your comment goes to the worker. Once a PR has gone to a person it stays theirs: the router never merges it, even after later fixes are approved.

The reviewer hands a PR to a person when it contradicts a recorded decision, or when it touches an area your repo's `.claude/dispatch-review.md` says a person must see. Everything else it settles itself. That file also says where the repo records its decisions and what else every review should check. `/dispatch:init` writes a starting one.

GitHub won't let an account approve its own PR, and Dispatch opens PRs as you, so the review is posted as a comment. Each dispatch review ends with a hidden `<!-- dispatch-review ... -->` marker that the router reads. Everything Dispatch posts carries such a marker, and that's how the router tells its comments from yours.

## Isolation

Workers run side by side, and you may have the app running yourself. When checks run the app, each worktree needs its own port and its own data, or they overwrite each other and yours. `isolation` in `.claude/dispatch.json` says how to give a worktree its own:

```json
"isolation": {
  "ports": ["web"],
  "env": {
    "ASPNETCORE_ENVIRONMENT": "Development",
    "ASPNETCORE_URLS": "https://localhost:{port:web}",
    "ConnectionStrings__App": "Server=127.0.0.1,1433;Database=App_{slot};..."
  },
  "start": "docker compose up -d && dotnet run --project src/App --no-launch-profile",
  "url": "https://localhost:{port:web}/",
  "teardown": "docker compose exec -T sql sqlcmd ... -Q \"DROP DATABASE IF EXISTS [App_{slot}]\""
}
```

- **Slot and ports.** Each worktree gets a slot, which is its folder's name in lowercase letters and digits, and a port for each name in `ports`, from 41000 to 41999. Ports are claimed in `~/.dispatch`, so worktrees of every repo on the machine share one pool, and a port something already listens on is skipped.
- **Variables.** Agents run every repo command through `scripts/isolate.sh run`. It sets `env`, with `{slot}` and `{port:<name>}` filled in, plus `DISPATCH_SLOT`, `DISPATCH_PORT_<NAME>`, and `DISPATCH_URL`.
- **The app.** The tester starts it with `isolate.sh start`, which waits until `url` answers, and stops it with `isolate.sh stop`, which ends everything it started.
- **Teardown.** When `cleanup.sh` or `release.sh` removes a worktree, `teardown` runs first with that worktree's variables, so its database goes with it. If that fails, as when Docker isn't running, the worktree is still removed, and the router's `isolate.sh sweep` tries again when it next starts.

Without `isolation`, the tester won't start the app for a check, because its usual port and data may be yours. `/dispatch:init` looks at the repo and proposes a block. You can use it too: `isolate.sh start` in any worktree, the main one included, runs that copy on a port and data of its own.

Sign-in methods with registered redirect URLs, such as OAuth, usually won't work on a worktree's port. Give testers a test sign-in instead.

### Browser checks

The tester drives a headless browser through `scripts/browser.mjs`, which uses playwright-core and the Chrome or Edge already installed. Each run starts its own browser, so testers never share one, and each person in a check has their own cookies. A run reports console errors, content security policy violations, failed requests, and HTTP errors as well as what the check found, and saves screenshots for the tester to look at. `/dispatch:init` checks for it and gives you the install command, which puts playwright-core (about 14 MB) in `~/.dispatch/browser`.

## Stopping and restarting

You can stop the router and start it again later. On start it picks up tickets marked `dispatch-building`, `dispatch-needs-decision`, `dispatch-in-review`, or `dispatch-needs-human` whose ticket branch (`dispatch/<id>-...` by default) exists on this machine. An interrupted worker's leftover changes are committed to its branch, and a new worker continues from there. Tickets with those markers but no branch here are listed and left alone, since another machine may be working on them. The router creates a ticket's branch before marking it `dispatch-building`, so a ticket it started always has one. A worktree whose agent stopped before switching to its ticket branch is listed for you to remove. It also runs `isolate.sh sweep`, which stops the apps of worktrees that are gone, runs their teardown, and frees their ports.

## Install

Add this repo as a plugin marketplace, using its GitHub `owner/repo` or the path to a local clone:

```bash
claude plugin marketplace add <owner>/dispatch
```

```bash
claude plugin install dispatch@dispatch-marketplace
```

## Set up a repo

In Claude Code, inside the repo:

```text
/dispatch:init
```

It detects what it can, writes `.claude/dispatch.json`, checks that `gh` or `az` is ready, and creates the GitHub labels. Commit `.claude/dispatch.json` so everyone on the repo shares it. With the files tracker you can keep it local instead, listed in `.git/info/exclude`: worktrees read the main worktree's copy.

## Use it

1. Write tickets. It reads the code, asks about every open decision, and creates tickets as `dispatch-draft`. Or sketch a whole roadmap first as rough tickets, and refine each one when you want it built:

   ```text
   /dispatch:write-tickets <what to build, or a path to a PRD>
   ```

   ```text
   /dispatch:write-tickets backlog <the roadmap, or a path to it>
   ```

   ```text
   /dispatch:write-tickets <ticket id to refine>
   ```

   Rough tickets have no Eval, and the router won't build a ticket without one.

2. Review the tickets. When write-tickets finishes, it lists every finished draft and asks which to move to `dispatch-ready`; it moves only the ones you name. You can also set `dispatch-ready` yourself later.

3. Start the router:

   ```bash
   claude --agent dispatch:router --permission-mode auto
   ```

4. Tell it what to do, such as "run whatever's ready" or "build 12 and 14". It comes back when it needs a decision or a PR is ready.

You can answer its decision questions and add tickets while work is running.

## Settings

`.claude/dispatch.json` in each repo:

| Setting | Values |
|---|---|
| `tracker` | `github`, `ado`, or `files` |
| `codeHost` | `github` or `azure-repos` |
| `baseBranch` | The branch work starts from and PRs target |
| `branchPrefix` | Start of every ticket branch's name, so ticket 12 is built on `<branchPrefix>12-<slug>`. Defaults to `dispatch/` |
| `landing` | `pr` leaves merging to a person. `auto-merge` merges after the checker and the PR's CI checks pass. Branch protection still applies: the merge fails rather than bypassing it |
| `mergeMethod` | How Dispatch merges a PR: `merge` (a merge commit), `squash`, or `rebase`. Defaults to `merge` |
| `review` | `person` leaves code review to people. `agent` has the reviewer review every PR and hand only some to a person. See Agent review |
| `maxWorkers` | How many workers run at once |
| `idlePoll` | Minutes between checks for new `dispatch-ready` tickets while the router has nothing to do. `0`, or leaving it out, turns this off, and the router waits for you instead |
| `commands` | `setup`, `build`, `test`, and `e2e` commands for the repo. Leave any blank |
| `isolation` | How each worktree gets its own ports and data: `ports`, `env`, `start`, `url`, and `teardown`. See Isolation. Leave it out if checks never run the app |
| `ado` | Organization, project, repository, work item type, and which field holds the Eval. Needed when the tracker or the code host is ADO |
| `files` | `dir`, the tickets folder (absolute, or relative to the repo's main worktree, and outside the repo), and `idPrefix`, the start of each ticket ID, such as `FL-` |

## How each tracker stores a ticket

| | GitHub Issues | Azure DevOps Boards | Files |
|---|---|---|---|
| PRD | Issue body | Description | `## PRD` in `<dir>/<id>-<slug>.md` |
| Eval | Issue body | Acceptance Criteria, or Description on the Basic process | `## Eval` in the same file |
| Status | Labels | Tags | The `Status` row of the file's table |
| Dependencies | `Blocked by: #12` line in the body | Predecessor links | The `Waits on` row |
| Comments | Issue comments | Discussion | `## Log` at the end of the file |
| Closes on | PR merge, through `Closes #12` | PR completion, through the linked work item | The router closes it when its PR merges |

ADO boards with code on GitHub also work: set `tracker` to `ado` and `codeHost` to `github`. That needs the Azure Boards app connected to the GitHub repo.

The files tracker keeps tickets out of any hosted tracker: Markdown files in a folder on your machine, read and changed through `plugins/dispatch/scripts/tickets.sh`. PRs still go to the code host, with a `Ticket: <id>` line instead of a link. People can edit the files by hand, including setting `dispatch-ready`. The folder belongs to one machine, so routers on two machines don't share it.

## Changing it

- **Models and effort:** the frontmatter in `plugins/dispatch/agents/`. Everything starts on Opus. Sonnet costs less for long runs, but the reviewer decides what merges without a person, so keep it on the strongest model you can.
- **How agents behave:** the body of each agent file.
- **Another tracker:** add an adapter to `plugins/dispatch/skills/tracker/references/` with the operations listed in that skill, and add it to the skill's list.

After changing the plugin, validate it and run the tests:

```bash
claude plugin validate plugins/dispatch
```

```bash
bash tests/watchdog.test.sh
```

```bash
bash tests/cleanup.test.sh
```

```bash
bash tests/release.test.sh
```

```bash
bash tests/tickets.test.sh
```

```bash
bash tests/idle-timer.test.sh
```

## Safety

- **`dispatch-ready` directs the agents.** Anyone who can set it can tell them what to build, so keep that permission to people you trust.
- **Agents act on the PRD and Eval only.** Ticket comments are left out because anyone can comment on a public issue.
- **`landing: pr` keeps a person in the loop.** Branch protection on your base branch is still worth having.
- **`review: agent` with `auto-merge` merges code no person has read.** What reaches you depends on the reviewer's judgment and on what your `.claude/dispatch-review.md` lists. Without branch protection, as on a free private GitHub repo, nothing on the code host stops a merge: only the router's instructions do.
- **The router's limits are partly instructions.** It has no Write or Edit tools, but it does have Bash for tracker commands.
- **Auto mode isn't a guarantee.** It reviews each action with a classifier, and your organization's admins can turn it off.

## What's been tested

Tested on Claude Code 2.1.317 on Windows, in throwaway repos with a stub `gh` and a local bare `origin`, using `claude -p`.

| Area | Status |
|---|---|
| Router to worker to merger to checker, ending in `dispatch-in-review` | Tested |
| Worktree isolation, tester started by a worker | Tested |
| Worker stops for a decision, then a resume in the same worktree | Tested |
| Router catching an open decision before starting a worker | Tested |
| Watchdog, idle timer, cleanup, and release scripts | Tested, with `tests/` |
| `/dispatch:init`, `/dispatch:write-tickets`, plugin install | Tested |
| `gh` read commands | Run for real against a public repo, except the `pr-status` write-access check and the reworked `HANDLED` and review filters. Their `jq` was only checked against sample JSON |
| `gh` write commands | Not run for real yet |
| Restart pickup, the PR review loop, and the round limit | Not run yet |
| Interactive sessions, including AskUserQuestion | Not run yet |
| Two or more workers at once, merge conflicts, a blocker unblocking a ticket | Not run yet |
| `auto-merge` landing | Not run yet |
| The router's idle poll | Not run yet |
| The reviewer, `dispatch-needs-human`, and the `pr-review` and `last-review` commands | Not run yet. Their `jq` was only checked to parse |
| ADO Boards and Azure Repos adapters | Not run yet. Written from the Azure CLI docs |

## Limits

- It runs on your machine, so work stops when the session ends or the machine sleeps. Starting the router again picks it back up.
- While a PR is in review, the router wakes about every nine minutes to check it, which costs tokens even when nothing changed. If reviews will take days, stop the router and start it again later. PRs the reviewer handed to a person don't keep it waking: once only those are left, it stops checking until you next talk to it.
- With `idlePoll` on, an idle router keeps waking to look for new tickets, which also costs tokens when nothing changed. With an `idlePoll` over nine minutes it still wakes about every nine, because long-running background commands get killed, but it only checks the tracker once `idlePoll` minutes have passed. Each check also looks at PRs waiting on a person, so their merges and comments are picked up without you talking to it.
- A worker gets three rounds of fixes for gaps, checker failures, reviewer findings, and failed CI before the ticket is marked blocked. The count starts over when the router restarts.
- The watchdog watches for file activity. A long test run that changes no files can get flagged, and the router then just asks that worker for its status.
- On ADO, only tags change. The work item's State doesn't move, so board columns don't follow the ticket until its PR completes.
- Run one router per repo at a time. Nothing enforces this, so two routers can pick up the same `dispatch-ready` ticket.
- Gitignored files such as `.env` aren't copied into worktrees unless they're listed in `.worktreeinclude`.
- Agent teams aren't used. Workers don't talk to each other, and everything goes through the router.

## License

MIT. See [LICENSE](LICENSE).
