#!/usr/bin/env bash
# Shared by cleanup.sh and release.sh. Source it rather than running it.

# Succeeds for a path under .claude/worktrees/, and says why on stderr otherwise.
# Removal is forced, so nothing outside that folder may be touched.
dispatch_worktree_path() {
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
dispatch_main_root() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  dirname "$common"
}

# Prints the path of .claude/dispatch.json: the current worktree's, or the main
# worktree's when the current one has none, as when the file isn't committed.
# Fails when neither has one.
dispatch_config_path() {
  local top main
  top=$(git rev-parse --show-toplevel 2>/dev/null)
  if [ -n "$top" ] && [ -f "$top/.claude/dispatch.json" ]; then
    echo "$top/.claude/dispatch.json"
    return 0
  fi
  main=$(dispatch_main_root) || return 1
  [ -f "$main/.claude/dispatch.json" ] || return 1
  echo "$main/.claude/dispatch.json"
}

# Prints the ticket branch prefix: branchPrefix from .claude/dispatch.json, or
# dispatch/ when that isn't set.
dispatch_branch_prefix() {
  local config prefix
  config=$(dispatch_config_path)
  prefix=$(sed -n 's/.*"branchPrefix"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$config" 2>/dev/null | head -n 1)
  echo "${prefix:-dispatch/}"
}

# Flattens a JSON document to one line per value, as path=value: object keys
# join with ".", array items are [n], and strings are unescaped. A newline or
# tab inside a string becomes a space, so every value stays on its line.
dispatch_json_awk='
function ws(   c) {
  while (i <= n) {
    c = substr(s, i, 1)
    if (c != " " && c != "\t" && c != "\n" && c != "\r") return
    i++
  }
}
function hex4(h,   v, k, d) {
  v = 0
  for (k = 1; k <= 4; k++) {
    d = index("0123456789abcdef", tolower(substr(h, k, 1))) - 1
    if (d < 0) return "\\u" h
    v = v * 16 + d
  }
  if (v >= 32 && v < 127) return sprintf("%c", v)
  return "\\u" h
}
function str(   out, c, e) {
  out = ""
  i++
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\"") { i++; return out }
    if (c == "\\") {
      e = substr(s, i + 1, 1)
      if (e == "u") { out = out hex4(substr(s, i + 2, 4)); i += 6; continue }
      if (e == "n" || e == "t" || e == "r") out = out " "
      else if (e != "b" && e != "f") out = out e
      i += 2
      continue
    }
    out = out c
    i++
  }
  return out
}
function value(path,   c, key, k, start) {
  ws()
  c = substr(s, i, 1)
  if (c == "{" || c == "[") {
    i++
    ws()
    if (substr(s, i, 1) == (c == "{" ? "}" : "]")) { i++; return }
    k = 0
    while (i <= n) {
      if (c == "{") {
        ws()
        key = str()
        ws()
        i++
        value(path == "" ? key : path "." key)
      } else {
        value(path "[" k++ "]")
      }
      ws()
      i++
      if (substr(s, i - 1, 1) != ",") return
    }
    return
  }
  if (c == "\"") { print path "=" str(); return }
  start = i
  while (i <= n && index(",}] \t\r\n", substr(s, i, 1)) == 0) i++
  print path "=" substr(s, start, i - start)
}
NR == 1 && substr($0, 1, 3) == "\357\273\277" { $0 = substr($0, 4) }
{ s = s $0 "\n" }
END { n = length(s); i = 1; value("") }
'

# Prints .claude/dispatch.json flattened by dispatch_json_awk, such as
# isolation.ports[0]=web and isolation.env.PORT={port:web}.
dispatch_config_flat() {
  local config
  config=$(dispatch_config_path) || return 1
  LC_ALL=C awk "$dispatch_json_awk" "$config"
}

# Reads flattened config on stdin and prints the value at one path.
dispatch_setting() { # path
  awk -v key="$1=" 'index($0, key) == 1 { print substr($0, length(key) + 1); exit }'
}
