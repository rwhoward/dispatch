#!/usr/bin/env bash
# Exercises scripts/tickets.sh, the files tracker, against a throwaway repo and
# tickets folder.
# Run with: bash tests/tickets.test.sh
set -u

scripts="$(cd "$(dirname "$0")/.." && pwd)/plugins/dispatch/scripts"
script="$scripts/tickets.sh"
repo="$(mktemp -d)"
tickets="$repo-tickets"
work="$repo-work"
failures=0

pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; failures=$((failures + 1)); }
check() { # description, command...
  local description=$1
  shift
  if "$@" > /dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}
refused() { # description, command...
  local description=$1
  shift
  if "$@" > /dev/null 2>&1; then fail "$description"; else pass "$description"; fi
}
t() { bash "$script" "$@"; }

mkdir -p "$tickets" "$work"
cd "$repo" || exit 1
git init -q -b main
git config user.email test@example.com
git config user.name test
echo one > file.txt
git add file.txt
git commit -qm one

# The config stays uncommitted, as a repo that keeps its tracker local would.
mkdir -p .claude
printf '{\n  "tracker": "files",\n  "branchPrefix": "feature/",\n  "files": {\n    "dir": "../%s",\n    "idPrefix": "FL-"\n  }\n}\n' "$(basename "$tickets")" > .claude/dispatch.json

printf '## PRD\n### Goal\nExport a CSV.\n### Decisions\n- Commas, not tabs.\n\n## Eval\n### Checks\n- [ ] It exports.\n' > "$work/body.md"
printf '## Rough\n### Goal\nImport.\n### Open questions\n- Which format?\n' > "$work/rough.md"
printf 'Not a ticket body.\n' > "$work/bad.md"

# Creating
id=$(t create "Export a CSV" "$work/body.md")
[ "$id" = FL-01 ] && pass "the first ticket is FL-01" || fail "the first ticket is FL-01 (got $id)"
[ -f "$tickets/FL-01-export-a-csv.md" ] && pass "its file is named from the id and title" || fail "its file is named from the id and title"
grep -qx '| Status | dispatch-draft |' "$tickets/FL-01-export-a-csv.md" && pass "a new ticket is dispatch-draft" || fail "a new ticket is dispatch-draft"
grep -qx '| Waits on | none |' "$tickets/FL-01-export-a-csv.md" && pass "a new ticket waits on nothing" || fail "a new ticket waits on nothing"
refused "a body without ## PRD is refused" t create "Broken" "$work/bad.md"
refused "a rough body without ## Rough is refused" t create-rough "Broken" "$work/body.md"
cp "$tickets/FL-01-export-a-csv.md" "$tickets/FL-09-handwritten.md"
sed -i.bak '1s/.*/# FL-09 Handwritten/' "$tickets/FL-09-handwritten.md" && rm -f "$tickets/FL-09-handwritten.md.bak"
rough=$(t create-rough "Import a CSV" "$work/rough.md")
[ "$rough" = FL-10 ] && pass "numbering continues after the highest id" || fail "numbering continues after the highest id (got $rough)"

# Listing and showing
listed=$(t list dispatch-draft)
case "$listed" in *$'FL-01\tExport a CSV'*) pass "list prints id and title" ;; *) fail "list prints id and title" ;; esac
case "$listed" in *FL-10*) pass "list includes rough tickets" ;; *) fail "list includes rough tickets" ;; esac
[ -z "$(t list dispatch-ready)" ] && pass "list of an unused marker is empty" || fail "list of an unused marker is empty"
shown=$(t show FL-01)
case "$shown" in *"# FL-01 Export a CSV"*"## PRD"*"## Eval"*) pass "show prints title, PRD and Eval" ;; *) fail "show prints title, PRD and Eval" ;; esac

# Status
check "set-status moves draft to ready" t set-status FL-01 dispatch-draft dispatch-ready
grep -qx '| Status | dispatch-ready |' "$tickets/FL-01-export-a-csv.md" && pass "the new status is written" || fail "the new status is written"
refused "set-status refuses the wrong old status" t set-status FL-01 dispatch-draft dispatch-building
grep -qx '| Status | dispatch-ready |' "$tickets/FL-01-export-a-csv.md" && pass "a refused change leaves the status" || fail "a refused change leaves the status"
refused "set-status refuses an unknown marker" t set-status FL-01 dispatch-ready ready

# Blockers
check "add-blocker records a blocker" t add-blocker FL-10 FL-01
check "add-blocker twice is harmless" t add-blocker FL-10 FL-01
grep -qx '| Waits on | FL-01 |' "$tickets/FL-10-import-a-csv.md" && pass "the blocker is listed once" || fail "the blocker is listed once"
refused "add-blocker refuses a ticket that doesn't exist" t add-blocker FL-10 FL-77
refused "a ticket can't wait on itself" t add-blocker FL-10 FL-10
[ "$(t blockers FL-10)" = $'FL-01\topen' ] && pass "an open blocker prints open" || fail "an open blocker prints open"
check "close closes a ticket" t close FL-01
[ "$(t blockers FL-10)" = $'FL-01\tclosed' ] && pass "a closed blocker prints closed" || fail "a closed blocker prints closed"
sed -i.bak 's/^| Waits on | none |$/| Waits on | Leon and the firm (D1), FL-01, FL-44 |/' "$tickets/FL-09-handwritten.md" && rm -f "$tickets/FL-09-handwritten.md.bak"
blockers=$(t blockers FL-09)
[ "$blockers" = $'FL-01\tclosed\nFL-44\tmissing' ] && pass "blockers reads ids out of free text" || fail "blockers reads ids out of free text (got $blockers)"

