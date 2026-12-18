#!/usr/bin/env bash
# Gives each worktree its own copy of what the repo's app would otherwise
# share: ports from one pool for the whole machine, and environment variables
# built from them, such as a database name. Set by "isolation" in
# .claude/dispatch.json:
#
#   "isolation": {
#     "ports": ["web"],
#     "env": { "PORT": "{port:web}", "DATABASE_URL": "postgres://localhost/app_{slot}" },
#     "start": "npm run dev",
#     "url": "http://localhost:{port:web}/",
#     "teardown": "dropdb --if-exists app_{slot}"
#   }
#
# {slot} is the worktree's own name in lowercase letters and digits, and
# {port:<name>} is one of its ports. Commands also get DISPATCH_SLOT,
# DISPATCH_PORT_<NAME>, and DISPATCH_URL when url is set.
#
#   isolate.sh env                     print this worktree's variables, KEY=VALUE a line
#   isolate.sh run <command> [args]    run a command with them set
#   isolate.sh start                   start the app in the background, wait for url, print it
#   isolate.sh stop                    stop the app that start started
#   isolate.sh teardown <worktree>...  stop its app, run teardown, free its ports
#   isolate.sh sweep                   tear down every slot whose worktree is gone
#
# Run env, run, start and stop from inside the worktree. Without an isolation
# block, run just runs the command and the others do nothing. Ports come from
# 41000-41999, or DISPATCH_PORT_FIRST to DISPATCH_PORT_LAST, and are claimed
# under DISPATCH_STATE_DIR (~/.dispatch by default), so worktrees of every repo
# on the machine share one pool. start waits DISPATCH_START_WAIT seconds (240).
set -u
. "$(dirname "$0")/worktree-lib.sh"

die() {
  echo "isolate.sh: $*" >&2
  exit 1
}

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

[ "$#" -ge 1 ] || usage
action=$1
shift

state="${DISPATCH_STATE_DIR:-$HOME/.dispatch}"
first="${DISPATCH_PORT_FIRST:-41000}"
last="${DISPATCH_PORT_LAST:-41999}"
start_wait="${DISPATCH_START_WAIT:-240}"

common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || die "run this from inside the repo"
slots="$common/dispatch/slots"
flat=$(dispatch_config_flat 2>/dev/null) || flat=""

setting() { printf '%s\n' "$flat" | dispatch_setting "$1"; }
isolated() { printf '%s\n' "$flat" | grep -q '^isolation\.[^=]*=.'; }
config_ports() { printf '%s\n' "$flat" | sed -n 's/^isolation\.ports\[[0-9]*\]=//p'; }
env_names() { printf '%s\n' "$flat" | sed -n 's/^isolation\.env\.\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p'; }

case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) windows=yes ;;
  *) windows=no ;;
esac

