#!/usr/bin/env bash
# The files tracker: dispatch tickets kept as Markdown files in a folder.
#
#   tickets.sh list <marker>
#   tickets.sh show <id>
#   tickets.sh blockers <id>
#   tickets.sh create <title> <body-file>
#   tickets.sh create-rough <title> <body-file>
#   tickets.sh edit-body <id> <body-file>
#   tickets.sh add-blocker <id> <blocker-id>
#   tickets.sh add-decision <id> <text>
#   tickets.sh set-status <id> <old> <new>
#   tickets.sh comment <id> <file>
#   tickets.sh close <id>
#   tickets.sh path [<id>]
#
# The folder is files.dir in .claude/dispatch.json: an absolute path, or one
# relative to the repo's main worktree, so every worktree shares one set of
# tickets. Each ticket is <id>-<slug>.md in that folder. It starts with
# "# <id> <title>" and a two-column table whose Status row holds the ticket's
# status marker and whose "Waits on" row lists the tickets it waits on. Then
# come its ## PRD and ## Eval sections, or ## Rough. Everything from "## Log"
# on is its comments, which show leaves out. Run it from inside the repo.
set -u
. "$(dirname "$0")/worktree-lib.sh"

markers="dispatch-draft dispatch-ready dispatch-building dispatch-needs-decision dispatch-in-review dispatch-needs-human closed"

die() {
  echo "tickets.sh: $*" >&2
  exit 1
}

# Every awk below that rewrites a ticket passes BINMODE=1. Without it, GNU awk
# on Windows drops each line's carriage return as it reads, so a file with
# CRLF endings would come back with LF. Other awks ignore the setting.

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

[ "$#" -ge 1 ] || usage
config=$(dispatch_config_path) || die "no .claude/dispatch.json in this repo; run /dispatch:init"

# Prints a string setting from the "files" object in the config.
files_setting() { # key
  sed -n '/"files"[[:space:]]*:/,/}/p' "$config" \
    | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

dir=$(files_setting dir | sed 's#\\\\#/#g')
[ -n "$dir" ] || die "files.dir isn't set in $config"
case "$dir" in
  /* | [A-Za-z]:*) ;;
  *) dir="$(dispatch_main_root)/$dir" ;;
esac
[ -d "$dir" ] || die "the tickets folder $dir doesn't exist"
id_prefix=$(files_setting idPrefix)

check_id() { # id
  case "$1" in
    "" | *[!A-Za-z0-9_.-]*) die "not a ticket id: '$1'" ;;
  esac
}

# Prints every file that could be the ticket: <id>-<slug>.md or <id>.md.
ticket_matches() { # id
  local f
  for f in "$dir/$1"-*.md "$dir/$1.md"; do
    [ -f "$f" ] && echo "$f"
  done
  return 0
}

# Prints the ticket's file, or fails quietly when there isn't exactly one.
find_ticket() { # id
  local matches
  matches=$(ticket_matches "$1")
  [ -n "$matches" ] && [ "$(printf '%s\n' "$matches" | wc -l)" -eq 1 ] || return 1
  echo "$matches"
}

# Prints the ticket's file, or stops with the reason.
ticket_file() { # id
  check_id "$1"
  find_ticket "$1" && return 0
  [ -z "$(ticket_matches "$1")" ] && die "no ticket $1 in $dir"
  die "more than one file for ticket $1 in $dir"
}

# Prints a row's value from the ticket's table, which comes before its first
# ## heading.
row() { # file, label
  awk -v label="$2" '
    { sub(/\r$/, "") }
    /^## / { exit }
    $0 ~ "^\\|[[:space:]]*" label "[[:space:]]*\\|" {
      value = $0
      sub("^\\|[[:space:]]*" label "[[:space:]]*\\|[[:space:]]*", "", value)
      sub(/[[:space:]]*\|[[:space:]]*$/, "", value)
      print value
      exit
    }' "$1"
}

# Replaces a file with what's been written to <file>.new, keeping it whole.
commit_file() { # file
  mv "$1.new" "$1" || die "couldn't write $1"
}

# Sets a row's value in the ticket's table, keeping the file's line endings.
set_row() { # file, label, value
  ROW_VALUE="$3" awk -v BINMODE=1 -v label="$2" '
    {
      cr = sub(/\r$/, "")
      if (!done && !body && $0 ~ "^\\|[[:space:]]*" label "[[:space:]]*\\|") {
        $0 = "| " label " | " ENVIRON["ROW_VALUE"] " |"
        done = 1
      }
      if ($0 ~ /^## /) body = 1
      printf "%s%s\n", $0, (cr ? "\r" : "")
    }
    END { if (!done) exit 3 }' "$1" > "$1.new" || {
    rm -f "$1.new"
    die "$1 has no $2 row in its table"
  }
  commit_file "$1"
}

# Writes take a lock on the folder, so two agents never interleave changes.
lock() {
  local tries=0
  until mkdir "$dir/.tickets.lock" 2> /dev/null; do
    tries=$((tries + 1))
    [ "$tries" -lt 100 ] || die "the tickets folder is locked; if no dispatch command is running, remove $dir/.tickets.lock"
    sleep 0.1
  done
  trap 'rmdir "$dir/.tickets.lock" 2> /dev/null' EXIT
}

# Prints the ticket ids in a "Waits on" value.
ids_in() { # text
  local pattern
  if [ -n "$id_prefix" ]; then
    pattern="$(printf '%s' "$id_prefix" | sed 's/[][\.*^$()+?{}|]/\\&/g')[0-9]+"
  else
    pattern='[A-Za-z][A-Za-z0-9_]*-[0-9]+'
  fi
  printf '%s\n' "$1" | grep -oE "$pattern"
}

slug() { # title
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9][^a-z0-9]*/-/g' -e 's/^-//' \
    | cut -c1-50 | sed 's/-$//'
}

