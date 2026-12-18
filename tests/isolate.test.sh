#!/usr/bin/env bash
# Exercises scripts/isolate.sh, and its use by cleanup.sh and release.sh,
# against throwaway git worktrees. The start and stop checks need node.
# Run with: bash tests/isolate.test.sh
set -u

scripts="$(cd "$(dirname "$0")/.." && pwd)/plugins/dispatch/scripts"
isolate="$scripts/isolate.sh"
repo="$(mktemp -d)"
failures=0

pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; failures=$((failures + 1)); }
check() { # name, then a command that succeeds when the check passes
  local name=$1
  shift
  if "$@"; then pass "$name"; else fail "$name"; fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

export DISPATCH_STATE_DIR="$repo/state"
export DISPATCH_PORT_FIRST=41950
export DISPATCH_PORT_LAST=41959
export DISPATCH_START_WAIT=20

cd "$repo" || exit 1
git init -q -b main
git config user.email test@example.com
git config user.name test
git config core.autocrlf false
echo one > file.txt
git add file.txt
git commit -qm one
mkdir -p .claude

# Without an isolation block, run just runs the command and env prints nothing.
printf '{\n  "branchPrefix": "dispatch/"\n}\n' > .claude/dispatch.json
git worktree add -q -b worktree-agent-a .claude/worktrees/agent-a
out=$(cd .claude/worktrees/agent-a && bash "$isolate" run echo plain)
check "run without isolation runs the command" [ "$out" = plain ]
out=$(cd .claude/worktrees/agent-a && bash "$isolate" env)
check "env without isolation prints nothing" [ -z "$out" ]

marker="$repo/teardown.log"
write_config() { # teardown command
  printf '{\n  "branchPrefix": "dispatch/",\n  "isolation": {\n    "ports": ["web"],\n    "env": { "DB": "app_{slot}", "URLS": "http://127.0.0.1:{port:web}" },\n    "url": "http://127.0.0.1:{port:web}/",\n    "start": "%s",\n    "teardown": "%s"\n  }\n}\n' "$start_cmd" "$1" > .claude/dispatch.json
}
start_cmd='exec node -e \"require(\\\"http\\\").createServer((q, s) => s.end(process.env.DB)).listen(process.env.DISPATCH_PORT_WEB)\"'
write_config 'echo \"down {slot} $DISPATCH_PORT_WEB $DB\" >> '"$marker"

env_a=$(cd .claude/worktrees/agent-a && bash "$isolate" env)
check "env names the slot" contains "$env_a" "DISPATCH_SLOT=agenta"
check "env gives a port from the pool" contains "$env_a" "DISPATCH_PORT_WEB=41950"
check "env fills in {slot}" contains "$env_a" "DB=app_agenta"
check "env fills in {port:web}" contains "$env_a" "URLS=http://127.0.0.1:41950"
check "env sets DISPATCH_URL" contains "$env_a" "DISPATCH_URL=http://127.0.0.1:41950/"
again=$(cd .claude/worktrees/agent-a && bash "$isolate" env)
check "a worktree keeps its port" [ "$again" = "$env_a" ]

git worktree add -q -b worktree-agent-b .claude/worktrees/agent-b
env_b=$(cd .claude/worktrees/agent-b && bash "$isolate" env)
check "another worktree gets another port" contains "$env_b" "DISPATCH_PORT_WEB=41951"

out=$(cd .claude/worktrees/agent-b && bash "$isolate" run bash -c 'echo "$DB $DISPATCH_PORT_WEB"')
check "run passes the variables" [ "$out" = "app_agentb 41951" ]

# A claim whose slot is gone is taken over; a live one is skipped.
mkdir -p "$DISPATCH_STATE_DIR/ports/41952" "$DISPATCH_STATE_DIR/ports/41953"
echo "$repo/gone-slot" > "$DISPATCH_STATE_DIR/ports/41952/owner"
echo "$repo/.git/dispatch/slots/agentb" > "$DISPATCH_STATE_DIR/ports/41953/owner"
git worktree add -q -b worktree-agent-c .claude/worktrees/agent-c
env_c=$(cd .claude/worktrees/agent-c && bash "$isolate" env)
check "a claim whose slot is gone is taken over" contains "$env_c" "DISPATCH_PORT_WEB=41952"
git worktree add -q -b worktree-agent-d .claude/worktrees/agent-d
env_d=$(cd .claude/worktrees/agent-d && bash "$isolate" env)
check "a live claim is skipped" contains "$env_d" "DISPATCH_PORT_WEB=41954"
rm -rf "$DISPATCH_STATE_DIR/ports/41953"

# A template naming a port that isolation.ports doesn't list is refused.
cp .claude/dispatch.json "$repo/good.json"
sed 's/{port:web}"/{port:api}"/' "$repo/good.json" > .claude/dispatch.json
out=$(cd .claude/worktrees/agent-a && bash "$isolate" env 2>&1)
status=$?
check "an unknown port is refused" [ "$status" -ne 0 ]
check "the refusal says why" contains "$out" "doesn't list"
cp "$repo/good.json" .claude/dispatch.json

# Quotes and backslashes survive the trip through dispatch.json.
printf '{\n  "isolation": {\n    "env": { "Q": "say \\"hi\\" \\\\ {slot}" }\n  }\n}\n' > .claude/dispatch.json
out=$(cd .claude/worktrees/agent-a && bash "$isolate" run bash -c 'printf "%s" "$Q"')
check "escaped quotes and backslashes are kept" [ "$out" = 'say "hi" \ agenta' ]
cp "$repo/good.json" .claude/dispatch.json

if command -v node > /dev/null 2>&1; then
  out=$(cd .claude/worktrees/agent-a && bash "$isolate" start 2>&1)
  check "start prints the app's URL" contains "$out" "URL: http://127.0.0.1:41950/"
  body=$(curl -s --max-time 5 http://127.0.0.1:41950/)
  check "the app runs with the slot's variables" [ "$body" = app_agenta ]
  out=$(cd .claude/worktrees/agent-a && bash "$isolate" start 2>&1)
  check "start again finds the app already running" contains "$out" "URL: http://127.0.0.1:41950/"
  (cd .claude/worktrees/agent-a && bash "$isolate" stop > /dev/null)
  sleep 1
  check "stop ends the app" [ -z "$(curl -s --max-time 3 http://127.0.0.1:41950/)" ]

  start_cmd='echo broken; exit 3'
  write_config 'true'
  out=$(cd .claude/worktrees/agent-b && bash "$isolate" start 2>&1)
  status=$?
  check "start fails when the app exits" [ "$status" -ne 0 ]
  check "the failure shows the app's output" contains "$out" "broken"
  cp "$repo/good.json" .claude/dispatch.json

  (cd .claude/worktrees/agent-b && bash "$isolate" start > /dev/null 2>&1)

  # A recorded process ID that now belongs to another program is left alone.
  git worktree add -q -b worktree-agent-h .claude/worktrees/agent-h
  (cd .claude/worktrees/agent-h && bash "$isolate" env > /dev/null)
  sleep 60 &
  other=$!
  {
    echo "pid=$other"
    [ -r "/proc/$other/winpid" ] && echo "winpid=$(cat "/proc/$other/winpid")"
    echo "stamp=not-when-it-started"
  } > "$repo/.git/dispatch/slots/agenth/app.pid"
  (cd .claude/worktrees/agent-h && bash "$isolate" stop > /dev/null)
  check "stop leaves a reused process ID alone" kill -0 "$other"
  kill "$other" 2> /dev/null
else
  echo "skip - start and stop (node isn't installed)"
fi

# teardown runs the teardown command with the slot's variables, then frees it.
: > "$marker"
bash "$isolate" teardown "$repo/.claude/worktrees/agent-b" > /dev/null
check "teardown runs the command with the variables" grep -qx "down agentb 41951 app_agentb" "$marker"
check "teardown frees the port" [ ! -e "$DISPATCH_STATE_DIR/ports/41951" ]
check "teardown removes the slot" [ ! -e "$repo/.git/dispatch/slots/agentb" ]
if command -v node > /dev/null 2>&1; then
  check "teardown stops the app" [ -z "$(curl -s --max-time 3 http://127.0.0.1:41951/)" ]
fi
out=$(bash "$isolate" teardown "$repo/.claude/worktrees/agent-b" 2>&1)
check "teardown of a slot that's gone does nothing" [ -z "$out" ]

# A failed teardown keeps the slot, and sweep tries again once the worktree is gone.
write_config 'exit 1'
out=$(bash "$isolate" teardown "$repo/.claude/worktrees/agent-c" 2>&1)
status=$?
check "a failed teardown exits non-zero" [ "$status" -ne 0 ]
check "a failed teardown keeps the slot" [ -d "$repo/.git/dispatch/slots/agentc" ]
cp "$repo/good.json" .claude/dispatch.json
git worktree remove --force .claude/worktrees/agent-c
: > "$marker"
bash "$isolate" sweep > /dev/null
check "sweep tears down a slot whose worktree is gone" grep -qx "down agentc 41952 app_agentc" "$marker"
check "sweep leaves live slots" [ -d "$repo/.git/dispatch/slots/agenta" ]
mkdir -p "$DISPATCH_STATE_DIR/ports/41958"
echo "$repo/gone-slot" > "$DISPATCH_STATE_DIR/ports/41958/owner"
bash "$isolate" sweep > /dev/null
check "sweep frees claims whose slot is gone" [ ! -e "$DISPATCH_STATE_DIR/ports/41958" ]

# Teardown from the main worktree uses the worktree's own config while it exists.
git worktree add -q -b worktree-agent-g .claude/worktrees/agent-g
cp .claude/dispatch.json .claude/worktrees/agent-g/.claude/dispatch.json 2> /dev/null || {
  mkdir -p .claude/worktrees/agent-g/.claude
  cp .claude/dispatch.json .claude/worktrees/agent-g/.claude/dispatch.json
}
(cd .claude/worktrees/agent-g && bash "$isolate" env > /dev/null)
printf '{\n  "branchPrefix": "dispatch/"\n}\n' > .claude/dispatch.json
: > "$marker"
bash "$isolate" teardown "$repo/.claude/worktrees/agent-g" > /dev/null
check "teardown uses the worktree's own config" grep -q "^down agentg " "$marker"
cp "$repo/good.json" .claude/dispatch.json

# cleanup.sh and release.sh tear a worktree's slot down before removing it.
git -C .claude/worktrees/agent-a switch -q -c dispatch/1-a
: > "$marker"
bash "$scripts/cleanup.sh" "$repo/.claude/worktrees/agent-a" > /dev/null 2>&1
check "cleanup.sh tears down the slot" grep -qx "down agenta 41950 app_agenta" "$marker"
check "cleanup.sh still removes the worktree" [ ! -e .claude/worktrees/agent-a ]
git -C .claude/worktrees/agent-d switch -q -c dispatch/2-d
: > "$marker"
bash "$scripts/release.sh" "$repo/.claude/worktrees/agent-d" > /dev/null 2>&1
check "release.sh tears down the slot" grep -qx "down agentd 41954 app_agentd" "$marker"
check "release.sh keeps the branch" git show-ref --verify -q refs/heads/dispatch/2-d

# A failed teardown doesn't stop cleanup.sh removing the worktree.
write_config 'exit 1'
git worktree add -q -b dispatch/3-e .claude/worktrees/agent-e
(cd .claude/worktrees/agent-e && bash "$isolate" env > /dev/null)
bash "$scripts/cleanup.sh" "$repo/.claude/worktrees/agent-e" > /dev/null 2>&1
check "cleanup.sh removes the worktree when teardown fails" [ ! -e .claude/worktrees/agent-e ]
check "and keeps the slot for the next sweep" [ -d "$repo/.git/dispatch/slots/agente" ]
cp "$repo/good.json" .claude/dispatch.json

# An empty pool is refused.
DISPATCH_PORT_FIRST=41959 DISPATCH_PORT_LAST=41959 bash -c 'mkdir -p "$DISPATCH_STATE_DIR/ports/41959"; echo "'"$repo"'/.git" > "$DISPATCH_STATE_DIR/ports/41959/owner"'
git worktree add -q -b worktree-agent-f .claude/worktrees/agent-f
out=$(cd .claude/worktrees/agent-f && DISPATCH_PORT_FIRST=41959 DISPATCH_PORT_LAST=41959 bash "$isolate" env 2>&1)
status=$?
check "an empty pool is refused" [ "$status" -ne 0 ]
check "the refusal names the pool" contains "$out" "41959-41959"
check "the refusal leaves no lock behind" [ ! -e "$DISPATCH_STATE_DIR/alloc.lock" ]

cd / && rm -rf "$repo"

if [ "$failures" -eq 0 ]; then
  echo "all passed"
else
  echo "$failures failed"
  exit 1
fi
