#!/usr/bin/env bash
# Wakes an idle router when it's time to look for new work, then exits.
#
#   idle-timer.sh [--fresh] <poll-minutes> [max-wait-minutes]
#
# Prints IDLE_CHECK_DUE once <poll-minutes> have passed since the last check,
# and records now as the last check. Otherwise it waits at most
# [max-wait-minutes] (default 9), prints IDLE_WAITING, and the router starts
# it again without checking anything. The cap is there because long-running
# background commands get killed.
#
# --fresh records now as the last check before waiting, for when the router
# has just checked.
set -u

state_file="$(git rev-parse --git-common-dir)/dispatch-idle-last-check"

if [ "${1:-}" = "--fresh" ]; then
  date +%s > "$state_file"
  shift
fi

poll=${1:?usage: idle-timer.sh [--fresh] <poll-minutes> [max-wait-minutes]}
max_wait=${2:-9}

last=$(cat "$state_file" 2>/dev/null || true)
case "$last" in
  ''|*[!0-9]*) last=$(date +%s); echo "$last" > "$state_file" ;;
esac

due=$(( last + poll * 60 ))
pause=$(( due - $(date +%s) ))
[ "$pause" -gt $(( max_wait * 60 )) ] && pause=$(( max_wait * 60 ))
[ "$pause" -gt 0 ] && sleep "$pause"

now=$(date +%s)
if [ "$now" -ge "$due" ]; then
  echo "$now" > "$state_file"
  echo "IDLE_CHECK_DUE poll=${poll}m"
else
  echo "IDLE_WAITING next_check_in=$(( (due - now + 59) / 60 ))m"
fi