# Prints a newline when the file doesn't end with one, so what follows it
# starts on its own line.
end_line() { # file
  if [ -s "$1" ] && [ -n "$(tail -c 1 "$1")" ]; then
    printf '\n'
  fi
}

cmd_list() { # marker
  [ "$#" -eq 1 ] || usage
  local f heading id title
  for f in "$dir"/*.md; do
    [ -f "$f" ] || continue
    [ "$(row "$f" Status)" = "$1" ] || continue
    heading=$(head -n 1 "$f" | tr -d '\r')
    heading=${heading#\# }
    id=${heading%% *}
    title=${heading#"$id"}
    printf '%s\t%s\n' "$id" "${title# }"
  done
}

cmd_show() { # id
  [ "$#" -eq 1 ] || usage
  local f
  f=$(ticket_file "$1") || exit 1
  awk '{ sub(/\r$/, "") } /^## Log[[:space:]]*$/ { exit } { print }' "$f"
}

cmd_blockers() { # id
  [ "$#" -eq 1 ] || usage
  local f blocker bf
  f=$(ticket_file "$1") || exit 1
  for blocker in $(ids_in "$(row "$f" "Waits on")"); do
    if bf=$(find_ticket "$blocker"); then
      if [ "$(row "$bf" Status)" = closed ]; then
        printf '%s\tclosed\n' "$blocker"
      else
        printf '%s\topen\n' "$blocker"
      fi
    else
      printf '%s\tmissing\n' "$blocker"
    fi
  done
}

cmd_create() { # kind, title, body-file
  [ "$#" -eq 3 ] || usage
  local kind="$1" title="$2" body="$3" f name n max=0 width=2 id file
  [ -n "$id_prefix" ] || die "files.idPrefix isn't set in $config, so there's no way to number a new ticket"
  case "$title" in
    "" | *$'\n'*) die "a ticket needs a one-line title" ;;
  esac
  [ -f "$body" ] || die "no body file $body"
  if [ "$kind" = rough ]; then
    grep -q '^## Rough' "$body" || die "a rough ticket's body needs a ## Rough section"
  else
    grep -q '^## PRD' "$body" || die "a ticket's body needs a ## PRD section"
  fi
  lock
  for f in "$dir/$id_prefix"*.md; do
    [ -f "$f" ] || continue
    name=$(basename "$f")
    n=${name#"$id_prefix"}
    n=${n%%[!0-9]*}
    [ -n "$n" ] || continue
    [ "${#n}" -gt "$width" ] && width=${#n}
    n=$((10#$n))
    [ "$n" -gt "$max" ] && max=$n
  done
  id=$(printf '%s%0*d' "$id_prefix" "$width" $((max + 1)))
  file="$dir/$id-$(slug "$title").md"
  {
    printf '# %s %s\n\n| | |\n|---|---|\n| Status | dispatch-draft |\n| Waits on | none |\n\n' "$id" "$title"
    cat "$body"
    end_line "$body"
  } > "$file.new" || die "couldn't write $file"
  mv "$file.new" "$file" || die "couldn't write $file"
  echo "$id"
}

cmd_edit_body() { # id, body-file
  [ "$#" -eq 2 ] || usage
  local f
  f=$(ticket_file "$1") || exit 1
  [ -f "$2" ] || die "no body file $2"
  grep -qE '^## (PRD|Rough)' "$2" || die "the new body needs a ## PRD or ## Rough section"
  lock
  {
    awk -v BINMODE=1 '/^## / { exit } { print }' "$f"
    cat "$2"
    end_line "$2"
    if grep -qE '^## Log[[:space:]]*$' "$f"; then
      printf '\n'
      awk -v BINMODE=1 'found || /^## Log[[:space:]]*$/ { found = 1; print }' "$f"
    fi
  } > "$f.new" || die "couldn't write $f"
  commit_file "$f"
}

cmd_add_blocker() { # id, blocker-id
  [ "$#" -eq 2 ] || usage
  local f waits
  f=$(ticket_file "$1") || exit 1
  ticket_file "$2" > /dev/null || exit 1
  [ "$1" != "$2" ] || die "a ticket can't wait on itself"
  lock
  waits=$(row "$f" "Waits on")
  if ids_in "$waits" | grep -qxF "$2"; then
    return 0
  fi
  case "$waits" in
    "" | none) waits="$2" ;;
    *) waits="$waits, $2" ;;
  esac
  set_row "$f" "Waits on" "$waits"
}

cmd_add_decision() { # id, text
  [ "$#" -eq 2 ] || usage
  local f
  f=$(ticket_file "$1") || exit 1
  [ -n "$2" ] || die "no decision given"
  lock
  # Adds "- <text>" as the last item of ### Decisions, before the blank lines
  # that end the section.
  DECISION="$2" awk -v BINMODE=1 '
    function flush() {
      while (held > 0 && buf[held] ~ /^[[:space:]\r]*$/) held--
      for (i = 1; i <= held; i++) print buf[i]
      print "- " ENVIRON["DECISION"] eol
      print eol
      held = 0
    }
    NR == 1 && /\r$/ { eol = "\r" }
    {
      line = $0
      sub(/\r$/, "", line)
      if (inside && line ~ /^##/) { flush(); inside = 0 }
      if (inside) { buf[++held] = $0; next }
      print
      if (line ~ /^### Decisions[[:space:]]*$/) { inside = 1; found = 1; held = 0 }
    }
    END {
      if (inside) flush()
      if (!found) exit 3
    }' "$f" > "$f.new" || {
    rm -f "$f.new"
    die "ticket $1 has no ### Decisions section"
  }
  commit_file "$f"
}

cmd_set_status() { # id, old, new
  [ "$#" -eq 3 ] || usage
  local f current
  f=$(ticket_file "$1") || exit 1
  case " $markers " in
    *" $3 "*) ;;
    *) die "not a status marker: $3" ;;
  esac
  lock
  current=$(row "$f" Status)
  [ "$current" = "$2" ] || die "ticket $1 is $current, not $2"
  set_row "$f" Status "$3"
}

cmd_comment() { # id, file
  [ "$#" -eq 2 ] || usage
  local f
  f=$(ticket_file "$1") || exit 1
  [ -f "$2" ] || die "no comment file $2"
  lock
  {
    cat "$f"
    end_line "$f"
    grep -qE '^## Log[[:space:]]*$' "$f" || printf '\n## Log\n'
    printf '\n### %s\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    cat "$2"
    end_line "$2"
  } > "$f.new" || die "couldn't write $f"
  commit_file "$f"
}

cmd_close() { # id
  [ "$#" -eq 1 ] || usage
  local f
  f=$(ticket_file "$1") || exit 1
  lock
  set_row "$f" Status closed
}

cmd_path() { # [id]
  if [ "$#" -eq 0 ]; then
    echo "$dir"
  else
    ticket_file "$1"
  fi
}

[ "$#" -ge 1 ] || usage
command=$1
shift
case "$command" in
  list) cmd_list "$@" ;;
  show) cmd_show "$@" ;;
  blockers) cmd_blockers "$@" ;;
  create) cmd_create full "$@" ;;
  create-rough) cmd_create rough "$@" ;;
  edit-body) cmd_edit_body "$@" ;;
  add-blocker) cmd_add_blocker "$@" ;;
  add-decision) cmd_add_decision "$@" ;;
  set-status) cmd_set_status "$@" ;;
  comment) cmd_comment "$@" ;;
  close) cmd_close "$@" ;;
  path) cmd_path "$@" ;;
  *) usage ;;
esac