# The slot of a worktree: its folder's name in lowercase letters and digits,
# which any database, container, or file name accepts.
slot_of() { # worktree path
  local s
  s=$(basename "${1//\\//}" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9' | cut -c1-24)
  echo "${s:-worktree}"
}

# Sets slot, dir, and worktree for a worktree path.
use_worktree() { # path
  worktree=${1//\\//}
  slot=$(slot_of "$worktree")
  dir="$slots/$slot"
}

record_value() { sed -n "s/^$1=//p" "$dir/record" 2>/dev/null | head -n 1; }
record_ports() { sed -n 's/^port\.\([^=]*\)=.*/\1/p' "$dir/record" 2>/dev/null; }

# Runs a command while holding the machine's allocation lock. A lock held for
# more than 30 seconds was left by a process that died, and is taken over.
# The lock is released on exit too, so a die inside the command can't keep it.
holding=no
release_lock() {
  [ "$holding" = yes ] && rmdir "$state/alloc.lock" 2> /dev/null
  holding=no
}
trap release_lock EXIT
with_lock() { # command...
  local lock="$state/alloc.lock" tries=0 rc
  mkdir -p "$state"
  until mkdir "$lock" 2> /dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -ge 300 ]; then
      rm -rf "$lock"
      tries=0
    fi
    sleep 0.1
  done
  holding=yes
  "$@"
  rc=$?
  release_lock
  return "$rc"
}

# On Windows a closed port takes two seconds to probe, so read what listens
# and what the system reserves (Hyper-V and WSL ranges) once instead.
load_busy() {
  busy=""
  excluded=""
  [ "$windows" = yes ] || return 0
  busy=$(netstat -an 2> /dev/null | awk '$1 == "TCP" && $NF == "LISTENING" { n = split($2, a, ":"); print a[n] }')
  excluded=$(netsh interface ipv4 show excludedportrange protocol=tcp 2> /dev/null | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { print $1, $2 }')
}

port_busy() { # port
  if [ "$windows" = yes ]; then
    printf '%s\n' "$busy" | grep -qx "$1" && return 0
    printf '%s\n' "$excluded" | awk -v p="$1" '$1 + 0 <= p + 0 && p + 0 <= $2 + 0 { hit = 1 } END { exit !hit }'
    return
  fi
  (exec 3<> "/dev/tcp/127.0.0.1/$1") 2> /dev/null
}

# Claims a port for $dir. A claim whose slot no longer exists is taken over.
claim() { # port
  local c="$state/ports/$1" owner
  mkdir -p "$state/ports"
  if mkdir "$c" 2> /dev/null; then
    echo "$dir" > "$c/owner"
    return 0
  fi
  owner=$(cat "$c/owner" 2> /dev/null)
  if [ -n "$owner" ] && [ ! -d "$owner" ]; then
    echo "$dir" > "$c/owner"
    return 0
  fi
  return 1
}

# Frees the ports claimed for $dir.
free_ports() {
  local p
  for p in $(sed -n 's/^port\.[^=]*=//p' "$dir/record" 2> /dev/null); do
    [ "$(cat "$state/ports/$p/owner" 2> /dev/null)" = "$dir" ] && rm -rf "$state/ports/$p"
  done
}

# True when $dir's record has exactly the ports the config names.
record_current() {
  [ -f "$dir/record" ] || return 1
  [ "$(record_ports | sort)" = "$(config_ports | sort)" ]
}

allocate() {
  record_current && return 0
  free_ports
  mkdir -p "$dir"
  local rec="worktree=$worktree" p=$first name
  load_busy
  for name in $(config_ports); do
    case "$name" in
      *[!A-Za-z0-9_-]*) die "port name \"$name\" may only use letters, digits, _ and -" ;;
    esac
    until [ "$p" -gt "$last" ] || { ! port_busy "$p" && claim "$p"; }; do
      p=$((p + 1))
    done
    [ "$p" -le "$last" ] || die "no free port left in $first-$last for \"$name\""
    rec="$rec
port.$name=$p"
    p=$((p + 1))
  done
  printf '%s\n' "$rec" > "$dir/record"
}

# Gives the current worktree its slot and ports, once.
ensure_slot() {
  local top
  top=$(git rev-parse --show-toplevel 2> /dev/null) || die "run this from inside a worktree"
  use_worktree "$top"
  record_current || with_lock allocate || exit 1
}

# Sets expanded to a template with {slot} and {port:<name>} filled in.
expand() { # template
  local name p
  expanded=${1//"{slot}"/$slot}
  for name in $(record_ports); do
    p=$(record_value "port\.$name")
    expanded=${expanded//"{port:$name}"/$p}
  done
  case "$expanded" in
    *"{port:"*) die "\"$1\" names a port that isolation.ports doesn't list" ;;
  esac
}

# Sets vars to the slot's variables, as NAME=VALUE words for export.
build_vars() {
  local name upper url var
  vars=("DISPATCH_SLOT=$slot")
  for name in $(record_ports); do
    upper=$(printf '%s' "$name" | tr 'a-z-' 'A-Z_')
    vars+=("DISPATCH_PORT_$upper=$(record_value "port\.$name")")
  done
  url=$(setting isolation.url)
  if [ -n "$url" ]; then
    expand "$url"
    vars+=("DISPATCH_URL=$expanded")
  fi
  for var in $(env_names); do
    expand "$(setting "isolation.env.$var")"
    vars+=("$var=$expanded")
  done
}

app_pid() { sed -n 's/^pid=//p' "$dir/app.pid" 2> /dev/null; }
app_winpid() { sed -n 's/^winpid=//p' "$dir/app.pid" 2> /dev/null; }

# When a process started, so a process ID the system has since given to
# another program is never taken for the app. Empty once it has exited.
process_stamp() { # pid, winpid
  if [ -n "$2" ]; then
    powershell.exe -NoProfile -NonInteractive -Command "try { (Get-Process -Id $2 -ErrorAction Stop).StartTime.Ticks } catch { }" 2> /dev/null | tr -d '\r'
  else
    ps -o lstart= -p "$1" 2> /dev/null
  fi
}

app_alive() {
  local stamp
  stamp=$(sed -n 's/^stamp=//p' "$dir/app.pid" 2> /dev/null)
  [ -n "$stamp" ] && [ "$(process_stamp "$(app_pid)" "$(app_winpid)")" = "$stamp" ]
}

stop_app() {
  [ -f "$dir/app.pid" ] || return 0
  local pid winpid port tries=0
  pid=$(app_pid)
  winpid=$(app_winpid)
  if [ -n "$winpid" ]; then
    app_alive && taskkill //F //T //PID "$winpid" > /dev/null 2>&1
    # A launcher that exited may have left its server running, outside the
    # tree. Whatever still listens on this slot's ports was started for it.
    for port in $(sed -n 's/^port\.[^=]*=//p' "$dir/record" 2> /dev/null); do
      for pid in $(netstat -ano 2> /dev/null | awk -v port=":$port" '$1 == "TCP" && $4 == "LISTENING" && substr($2, length($2) - length(port) + 1) == port { print $5 }' | sort -u); do
        taskkill //F //T //PID "$pid" > /dev/null 2>&1
      done
    done
  elif [ -n "$pid" ] && app_alive; then
    kill -TERM -- "-$pid" 2> /dev/null || kill -TERM "$pid" 2> /dev/null
    while app_alive && [ "$tries" -lt 20 ]; do
      sleep 0.5
      tries=$((tries + 1))
    done
    app_alive && kill -KILL -- "-$pid" 2> /dev/null
  fi
  rm -f "$dir/app.pid"
  echo "stopped the app for $slot"
}

start_app() {
  local cmd url code deadline pid winpid=""
  cmd=$(setting isolation.start)
  [ -n "$cmd" ] || die "isolation.start isn't set in .claude/dispatch.json"
  [ -n "$(setting isolation.url)" ] || die "isolation.url isn't set, so start can't tell when the app is up"
  ensure_slot
  build_vars
  expand "$(setting isolation.url)"
  url=$expanded
  if app_alive; then
    echo "URL: $url"
    echo "LOG: $dir/app.log"
    return 0
  fi
  export "${vars[@]}"
  # Its own process group, so stop ends everything it started.
  (
    cd "$worktree" || exit 1
    set -m
    nohup bash -c "$cmd" > "$dir/app.log" 2>&1 < /dev/null &
    echo "pid=$!" > "$dir/app.pid"
  )
  pid=$(app_pid)
  [ -r "/proc/$pid/winpid" ] && winpid=$(cat "/proc/$pid/winpid")
  [ -n "$winpid" ] && echo "winpid=$winpid" >> "$dir/app.pid"
  echo "stamp=$(process_stamp "$pid" "$winpid")" >> "$dir/app.pid"
  deadline=$(($(date +%s) + start_wait))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    code=$(curl -ks -o /dev/null -w '%{http_code}' --max-time 5 "$url" 2> /dev/null)
    if [ -n "$code" ] && [ "$code" != "000" ]; then
      echo "URL: $url"
      echo "LOG: $dir/app.log"
      return 0
    fi
    if ! app_alive; then
      tail -n 40 "$dir/app.log" >&2
      rm -f "$dir/app.pid"
      die "the app stopped before $url answered"
    fi
    sleep 2
  done
  tail -n 40 "$dir/app.log" >&2
  stop_app > /dev/null
  die "$url didn't answer within ${start_wait}s"
}

# Tears down the slot in $dir: stops its app, runs isolation.teardown with its
# variables, frees its ports. A failed teardown keeps the slot for next time.
# The config is the worktree's own while the worktree exists, since that's
# what its slot was made from, and the one here once it's gone.
teardown_slot() {
  local td where here_flat=$flat rc=0
  worktree=$(record_value worktree)
  where=$worktree
  if [ -d "$where" ]; then
    flat=$(cd "$where" && dispatch_config_flat 2> /dev/null) || flat=$here_flat
  else
    where=$(dispatch_main_root)
  fi
  stop_app > /dev/null
  td=$(setting isolation.teardown)
  if [ -n "$td" ] && [ -f "$dir/record" ]; then
    build_vars
    expand "$td"
    if ! (cd "$where" && export "${vars[@]}" && bash -c "$expanded"); then
      echo "isolate.sh: the teardown for $slot failed; it's kept for the next sweep" >&2
      rc=1
    fi
  fi
  flat=$here_flat
  [ "$rc" -eq 0 ] || return 1
  with_lock free_ports
  rm -rf "$dir"
  echo "tore down $slot"
}

# Frees claims, from any repo, whose slot no longer exists.
free_orphans() {
  local c owner
  for c in "$state"/ports/*/; do
    [ -d "$c" ] || continue
    owner=$(cat "$c/owner" 2> /dev/null)
    [ -n "$owner" ] && [ ! -d "$owner" ] && rm -rf "$c"
  done
  return 0
}

status=0
case "$action" in
  env)
    if isolated; then
      ensure_slot
      build_vars
      printf '%s\n' "${vars[@]}"
    fi
    ;;
  run)
    [ "$#" -ge 1 ] || usage
    if isolated; then
      ensure_slot
      build_vars
      export "${vars[@]}"
    fi
    exec "$@"
    ;;
  start)
    isolated || die "isolation isn't set in .claude/dispatch.json"
    start_app
    ;;
  stop)
    isolated || exit 0
    top=$(git rev-parse --show-toplevel 2> /dev/null) || die "run this from inside a worktree"
    use_worktree "$top"
    stop_app
    ;;
  teardown)
    [ "$#" -ge 1 ] || usage
    for path in "$@"; do
      use_worktree "$path"
      [ -d "$dir" ] || continue
      teardown_slot || status=1
    done
    ;;
  sweep)
    for d in "$slots"/*/; do
      [ -d "$d" ] || continue
      dir=${d%/}
      slot=$(basename "$dir")
      if [ ! -f "$dir/record" ]; then
        rm -rf "$dir"
        continue
      fi
      [ -d "$(record_value worktree)" ] && continue
      teardown_slot || status=1
    done
    with_lock free_orphans
    ;;
  *)
    usage
    ;;
esac
exit "$status"
