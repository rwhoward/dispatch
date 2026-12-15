---
name: init
description: Use when setting up a repo for Dispatch or when .claude/dispatch.json is missing.
disable-model-invocation: true
---

# Init

Set up this repo for Dispatch. Fill in everything you can detect, and ask only about the rest.

## Steps

1. Confirm this is a git repo with an `origin` remote. Stop if it isn't.
2. Read `git remote get-url origin`:
   - `github.com`: `codeHost` is `github`
   - `dev.azure.com` or `visualstudio.com`: `codeHost` is `azure-repos`, and the URL gives `ado.organization`, `ado.project`, and `ado.repository`
3. Ask which tracker the repo uses, suggesting the one that matches the code host: `github` (GitHub Issues), `ado` (Azure DevOps Boards), or `files` (Markdown files in a folder on this machine, for tickets kept out of any hosted tracker).
4. If the tracker is `ado`:
   - Get `ado.organization` and `ado.project` if the remote didn't give them.
   - Ask for the work item type: `User Story` (Agile), `Product Backlog Item` (Scrum), `Requirement` (CMMI), or `Issue` (Basic).
   - For Basic, set `ado.evalField` to `System.Description`.
   If the tracker is `files`:
   - Ask for `files.dir`, the tickets folder. Suggest a folder beside the repo, such as `../<repo>-tickets`, written relative to the repo root. It must be outside the repo, so a ticket's status doesn't change with the branch. If it doesn't exist, ask before creating it.
   - Ask for `files.idPrefix`, the start of each ticket ID, such as `FL-`. If the folder already holds tickets, suggest the prefix they use.
   - Ask whether to commit `.claude/dispatch.json`. A local tracker usually means keeping it local: add `.claude/dispatch.json` to `.git/info/exclude` instead. Worktrees find the main worktree's copy.
5. Set `baseBranch` from `git symbolic-ref --short refs/remotes/origin/HEAD`, without the `origin/` prefix. If that ref isn't set, read the `ref: refs/heads/<branch>` line from `git ls-remote --symref origin HEAD`.
   - Set `branchPrefix` to `dispatch/` unless the repo's own instructions (`CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING.md`) name a branch convention. If they do, suggest a prefix that follows it, such as `claude/`, and ask.
   - Set `mergeMethod` to what the repo allows. On GitHub, read `gh api "repos/{owner}/{repo}" --jq '{allow_merge_commit, allow_squash_merge, allow_rebase_merge}'`. Use `merge` when it's allowed, and ask when only the others are.
6. Fill in `commands` from what the repo uses, such as `package.json` scripts or a `.sln` file. Leave a command empty if you can't tell, and say so.
   - Work out whether the app needs `isolation`. It does when checks run it and it listens on a fixed port, or keeps data in a database, cache, or storage that a person's own copy uses too. Look at launch settings, `package.json` scripts, `.env` files, `docker-compose.yml`, and connection strings in config. If it does, propose the block and ask before writing it:
     - `ports`: a name for each port the app listens on.
     - `env`: the variables that move the app to those ports and to data of its own, using `{port:<name>}` and `{slot}`. Each worktree's `{slot}` is its own, so a database named `app_{slot}` is a new one per worktree. Check that the app really reads each variable: ASP.NET Core reads `Section__Key` for `Section:Key`, and Node apps read `process.env`. Include every setting that names the port, not only the one that binds it.
     - `start`: the command that starts the app with those variables. It must not take the port from a launch profile, so use `dotnet run --no-launch-profile` and set `ASPNETCORE_ENVIRONMENT` in `env`. Shared services it needs, such as `docker compose up -d`, can go first.
     - `url`: an address that answers once the app is up, such as `http://localhost:{port:web}/`.
     - `teardown`: the command that deletes a worktree's own data, such as dropping its database. It runs when the worktree is removed. It must exit non-zero when the delete fails, so the slot is kept and tried again: `sqlcmd`, for one, needs `-b` for that. On Windows these commands run in Git Bash, which rewrites arguments that look like Unix paths, such as `/opt/mssql-tools18/bin/sqlcmd`, before they reach a Windows program like `docker`. Start such a command with `MSYS_NO_PATHCONV=1`.
     When the user agrees, try it from the main worktree: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/isolate.sh" start` prints the URL and the app answers there. Then run `isolate.sh stop`, and `isolate.sh teardown <main worktree path>` to delete the data it made.
7. Ask for `landing`: `pr` leaves every PR for a person to merge, and `auto-merge` merges after the checker and the PR's CI checks pass. Branch protection still applies, because the merge fails rather than bypassing it. Suggest `pr`.
   - Ask for `review`: `person` leaves code review to people, and `agent` has Dispatch's reviewer review every PR after the checker passes it. With `agent` and `auto-merge`, PRs the reviewer approves merge once CI passes, and only PRs it hands to a person wait. Suggest `person` unless they want to stop reading every PR.
   - Ask for `idlePoll`: how many minutes an idle router waits between checks for new `dispatch-ready` tickets, or `0` to have it wait for the user. Each check costs tokens, so suggest `0`, or `30` or more if they want tickets picked up without starting the router.
   - If `review` is `agent` and `.claude/dispatch-review.md` doesn't exist, write it from `${CLAUDE_PLUGIN_ROOT}/templates/dispatch-review.md`. Fill in where the repo records decisions, such as `docs/decisions/` or an `adr/` folder you find, then ask which areas a person must always see, offering ones the repo makes likely, such as authentication, secrets, data migrations, or deployment. Tell the user to commit it with `.claude/dispatch.json`, or, when that stays local, to keep it local the same way.
8. Write the result to `.claude/dispatch.json`, starting from `${CLAUDE_PLUGIN_ROOT}/templates/dispatch.json`. Leave out the `ado` block when neither the tracker nor the code host is ADO, the `files` block when the tracker isn't `files`, and the `isolation` block when the app needs none. If the file already exists, show what would change and ask first.
9. Add `.claude/worktrees/` to `.gitignore` if it's missing.
10. Check the tools the config needs, and for anything missing give the user the exact fix rather than installing it:
    - GitHub (tracker or code host): `gh auth status`
    - ADO (tracker or code host): `az extension show --name azure-devops` and `az account show`
    - Files: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/tickets.sh" list dispatch-ready` runs without an error
    - A browser, when the repo has screens that checks would look at: `node "${CLAUDE_PLUGIN_ROOT}/scripts/browser.mjs" check` prints `BROWSER: ready`. If it prints a `FIX` line, give the user that command. Its `install` puts playwright-core (about 14 MB) in `~/.dispatch/browser` and uses the Chrome or Edge already installed.
11. If the tracker is `github`, create the labels:
    ```bash
    gh label create dispatch-draft --color BFD4F2 --description "Ticket still being written" --force
    gh label create dispatch-ready --color 0E8A16 --description "Cleared for the router to build" --force
    gh label create dispatch-building --color FBCA04 --description "A worker has this ticket" --force
    gh label create dispatch-needs-decision --color D93F0B --description "Waiting on a person" --force
    gh label create dispatch-in-review --color 5319E7 --description "PR open and checker passed" --force
    gh label create dispatch-needs-human --color B60205 --description "The reviewer handed the PR to a person" --force
    ```
    ADO tags are created the first time they're used. The files tracker has nothing to create.
12. Report what you set and what's missing. Mention that gitignored files such as `.env` aren't copied into worktrees unless they're listed in `.worktreeinclude`. Finish with the next steps: `/dispatch:write-tickets`, then `claude --agent dispatch:router --permission-mode auto`.