# Decisions
check "add-decision adds a decision" t add-decision FL-09 "Dates are ISO 8601."
awk '/^### Decisions/{d=1;next} d&&/^- /{print} d&&/^##/{exit}' "$tickets/FL-09-handwritten.md" > "$work/decisions.txt"
[ "$(cat "$work/decisions.txt")" = $'- Commas, not tabs.\n- Dates are ISO 8601.' ] && pass "the decision goes last in ### Decisions" || fail "the decision goes last in ### Decisions"
grep -q '^## Eval' "$tickets/FL-09-handwritten.md" && pass "the Eval is still there" || fail "the Eval is still there"
refused "add-decision refuses a ticket without ### Decisions" t add-decision FL-10 "Anything."

# Comments
printf 'Which format: CSV or JSON?\n' > "$work/comment.md"
check "comment adds a comment" t comment FL-10 "$work/comment.md"
grep -q '^## Log' "$tickets/FL-10-import-a-csv.md" && pass "the first comment starts a Log" || fail "the first comment starts a Log"
check "a second comment is added" t comment FL-10 "$work/comment.md"
[ "$(grep -c 'Which format: CSV or JSON?' "$tickets/FL-10-import-a-csv.md")" -eq 2 ] && pass "both comments are kept" || fail "both comments are kept"
case "$(t show FL-10)" in *"Which format: CSV or JSON?"*) fail "show leaves comments out" ;; *) pass "show leaves comments out" ;; esac

# Refining
check "edit-body replaces the body" t edit-body FL-10 "$work/body.md"
case "$(t show FL-10)" in *"## PRD"*"## Eval"*) pass "the refined ticket has PRD and Eval" ;; *) fail "the refined ticket has PRD and Eval" ;; esac
grep -q '^## Rough' "$tickets/FL-10-import-a-csv.md" && fail "the rough body is gone" || pass "the rough body is gone"
grep -qx '| Waits on | FL-01 |' "$tickets/FL-10-import-a-csv.md" && pass "edit-body keeps the blockers" || fail "edit-body keeps the blockers"
[ "$(grep -c 'Which format: CSV or JSON?' "$tickets/FL-10-import-a-csv.md")" -eq 2 ] && pass "edit-body keeps the comments" || fail "edit-body keeps the comments"
refused "edit-body refuses a body without PRD or Rough" t edit-body FL-10 "$work/bad.md"

# Windows line endings survive a change.
printf '# FL-20 Windows\r\n\r\n| | |\r\n|---|---|\r\n| Status | dispatch-draft |\r\n| Waits on | none |\r\n\r\n## PRD\r\n### Decisions\r\n- One.\r\n\r\n## Eval\r\n' > "$tickets/FL-20-windows.md"
check "set-status works on a file with CRLF endings" t set-status FL-20 dispatch-draft dispatch-ready
check "add-decision works on a file with CRLF endings" t add-decision FL-20 "Two."
lf_only=$(awk -v BINMODE=1 '!/\r$/' "$tickets/FL-20-windows.md" | wc -l | tr -d ' ')
[ "$lf_only" -eq 0 ] && pass "every line keeps its CRLF ending" || fail "every line keeps its CRLF ending ($lf_only lines lost it)"
[ "$(t list dispatch-ready | cut -f1)" = FL-20 ] && pass "a CRLF ticket is listed" || fail "a CRLF ticket is listed"

# Ids
refused "an id with a path in it is refused" t show ../FL-01
refused "a missing ticket is refused" t show FL-99

# From a linked worktree, which has no copy of the uncommitted config.
git worktree add -q -b worktree-agent-a .claude/worktrees/agent-a
(
  cd .claude/worktrees/agent-a || exit 1
  [ ! -e .claude/dispatch.json ] || exit 1
  [ "$(bash "$script" list dispatch-ready | cut -f1)" = FL-20 ] || exit 1
  . "$scripts/worktree-lib.sh"
  [ "$(dispatch_branch_prefix)" = feature/ ]
) && pass "a worktree uses the main worktree's config and tickets" || fail "a worktree uses the main worktree's config and tickets"

# Without the setting
printf '{\n  "tracker": "files"\n}\n' > .claude/dispatch.json
refused "a missing files.dir is refused" t list dispatch-draft

cd / && rm -rf "$repo" "$tickets" "$work"

if [ "$failures" -eq 0 ]; then
  echo "all passed"
else
  echo "$failures failed"
  exit 1
fi
