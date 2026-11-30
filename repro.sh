#!/usr/bin/env bash
# Starts `eve dev --no-ui`, opens one session over HTTP, and reports whether
# the HostSandbox template initialized. No model login is needed: the template
# is prepared when the session starts, before any model call.
set -uo pipefail
cd "$(dirname "$0")"
PORT_TO_USE="${REPRO_PORT:-3917}"
LOG="$(mktemp -t eve-repro).log"
rm -rf .eve

# Clean env: an inherited PORT / EVE_DEV_* / WORKFLOW_* from a parent eve dev breaks the child.
env -i HOME="$HOME" PATH="$PATH" USER="${USER:-}" LANG="${LANG:-en_US.UTF-8}" TERM=dumb ${EVE_LOG_LEVEL:+EVE_LOG_LEVEL="$EVE_LOG_LEVEL"} \
  ./node_modules/.bin/eve dev --no-ui --port "$PORT_TO_USE" >"$LOG" 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null; wait $PID 2>/dev/null' EXIT

for _ in $(seq 1 150); do
  grep -q "ready at" "$LOG" && break
  kill -0 $PID 2>/dev/null || { echo "eve dev exited:"; cat "$LOG"; exit 2; }
  sleep 0.2
done

echo "eve $(node -p 'require("eve/package.json").version'), sandbox=host, skills: $(ls agent/skills 2>/dev/null | tr '\n' ' ')$( [ -f agent/extensions/code.ts ] && echo '+ code({})')"
curl -s -X POST "http://127.0.0.1:$PORT_TO_USE/eve/v1/session" \
  -H 'content-type: application/json' -d '{"message":"Run pwd with bash."}'
echo

for _ in $(seq 1 100); do
  grep -qE 'initialized [0-9]+ sandbox templates|failed to initialize sandbox template' "$LOG" && break
  sleep 0.2
done

grep -E "^eve: " "$LOG" | awk '!seen[$0]++'
echo "full log: $LOG"
if grep -q 'failed to initialize sandbox template' "$LOG"; then
  echo "RESULT: FAIL (bug reproduced)"; exit 1
elif grep -qE 'initialized [0-9]+ sandbox templates' "$LOG"; then
  echo "RESULT: PASS (template initialized)"; exit 0
else
  echo "RESULT: UNKNOWN"; exit 3
fi
