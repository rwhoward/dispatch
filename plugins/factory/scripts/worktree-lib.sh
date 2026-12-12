#!/usr/bin/env bash
# Shared by cleanup.sh and release.sh. Source it rather than running it.

# Succeeds for a path under .claude/worktrees/, and says why on stderr otherwise.
# Removal is forced, so nothing outside that folder may be touched.
factory_worktree_path() {
  case "$1" in
    */.claude/worktrees/*) return 0 ;;
  esac
  echo "refusing $1: not under .claude/worktrees/" >&2
  return 1
}

# Force-removes a worktree and the worktree-<name> branch its agent started on.
remove_worktree() {
  git worktree remove --force "$1" || return 1
  git branch -D "worktree-$(basename "$1")" > /dev/null 2>&1
  return 0
}

# Prints the ticket branch prefix: branchPrefix from .claude/factory.json in the
# current repo, or factory/ when that isn't set.
factory_branch_prefix() {
  local config prefix
  config="$(git rev-parse --show-toplevel 2>/dev/null)/.claude/factory.json"
  prefix=$(sed -n 's/.*"branchPrefix"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$config" 2>/dev/null | head -n 1)
  echo "${prefix:-factory/}"
}
