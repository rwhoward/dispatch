# GitHub pull request adapter

The PR body must link the ticket so that merging closes it:

- Tracker `github`: a line reading `Closes #<id>`
- Tracker `ado`: a line reading `AB#<id>`. This needs the Azure Boards app connected to the GitHub repo, and the work item does not close on merge unless the commit or PR text says `Fixes AB#<id>`, so use that form.
- Tracker `files`: a line reading `Ticket: <id>`. Nothing closes the ticket on merge; the router does.

`gh api` fills in `{owner}` and `{repo}` from the repo you run it in, so type them as they are.

## find-pr

```bash
gh pr list --head <branch> --state all --limit 1 --json url,state --jq '.[] | "\(.url)\t\(.state)"'
```

Prints the URL and `OPEN`, `MERGED`, or `CLOSED`, or nothing when the branch has no PR.

## open-pr

```bash
gh pr create --base <baseBranch> --head <branch> --title "<title>" --body-file <file>
```

## pr-status

State, head, conflicts, and review:

```bash
gh pr view <pr> --json state,mergeable,reviewDecision,headRefOid --jq '"STATE: \(.state)\nHEAD: \(.headRefOid)\nCONFLICTS: \(if .mergeable == "CONFLICTING" then "yes" elif .mergeable == "MERGEABLE" then "no" else "unknown" end)\nREVIEW: \(if (.reviewDecision // "") == "" then "none" else .reviewDecision end)"'
```

Checks. `fail` lines go under `CHECKS_FAILED` and `pending` lines under `CHECKS_PENDING`. This command exits non-zero when checks are failing or pending, or when the PR has none. That describes the checks and isn't an error.

```bash
gh pr checks <pr> --json name,bucket --jq '.[] | select(.bucket == "fail" or .bucket == "pending") | "\(.bucket)\t\(.name)"'
```

`HANDLED`, from the handled markers. It prints one line per marker, oldest first: the author, a tab, then `<time> <sha>`. `HANDLED` is the last line whose author has write access, or `none`:

```bash
gh api "repos/{owner}/{repo}/issues/<pr>/comments" --paginate --jq '.[] | select(.body | contains("dispatch-handled")) | .user.login as $who | .body | capture("dispatch-handled time=(?<time>[^ ]+) sha=(?<sha>[0-9a-f]+)") | "\($who)\t\(.time) \(.sha)"'
```

`AGENT_REVIEW` and `ESCALATED`, from the dispatch review markers. It prints one line per review, oldest first: the author, a tab, then `<verdict> <sha>`. Keep only the lines whose author has write access. `AGENT_REVIEW` is the last of them, or `none`. `ESCALATED` is `yes` if any of them says `ESCALATE`:

```bash
gh api "repos/{owner}/{repo}/pulls/<pr>/reviews" --paginate --jq '.[] | select(.body | contains("dispatch-review")) | .user.login as $who | .body | capture("dispatch-review verdict=(?<verdict>[A-Z]+) sha=(?<sha>[0-9a-f]+)") | "\($who)\t\(.verdict) \(.sha)"'
```

`FEEDBACK`, from review summaries, inline comments, and PR comments. Replace `<since>` with `HANDLED`'s time, or `1970-01-01T00:00:00Z` when it's `none`. Keep only the items whose author has write access. Approvals are left out, since an approval asks for nothing, and so is everything Dispatch posted itself.

```bash
gh api "repos/{owner}/{repo}/pulls/<pr>/reviews" --paginate --jq '.[] | select(.submitted_at > "<since>") | select(.body // "" | contains("<!-- dispatch-") | not) | select(.state == "CHANGES_REQUESTED" or (.state == "COMMENTED" and (.body // "") != "")) | {time: .submitted_at, author: .user.login, state, body}'
```

```bash
gh api "repos/{owner}/{repo}/pulls/<pr>/comments" --paginate --jq '.[] | select(.created_at > "<since>") | select(.body | contains("<!-- dispatch-") | not) | {time: .created_at, author: .user.login, where: "\(.path):\(.line // .original_line)", body}'
```

```bash
gh api "repos/{owner}/{repo}/issues/<pr>/comments" --paginate --jq '.[] | select(.created_at > "<since>") | select(.body | contains("<!-- dispatch-") | not) | {time: .created_at, author: .user.login, body}'
```

### Write access

Anyone can comment on a public PR, so check each author once per `pr-status`. `author_association` isn't used, because GitHub reports org members whose membership is private as `CONTRIBUTOR` or `NONE`.

```bash
gh api "repos/{owner}/{repo}/collaborators/<login>/permission" --jq .permission
```

The author has write access when this prints `admin` or `write`. Maintainers show as `write` here. Anything else, or an error, means no. Bots fail this check, so their comments are left out.

## pr-comment

```bash
gh pr comment <pr> --body-file <file>
```

## pr-review

A comment review, because GitHub refuses approve and request-changes reviews from the PR's own author, and Dispatch opens PRs as the person's account.

```bash
gh pr review <pr> --comment --body-file <file>
```

## last-review

Prints the body of every dispatch review, oldest first. Each one ends with its marker line, so the newest is the text after the second-to-last marker. Check its author has write access, as for `AGENT_REVIEW`.

```bash
gh api "repos/{owner}/{repo}/pulls/<pr>/reviews" --paginate --jq '.[] | select(.body | contains("dispatch-review")) | "author: \(.user.login)\n\(.body)"'
```

## merge-pr

`<mergeMethod>` is `mergeMethod` from `.claude/dispatch.json`, and `merge` when it isn't set:

- `merge` makes a merge commit. GitHub always makes one for this method, even when the branch could fast-forward.
- `squash` and `rebase` do what they say, if the repo allows them.

`--match-head-commit` refuses the merge if anyone pushed after `pr-status` read `HEAD`, so only what was checked lands. The router only calls this once the PR's checks have passed. Branch protection still applies: if a required check or review is missing, this fails rather than bypassing it, and the router leaves the merge to a person.

```bash
gh pr merge <pr> --<mergeMethod> --match-head-commit <sha>
```
