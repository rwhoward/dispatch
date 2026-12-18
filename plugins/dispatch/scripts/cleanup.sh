#!/usr/bin/env bash
# Removes finished dispatch worktrees and their local branches.
#
#   cleanup.sh <worktree-path>...
#
# Removal is forced, so this only touches paths under .claude/worktrees/. A
# worktree's branch is deleted only when it starts with the ticket branch
# prefix (branchPrefix in .claude/dispatch.json, dispatch/ by default). Its
# isolation slot is torn down first (isolate.sh teardown), which stops its app;
# if that fails, the worktree is still removed and isolate.sh sweep retries.
set -u
here=$(dirname "$0")
. "$here/worktree-lib.sh"
prefix=$(dispatch_branch_prefix)

status=0
for path in "$@"; do
  if ! dispatch_worktree_path "$path"; then
    status=1
    continue
  fi
  branch=$(git -C "$path" branch --show-current 2>/dev/null)
  bash "$here/isolate.sh" teardown "$path"
  if ! remove_worktree "$path"; then
    status=1
    continue
  fi
  case "$branch" in
    "$prefix"*) git branch -D "$branch" > /dev/null 2>&1 ;;
  esac
  echo "removed $path"
done
git worktree prune
exit "$status"
