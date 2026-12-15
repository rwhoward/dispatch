#!/usr/bin/env bash
# Exercises scripts/idle-timer.sh in a throwaway git repo.
# Run with: bash tests/idle-timer.test.sh
set -u

script="$(cd "$(dirname "$0")/.." && pwd)/plugins/dispatch/scripts/idle-timer.sh"
repo="$(mktemp -d)"
failures=0

check() { # name, expected substring, actual
  case "$3" in *"$2"*) echo "ok   - $1"; return ;; esac
  echo "FAIL - $1"
  echo "       expected: '$2'"
  echo "       actual:   '$3'"
  failures=$((failures + 1))
}

cd "$repo" || exit 1
git init -q -b main
state="$(git rev-parse --git-common-dir)/dispatch-idle-last-check"

run() { timeout 10 bash "$script" "$@" 2>&1; }

check "a fresh start waits for the poll" "IDLE_WAITING next_check_in=60m" "$(run --fresh 60 0)"
check "a restart keeps the earlier check time" "IDLE_WAITING" "$(run 60 0)"

echo $(( $(date +%s) - 3600 )) > "$state"
check "a check is due once the poll has passed" "IDLE_CHECK_DUE poll=60m" "$(run 60 0)"
check "a due check resets the clock" "IDLE_WAITING" "$(run 60 0)"

echo $(( $(date +%s) - 3600 )) > "$state"
check "--fresh resets the clock" "IDLE_WAITING" "$(run --fresh 60 0)"

echo $(( $(date +%s) - 3600 + 2 )) > "$state"
check "it sleeps until a check comes due" "IDLE_CHECK_DUE" "$(run 60)"

echo garbage > "$state"
check "an unreadable state file starts the clock over" "IDLE_WAITING" "$(run 60 0)"

rm -f "$state"
out="$(run 0)"
status=$?
check "a zero-minute poll is due at once" "IDLE_CHECK_DUE" "$out"
[ "$status" -eq 124 ] && check "it exits before being killed" "exited" "timed out"

cd / && rm -rf "$repo"

if [ "$failures" -eq 0 ]; then
  echo "all passed"
else
  echo "$failures failed"
  exit 1
fi
