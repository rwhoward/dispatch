# Factory

A Claude Code plugin for the router + workers pattern. You talk to one router session. It takes tickets from GitHub Issues or Azure DevOps Boards, hands each one to a worker in its own git worktree, and comes back with pull requests. You review them yourself, or let the factory's reviewer review and merge them and send you only the ones that need a person.

## How it works

```text
You
 │  one conversation
 ▼
Router ◄──► Tracker (GitHub Issues or ADO Boards)
 │  picks ready tickets, judges results, asks you only for decisions
 ├──► Worker (own worktree) ──► Tester
 ├──► Worker (own worktree) ──► Tester
 ├──► Merger (updates the branch, pushes, opens the PR)
 ├──► Checker (verifies the pushed branch from a clean checkout)
 ├──► Reviewer (reviews the PR's code, when review is set to agent)
 └──► Watchdog script (flags worktrees that go quiet, and wakes the router to check open PRs)
```

Tickets carry a status marker: a label on GitHub, a tag on ADO.

| Marker | Meaning |
|---|---|
| `factory-draft` | Still being written |
| `factory-ready` | Cleared to build. Only a person sets this |
| `factory-building` | A worker has it |
| `factory-needs-decision` | Waiting on a person |
| `factory-in-review` | PR open and checker passed |
| `factory-needs-human` | The reviewer handed the PR to a person |

A ticket is done when it closes, which happens when its PR merges.

While a PR is in review, the router checks it each time the watchdog exits, about every nine minutes:

- **Review comments and failed CI** go back to the ticket's worker. The fix lands through the merger and checker again.
- **Merge conflicts** go to the merger.
- **A merged PR** closes the ticket if the code host didn't, and its worktree is removed.
- **A PR closed without merging** becomes a decision for you.

On GitHub, only comments from people with write access to the repo count as feedback, and approvals don't count. Once a worker has dealt with the feedback, the router posts a short "Factory sent this feedback to a worker" comment on the PR, so the same feedback isn't sent twice. If the router stops before posting it, the feedback goes to the next worker, so it may be sent again but it isn't lost.

Commits that others push to a PR's branch, such as a reviewer's committed suggestion, are merged in before the worker or merger continues.

## Agent review

With `review` set to `agent`, a reviewer agent reads each PR once the checker passes it. The checker has already shown the change does what the ticket's Eval says, so the reviewer looks at the rest: bugs, security, tests that prove nothing, the repo's own rules, and the calls the worker made without asking. It posts its review on the PR and ends with one of three verdicts:

- **Approve.** With `landing` set to `auto-merge`, the router merges once CI passes, using `mergeMethod`, and only if nobody pushed after the review.
- **Changes.** The findings go back to the ticket's worker, which still has its context. The fix goes through the merger and checker again, and a new reviewer reviews the result, so no reviewer judges its own earlier advice. That's one of the worker's three rounds.
- **Needs a person.** The ticket moves to `factory-needs-human` and the router tells you why. You merge it, or comment and your comment goes to the worker. Once a PR has gone to a person it stays theirs: the router never merges it, even after later fixes are approved.

The reviewer hands a PR to a person when it contradicts a recorded decision, or when it touches an area your repo's `.claude/factory-review.md` says a person must see. Everything else it settles itself. That file also says where the repo records its decisions and what else every review should check. `/factory:init` writes a starting one.

GitHub won't let an account approve its own PR, and the factory opens PRs as you, so the review is posted as a comment. Each factory review ends with a hidden `<!-- factory-review ... -->` marker that the router reads. Everything the factory posts carries such a marker, and that's how the router tells its comments from yours.

## Stopping and restarting

You can stop the router and start it again later. On start it picks up tickets marked `factory-building`, `factory-needs-decision`, `factory-in-review`, or `factory-needs-human` whose ticket branch (`factory/<id>-...` by default) exists on this machine. An interrupted worker's leftover changes are committed to its branch, and a new worker continues from there. Tickets with those markers but no branch here are listed and left alone, since another machine may be working on them. The router creates a ticket's branch before marking it `factory-building`, so a ticket it started always has one. A worktree whose agent stopped before switching to its ticket branch is listed for you to remove.

## Install

Add this repo as a plugin marketplace, using its GitHub `owner/repo` or the path to a local clone:

```bash
claude plugin marketplace add <owner>/factory
```

```bash
claude plugin install factory@factory-marketplace
```

