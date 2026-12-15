#!/usr/bin/env bash
# Exercises scripts/release.sh against throwaway git worktrees.
# Run with: bash tests/release.test.sh
set -u

script="$(cd "$(dirname "$0")/.." && pwd)/plugins/dispatch/scripts/release.sh"
repo="$(mktemp -d)"
failures=0

pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; failures=$((failures + 1)); }

cd "$repo" || exit 1
git init -q -b main
git config user.email test@example.com
git config user.name test
echo one > file.txt
printf 'node_modules/\n' > .gitignore
git add file.txt .gitignore
git commit -qm one

# An interrupted worker with uncommitted edits, a new file, and an ignored folder.
git worktree add -q -b worktree-agent-a .claude/worktrees/agent-a
git -C .claude/worktrees/agent-a switch -q -c dispatch/1-a
echo edited > .claude/worktrees/agent-a/file.txt
echo new > .claude/worktrees/agent-a/new.txt
mkdir .claude/worktrees/agent-a/node_modules
echo dep > .claude/worktrees/agent-a/node_modules/dep.js
before_a="$(git rev-parse dispatch/1-a)"

# A merger interrupted in the middle of a conflicted merge.
git worktree add -q -b worktree-agent-b .claude/worktrees/agent-b
git -C .claude/worktrees/agent-b switch -q -c dispatch/2-b
echo ticket > .claude/worktrees/agent-b/file.txt
git -C .claude/worktrees/agent-b commit -qam ticket
before_b="$(git rev-parse dispatch/2-b)"
echo base > file.txt
git commit -qam base
git -C .claude/worktrees/agent-b merge -q main > /dev/null 2>&1
git -C .claude/worktrees/agent-b rev-parse -q --verify MERGE_HEAD > /dev/null && pass "setup: merge left half done" || fail "setup: merge left half done"

# A worker that had committed everything.
git worktree add -q -b worktree-agent-c .claude/worktrees/agent-c
git -C .claude/worktrees/agent-c switch -q -c dispatch/3-c
echo done > .claude/worktrees/agent-c/done.txt
git -C .claude/worktrees/agent-c add done.txt
git -C .claude/worktrees/agent-c commit -qm done
before_c="$(git rev-parse dispatch/3-c)"

# A checker on a detached HEAD, and a worktree outside the dispatch folder.
git worktree add -q --detach .claude/worktrees/agent-d
git worktree add -q -b outside ../"$(basename "$repo")-outside"

output="$(bash "$script" "$repo/.claude/worktrees/agent-a" "$repo/.claude/worktrees/agent-b" "$repo/.claude/worktrees/agent-c" 2>&1)"
status=$?

[ "$status" -eq 0 ] && pass "release exits zero" || fail "release exits zero: $output"
[ ! -e .claude/worktrees/agent-a ] && pass "worker worktree removed" || fail "worker worktree removed"
git show-ref --verify -q refs/heads/dispatch/1-a && pass "dispatch branch kept" || fail "dispatch branch kept"
git show-ref --verify -q refs/heads/worktree-agent-a && fail "helper branch deleted" || pass "helper branch deleted"
[ "$(git rev-parse dispatch/1-a~1)" = "$before_a" ] && pass "leftovers committed on top" || fail "leftovers committed on top"
[ "$(git show dispatch/1-a:file.txt)" = "edited" ] && pass "edited file kept" || fail "edited file kept"
git cat-file -e dispatch/1-a:new.txt 2>/dev/null && pass "new file kept" || fail "new file kept"
git cat-file -e dispatch/1-a:node_modules/dep.js 2>/dev/null && fail "ignored files left out" || pass "ignored files left out"
case "$output" in *"released $repo/.claude/worktrees/agent-a branch=dispatch/1-a commit="*) pass "report names branch and commit" ;; *) fail "report names branch and commit: $output" ;; esac

[ ! -e .claude/worktrees/agent-b ] && pass "merger worktree removed" || fail "merger worktree removed"
[ "$(git rev-parse dispatch/2-b)" = "$before_b" ] && pass "half-done merge aborted, not committed" || fail "half-done merge aborted, not committed"

[ "$(git rev-parse dispatch/3-c)" = "$before_c" ] && pass "clean worktree gets no extra commit" || fail "clean worktree gets no extra commit"

git worktree add -q -b worktree-agent-e .claude/worktrees/agent-e
git -C .claude/worktrees/agent-e switch -q dispatch/1-a 2>/dev/null && pass "a new worker can switch to the released branch" || fail "a new worker can switch to the released branch"

output="$(bash "$script" "$repo/.claude/worktrees/agent-d" 2>&1)"
status=$?
[ -e .claude/worktrees/agent-d ] && pass "refuses a worktree not on a dispatch branch" || fail "refuses a worktree not on a dispatch branch"
[ "$status" -ne 0 ] && pass "refusal exits non-zero" || fail "refusal exits non-zero"
case "$output" in *refusing*) pass "refusal says why" ;; *) fail "refusal says why" ;; esac

