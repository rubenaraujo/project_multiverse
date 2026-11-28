#!/bin/bash
# End-to-end smoke test: launches the packaged app with posting disabled and a throwaway data folder,
# then checks that the backend answers and that the window shows up and renders something.
# Needs the Mac to be unlocked. Quits any running Multiverse first (they share port 4317).
set -u
cd "$(dirname "$0")"
APP="$PWD/Multiverse.app"
PORT=4317
fail() { echo "FAIL: $1"; cleanup; exit 1; }
DATA=$(mktemp -d)
SHOT=$(mktemp -t multiverse-smoke).png

stop_app() {
  osascript -e 'tell application "Multiverse" to quit' >/dev/null 2>&1
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "Multiverse.app/Contents/MacOS" >/dev/null || break; sleep 1; done
}
cleanup() { stop_app; rm -rf "$DATA" "$SHOT"; }

[ -d "$APP" ] || fail "Multiverse.app not built (run ./make-app.sh)"
stop_app
open -n "$APP" --env ALLOW_POSTING=0 --env PR_REVIEW_DATA="$DATA"

ok=0
for _ in $(seq 1 40); do
  if curl -fs -H "Origin: http://localhost:$PORT" "localhost:$PORT/api/config" >/tmp/multiverse-smoke.json 2>/dev/null; then ok=1; break; fi
  sleep 1
done
[ $ok = 1 ] || fail "backend did not answer on port $PORT"
grep -q '"allowPosting":false' /tmp/multiverse-smoke.json || fail "posting is not disabled in the smoke run"
echo "ok: backend answers, posting disabled"

curl -s -o /dev/null -w '%{http_code}' "localhost:$PORT/index.html" | grep -q 404 || fail "static files should not be served"
echo "ok: non-API paths return 404"

sleep 3
wins=$(osascript -e 'tell application "System Events" to tell process "Multiverse" to count windows' 2>/dev/null || echo 0)
[ "${wins:-0}" -ge 1 ] || fail "no window appeared (is the screen locked?)"
echo "ok: $wins window(s) open"

osascript -e 'tell application "Multiverse" to activate' >/dev/null 2>&1
sleep 1
screencapture -x "$SHOT" || fail "screenshot failed"
size=$(stat -f %z "$SHOT")
[ "$size" -gt 30000 ] || fail "screenshot looks blank ($size bytes)"
echo "ok: window renders ($size byte screenshot)"

cleanup
rm -f /tmp/multiverse-smoke.json
echo "smoke test passed"