## Set up a repo

In Claude Code, inside the repo:

```text
/factory:init
```

It detects what it can, writes `.claude/factory.json`, checks that `gh` or `az` is ready, and creates the GitHub labels. Commit `.claude/factory.json` so everyone on the repo shares it.

## Use it

1. Write tickets. It reads the code, asks about every open decision, and creates tickets as `factory-draft`. Or sketch a whole roadmap first as rough tickets, and refine each one when you want it built:

   ```text
   /factory:write-tickets <what to build, or a path to a PRD>
   ```

   ```text
   /factory:write-tickets backlog <the roadmap, or a path to it>
   ```

   ```text
   /factory:write-tickets <ticket id to refine>
   ```

   Rough tickets have no Eval, and the router won't build a ticket without one.

2. Review the tickets. When write-tickets finishes, it lists every finished draft and asks which to move to `factory-ready`; it moves only the ones you name. You can also set `factory-ready` yourself later.

3. Start the router:

   ```bash
   claude --agent factory:router --permission-mode auto
   ```

4. Tell it what to do, such as "run whatever's ready" or "build 12 and 14". It comes back when it needs a decision or a PR is ready.

You can answer its decision questions and add tickets while work is running.

## Settings

`.claude/factory.json` in each repo:

| Setting | Values |
|---|---|
| `tracker` | `github` or `ado` |
| `codeHost` | `github` or `azure-repos` |
| `baseBranch` | The branch work starts from and PRs target |
| `branchPrefix` | Start of every ticket branch's name, so ticket 12 is built on `<branchPrefix>12-<slug>`. Defaults to `factory/` |
| `landing` | `pr` leaves merging to a person. `auto-merge` merges after the checker and the PR's CI checks pass. Branch protection still applies: the merge fails rather than bypassing it |
| `mergeMethod` | How the factory merges a PR: `merge` (a merge commit), `squash`, or `rebase`. Defaults to `merge` |
| `review` | `person` leaves code review to people. `agent` has the reviewer review every PR and hand only some to a person. See Agent review |
| `maxWorkers` | How many workers run at once |
| `idlePoll` | Minutes between checks for new `factory-ready` tickets while the router has nothing to do. `0`, or leaving it out, turns this off, and the router waits for you instead |
| `commands` | `setup`, `build`, `test`, and `e2e` commands for the repo. Leave any blank |
| `ado` | Organization, project, repository, work item type, and which field holds the Eval |

## How each tracker stores a ticket

| | GitHub Issues | Azure DevOps Boards |
|---|---|---|
| PRD | Issue body | Description |
| Eval | Issue body | Acceptance Criteria, or Description on the Basic process |
| Status | Labels | Tags |
| Dependencies | `Blocked by: #12` line in the body | Predecessor links |
| Closes on | PR merge, through `Closes #12` | PR completion, through the linked work item |

ADO boards with code on GitHub also work: set `tracker` to `ado` and `codeHost` to `github`. That needs the Azure Boards app connected to the GitHub repo.

## Changing it

- **Models and effort:** the frontmatter in `plugins/factory/agents/`. Everything starts on Opus. Sonnet costs less for long runs, but the reviewer decides what merges without a person, so keep it on the strongest model you can.
- **How agents behave:** the body of each agent file.
- **Another tracker:** add an adapter to `plugins/factory/skills/tracker/references/` with the operations listed in that skill, and add it to the skill's list.

After changing the plugin, validate it and run the tests:

```bash
claude plugin validate plugins/factory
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

## Running the app during checks

When an Eval needs a running app, a tester starts one inside its worker's worktree. That copy runs beside your own dev server and beside other workers' copies, all on one machine. An app with fixed dev ports can't start a second copy, so those checks fail on a port conflict that has nothing to do with the change. Waiting and retrying doesn't help, because your own dev server rarely stops.

The fix belongs in the app, not the factory. Before running more than one worker on checks like these, make the app able to run several copies at once:

- **Ports from the environment.** Read every port the dev setup uses, including proxy targets, from variables, with today's values as defaults so the usual dev command doesn't change.
- **A port per ticket.** Add a dev command that takes the ticket number and picks ports from it, such as a base port plus the number modulo 100. Anyone can then tell which copy is which, and two workers don't collide. Keep port changes strict: a copy that finds its port taken should fail with the port's name, not quietly move to another one its proxy and URLs don't point at.
- **A hostname per copy**, such as `w<ticket>.localhost`. Browsers keep cookies per host, not per port, so copies on one host share sign-ins and a worker's test sign-in can replace yours. Most browsers resolve any `*.localhost` name to the local machine; some dev servers must be told to accept those hosts.
- **Say so in the repo's instructions** (`CLAUDE.md` or `AGENTS.md`): the command to run a copy for a ticket, and that agents never stop a process they didn't start.

Sign-in methods with registered redirect URLs, such as OAuth, usually won't work on the extra copies. Give testers a test sign-in instead.

The tester follows the repo's instructions for starting a copy and gets the ticket ID from its worker. If a port is still taken, it reports the conflict instead of stopping whatever holds the port, and the worker hands it to you as `BLOCKED`.

## Safety

- **`factory-ready` directs the agents.** Anyone who can set it can tell them what to build, so keep that permission to people you trust.
- **Agents act on the PRD and Eval only.** Ticket comments are left out because anyone can comment on a public issue.
- **`landing: pr` keeps a person in the loop.** Branch protection on your base branch is still worth having.
- **`review: agent` with `auto-merge` merges code no person has read.** What reaches you depends on the reviewer's judgment and on what your `.claude/factory-review.md` lists. Without branch protection, as on a free private GitHub repo, nothing on the code host stops a merge: only the router's instructions do.
- **The router's limits are partly instructions.** It has no Write or Edit tools, but it does have Bash for tracker commands.
- **Auto mode isn't a guarantee.** It reviews each action with a classifier, and your organization's admins can turn it off.

## What's been tested

Tested on Claude Code 2.1.317 on Windows, in throwaway repos with a stub `gh` and a local bare `origin`, using `claude -p`.

| Area | Status |
|---|---|
| Router to worker to merger to checker, ending in `factory-in-review` | Tested |
| Worktree isolation, tester started by a worker | Tested |
| Worker stops for a decision, then a resume in the same worktree | Tested |
| Router catching an open decision before starting a worker | Tested |
| Watchdog, idle timer, cleanup, and release scripts | Tested, with `tests/` |
| `/factory:init`, `/factory:write-tickets`, plugin install | Tested |
| `gh` read commands | Run for real against a public repo, except the `pr-status` write-access check and the reworked `HANDLED` and review filters. Their `jq` was only checked against sample JSON |
| `gh` write commands | Not run for real yet |
| Restart pickup, the PR review loop, and the round limit | Not run yet |
| Interactive sessions, including AskUserQuestion | Not run yet |
| Two or more workers at once, merge conflicts, a blocker unblocking a ticket | Not run yet |
| `auto-merge` landing | Not run yet |
| The router's idle poll | Not run yet |
| The reviewer, `factory-needs-human`, and the `pr-review` and `last-review` commands | Not run yet. Their `jq` was only checked to parse |
| ADO Boards and Azure Repos adapters | Not run yet. Written from the Azure CLI docs |

## Limits

- It runs on your machine, so work stops when the session ends or the machine sleeps. Starting the router again picks it back up.
- While a PR is in review, the router wakes about every nine minutes to check it, which costs tokens even when nothing changed. If reviews will take days, stop the router and start it again later. PRs the reviewer handed to a person don't keep it waking: once only those are left, it stops checking until you next talk to it.
- With `idlePoll` on, an idle router keeps waking to look for new tickets, which also costs tokens when nothing changed. With an `idlePoll` over nine minutes it still wakes about every nine, because long-running background commands get killed, but it only checks the tracker once `idlePoll` minutes have passed. Each check also looks at PRs waiting on a person, so their merges and comments are picked up without you talking to it.
- A worker gets three rounds of fixes for gaps, checker failures, reviewer findings, and failed CI before the ticket is marked blocked. The count starts over when the router restarts.
- The watchdog watches for file activity. A long test run that changes no files can get flagged, and the router then just asks that worker for its status.
- On ADO, only tags change. The work item's State doesn't move, so board columns don't follow the ticket until its PR completes.
- Run one router per repo at a time. Nothing enforces this, so two routers can pick up the same `factory-ready` ticket.
- Gitignored files such as `.env` aren't copied into worktrees unless they're listed in `.worktreeinclude`.
- Agent teams aren't used. Workers don't talk to each other, and everything goes through the router.

## License

MIT. See [LICENSE](LICENSE).