outside="$(cd "../$(basename "$repo")-outside" && pwd)"
bash "$script" "$outside" > /dev/null 2>&1
[ -e "$outside" ] && pass "refuses a path outside .claude/worktrees" || fail "refuses a path outside .claude/worktrees"

# A rebase stopped on a conflict. HEAD is detached, so the refusal must still name the rebase.
git worktree add -q -b worktree-agent-f .claude/worktrees/agent-f main~1
git -C .claude/worktrees/agent-f switch -q -c dispatch/6-f
echo rebased > .claude/worktrees/agent-f/file.txt
git -C .claude/worktrees/agent-f commit -qam rebased
git -C .claude/worktrees/agent-f rebase -q main > /dev/null 2>&1
output="$(bash "$script" "$repo/.claude/worktrees/agent-f" 2>&1)"
[ -e .claude/worktrees/agent-f ] && pass "refuses a rebase in progress" || fail "refuses a rebase in progress"
case "$output" in *"rebase is in progress"*) pass "rebase refusal names the rebase" ;; *) fail "rebase refusal names the rebase: $output" ;; esac

# A cherry-pick stopped on a conflict.
git worktree add -q -b worktree-agent-g .claude/worktrees/agent-g main~1
git -C .claude/worktrees/agent-g switch -q -c dispatch/7-g
echo picked > .claude/worktrees/agent-g/file.txt
git -C .claude/worktrees/agent-g commit -qam picked
before_g="$(git rev-parse dispatch/7-g)"
git -C .claude/worktrees/agent-g cherry-pick main > /dev/null 2>&1
git -C .claude/worktrees/agent-g rev-parse -q --verify CHERRY_PICK_HEAD > /dev/null && pass "setup: cherry-pick left half done" || fail "setup: cherry-pick left half done"
output="$(bash "$script" "$repo/.claude/worktrees/agent-g" 2>&1)"
[ ! -e .claude/worktrees/agent-g ] && pass "cherry-pick worktree removed" || fail "cherry-pick worktree removed: $output"
[ "$(git rev-parse dispatch/7-g)" = "$before_g" ] && pass "half-done cherry-pick aborted, not committed" || fail "half-done cherry-pick aborted, not committed"

# Conflicts with nothing to abort, as a stash pop leaves them.
git worktree add -q -b worktree-agent-h .claude/worktrees/agent-h main~1
git -C .claude/worktrees/agent-h switch -q -c dispatch/8-h
echo stashed > .claude/worktrees/agent-h/file.txt
git -C .claude/worktrees/agent-h stash -q
echo committed > .claude/worktrees/agent-h/file.txt
git -C .claude/worktrees/agent-h commit -qam committed
before_h="$(git rev-parse dispatch/8-h)"
git -C .claude/worktrees/agent-h stash pop -q > /dev/null 2>&1
output="$(bash "$script" "$repo/.claude/worktrees/agent-h" 2>&1)"
status=$?
[ -e .claude/worktrees/agent-h ] && pass "refuses unresolved conflicts" || fail "refuses unresolved conflicts"
[ "$status" -ne 0 ] && pass "conflict refusal exits non-zero" || fail "conflict refusal exits non-zero"
[ "$(git rev-parse dispatch/8-h)" = "$before_h" ] && pass "conflict markers not committed" || fail "conflict markers not committed"
case "$output" in *"unresolved conflicts"*) pass "conflict refusal says why" ;; *) fail "conflict refusal says why: $output" ;; esac

# A repo with its own branch prefix.
mkdir -p .claude
printf '{\n  "branchPrefix": "claude/"\n}\n' > .claude/dispatch.json
git worktree add -q -b worktree-agent-i .claude/worktrees/agent-i
git -C .claude/worktrees/agent-i switch -q -c claude/9-i
echo wip > .claude/worktrees/agent-i/wip.txt
output="$(bash "$script" "$repo/.claude/worktrees/agent-i" 2>&1)"
[ ! -e .claude/worktrees/agent-i ] && pass "releases a branch with the configured prefix" || fail "releases a branch with the configured prefix: $output"
git cat-file -e claude/9-i:wip.txt 2>/dev/null && pass "configured prefix branch keeps the leftovers" || fail "configured prefix branch keeps the leftovers"
git worktree add -q -b worktree-agent-j .claude/worktrees/agent-j
git -C .claude/worktrees/agent-j switch -q -c dispatch/10-j
output="$(bash "$script" "$repo/.claude/worktrees/agent-j" 2>&1)"
[ -e .claude/worktrees/agent-j ] && pass "refuses a branch without the configured prefix" || fail "refuses a branch without the configured prefix"
case "$output" in *"not on a claude/ branch"*) pass "prefix refusal names the prefix" ;; *) fail "prefix refusal names the prefix: $output" ;; esac

cd / && rm -rf "$repo" "$repo-outside"

if [ "$failures" -eq 0 ]; then
  echo "all passed"
else
  echo "$failures failed"
  exit 1
fi
