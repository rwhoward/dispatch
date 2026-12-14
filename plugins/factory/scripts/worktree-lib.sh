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

# Prints the root of the repo's main worktree, the one that holds .git, from
# anywhere in the repo, linked worktrees included.
factory_main_root() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  dirname "$common"
}

# Prints the path of .claude/factory.json: the current worktree's, or the main
# worktree's when the current one has none, as when the file isn't committed.
# Fails when neither has one.
factory_config_path() {
  local top main
  top=$(git rev-parse --show-toplevel 2>/dev/null)
  if [ -n "$top" ] && [ -f "$top/.claude/factory.json" ]; then
    echo "$top/.claude/factory.json"
    return 0
  fi
  main=$(factory_main_root) || return 1
  [ -f "$main/.claude/factory.json" ] || return 1
  echo "$main/.claude/factory.json"
}

# Prints the ticket branch prefix: branchPrefix from .claude/factory.json, or
# factory/ when that isn't set.
factory_branch_prefix() {
  local config prefix
  config=$(factory_config_path)
  prefix=$(sed -n 's/.*"branchPrefix"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$config" 2>/dev/null | head -n 1)
  echo "${prefix:-factory/}"
}
