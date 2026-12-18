#!/usr/bin/env bash
# Exercises scripts/browser.mjs. The checks that drive a browser need
# playwright-core installed (node browser.mjs install) and Chrome or Edge;
# point DISPATCH_TEST_BROWSER_STATE at the DISPATCH_STATE_DIR that holds it, or
# they use ~/.dispatch.
# Run with: bash tests/browser.test.sh
set -u

native() { if command -v cygpath > /dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi; }

browser="$(native "$(cd "$(dirname "$0")/.." && pwd)/plugins/dispatch/scripts/browser.mjs")"
work="$(mktemp -d)"
failures=0

pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; failures=$((failures + 1)); }
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
check() { # name, then a command that succeeds when the check passes
  local name=$1
  shift
  if "$@"; then pass "$name"; else fail "$name"; fi
}

if ! command -v node > /dev/null 2>&1; then
  echo "skip - node isn't installed"
  exit 0
fi

# Without playwright-core, check and run say how to fix it.
out=$(DISPATCH_STATE_DIR="$(native "$work/empty")" node "$browser" check)
status=$?
check "check without playwright-core exits non-zero" [ "$status" -ne 0 ]
check "check names the install command" contains "$out" "browser.mjs\" install"
printf 'export default async () => {};\n' > "$work/noop.mjs"
out=$(DISPATCH_STATE_DIR="$(native "$work/empty")" node "$browser" run "$(native "$work/noop.mjs")")
check "run without playwright-core is an error" contains "$out" "RESULT: error"

state="${DISPATCH_TEST_BROWSER_STATE:-$HOME/.dispatch}"
export DISPATCH_STATE_DIR="$(native "$state")"
if ! node "$browser" check > /dev/null 2>&1; then
  echo "skip - no browser is set up in $state"
  rm -rf "$work"
  [ "$failures" -eq 0 ] && echo "all passed" || { echo "$failures failed"; exit 1; }
  exit 0
fi

# A small app: a page whose CSP blocks an inline script, whose own script
# logs an error, with a missing image, and a sign-in that sets a cookie.
port=41940
cat_server="$work/server.js"
printf '%s\n' \
  "const http = require('http');" \
  "http.createServer((req, res) => {" \
  "  const u = new URL(req.url, 'http://x');" \
  "  if (u.pathname === '/') {" \
  "    res.writeHead(200, { 'Content-Type': 'text/html', 'Content-Security-Policy': \"script-src 'self'\" });" \
  "    return res.end('<title>Home</title><script>window.inline = 1</script><script src=\"/app.js\"></script><img src=\"/missing.png\"><a href=\"/me\">Me</a>');" \
  "  }" \
  "  if (u.pathname === '/app.js') { res.writeHead(200, { 'Content-Type': 'text/javascript' }); return res.end(\"console.error('boom from app')\"); }" \
  "  if (u.pathname === '/login') { res.writeHead(302, { 'Set-Cookie': 'who=' + u.searchParams.get('name') + '; Path=/', Location: '/me' }); return res.end(); }" \
  "  if (u.pathname === '/me') { const m = /who=([^;]+)/.exec(req.headers.cookie || ''); res.writeHead(200, { 'Content-Type': 'text/html' }); return res.end('<p id=\"who\">' + (m ? m[1] : 'nobody') + '</p>'); }" \
  "  res.writeHead(404); res.end();" \
  "}).listen($port, '127.0.0.1');" > "$cat_server"
node "$(native "$cat_server")" &
server=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do
  curl -s -o /dev/null "http://127.0.0.1:$port/me" && break
  sleep 0.5
done
export DISPATCH_URL="http://127.0.0.1:$port/"

printf '%s\n' \
  "export default async ({ person, url, shot, log }) => {" \
  "  const priya = await person('Priya');" \
  "  await priya.goto(url('/'));" \
  "  log('title', await priya.title());" \
  "  await shot(priya, 'home');" \
  "  await priya.goto(url('/login?name=Priya'));" \
  "  const sam = await person('Sam');" \
  "  await sam.goto(url('/me'));" \
  "  log('priya', await priya.locator('#who').textContent());" \
  "  log('sam', await sam.locator('#who').textContent());" \
  "};" > "$work/check.mjs"
out=$(node "$browser" run "$(native "$work/check.mjs")")
status=$?
check "run finishes a script" contains "$out" "RESULT: done"
check "run exits zero when the script finishes" [ "$status" -eq 0 ]
check "log lines reach the report" contains "$out" "LOG title Home"
check "a person keeps their own cookies" contains "$out" "LOG priya Priya"
check "another person starts signed out" contains "$out" "LOG sam nobody"
check "console errors are reported" contains "$out" "[Priya] console error: boom from app"
check "CSP violations are reported" contains "$out" "violates the following Content Security Policy directive 'script-src"
check "each CSP violation is reported once" [ "$(printf '%s\n' "$out" | grep -c "Content Security Policy")" -eq 1 ]
check "HTTP errors are reported" contains "$out" "[Priya] HTTP 404: GET http://127.0.0.1:$port/missing.png"
check "a screenshot is saved beside the script" [ -s "$work/home.png" ]
check "the screenshot's path is reported" contains "$out" "SHOT home:"
check "a clean page reports no problems for its person" bash -c '! printf "%s" "$1" | grep -q "\[Sam\]"' _ "$out"

printf '%s\n' \
  "export default async ({ person, url }) => {" \
  "  const p = await person('Priya');" \
  "  await p.goto(url('/me'));" \
  "  await p.locator('#nothing-here').click({ timeout: 1000 });" \
  "};" > "$work/fails.mjs"
out=$(node "$browser" run "$(native "$work/fails.mjs")")
status=$?
check "a script that throws is an error" contains "$out" "RESULT: error"
check "an error exits non-zero" [ "$status" -ne 0 ]

out=$(env -u DISPATCH_URL node "$browser" run "$(native "$work/check.mjs")")
check "url() without DISPATCH_URL says how to set it" contains "$out" "isolate.sh start"

dir=$(node "$browser" scratch)
check "scratch makes a folder" [ -d "$dir" ]
rm -rf "$dir"

kill "$server" 2> /dev/null
wait "$server" 2> /dev/null
rm -rf "$work"

if [ "$failures" -eq 0 ]; then
  echo "all passed"
else
  echo "$failures failed"
  exit 1
fi
