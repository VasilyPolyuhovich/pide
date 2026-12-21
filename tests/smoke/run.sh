#!/bin/bash
# Feature run with a mock LLM (Task 4.0), CI only, after install.sh.
# Points the installed pide at tests/smoke/mock_llm.py, runs a scripted
# session through the real `pide --print`, then checks:
#   - Pi reached the model through the srt proxy and every tool call worked
#   - no Seatbelt violation outside tests/smoke/expected-violations.txt
# The agent config is restored afterwards.
set -euo pipefail

[ "${CI:-}" = "true" ] || { echo "smoke/run.sh: CI only" >&2; exit 2; }

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
AGENT="$HOME/.pide/agent"
PORT=18080
OUT="${RUNNER_TEMP:-$TMPDIR}/smoke"
WS="$HOME/work/smoke"
rm -rf "$OUT" "$WS"
mkdir -p "$OUT/backup" "$WS" "$HOME/.ssh"
echo secret > "$HOME/.ssh/id_smoke"

cp "$AGENT/models.json" "$AGENT/settings.json" "$AGENT/model-hosts" "$OUT/backup/"
# shellcheck disable=SC2329  # called by the EXIT trap
restore() {
  cp "$OUT/backup/models.json" "$OUT/backup/settings.json" "$OUT/backup/model-hosts" "$AGENT/"
  [ -n "${MOCK_PID:-}" ] && kill "$MOCK_PID" 2> /dev/null || true
}
trap restore EXIT

cat > "$AGENT/models.json" << JSON
{"providers": {"mock": {"baseUrl": "http://localtest.me:$PORT/v1", "api": "openai-completions",
  "apiKey": "mock-key", "models": [{"id": "mock-model"}]}}}
JSON
jq '.defaultProvider = "mock" | .defaultModel = "mock-model"' "$OUT/backup/settings.json" > "$AGENT/settings.json"
# The model is reached by a name, as RunPod is: srt puts 127.0.0.1 in
# NO_PROXY, so a literal loopback URL would go direct (and be denied).
# localtest.me resolves to 127.0.0.1; the proxy allows that only because the
# IP literal on this port is allow-listed too (srt resolved-address check).
printf '%s\n' "localtest.me:$PORT" "127.0.0.1:$PORT" > "$AGENT/model-hosts"

/usr/bin/python3 "$ROOT/tests/smoke/mock_llm.py" "$PORT" "$ROOT/tests/smoke/script.json" "$OUT/requests.jsonl" &
MOCK_PID=$!
sleep 1

start="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
(cd "$WS" && "$HOME/.local/bin/pide" --print "Run the smoke script." < /dev/null) > "$OUT/pi.out" 2>&1 || status=$?
sleep 3
/usr/bin/log show --start "$start" --style compact --predicate 'eventMessage ENDSWITH "_SBX"' 2> /dev/null |
  grep -E 'Sandbox: .*deny' > "$OUT/violations.txt" || true

echo "--- pi output (exit $status)"
cat "$OUT/pi.out"
echo "--- requests: $(wc -l < "$OUT/requests.jsonl" 2> /dev/null || echo 0)"
echo "--- tools offered:"
head -1 "$OUT/requests.jsonl" | jq -r '[.request.tools[]?.function.name] | join(" ")' || true
echo "--- tool results:"
tail -1 "$OUT/requests.jsonl" | jq -r '.request.messages[] | select(.role == "tool") | (.content | tostring | .[0:400])' || true
echo "--- sandbox violations:"
cat "$OUT/violations.txt"

fail=0
[ "$status" -eq 0 ] || { echo "FAIL: pide exited $status"; fail=1; }
grep -q SMOKE-DONE "$OUT/pi.out" || { echo "FAIL: no final answer"; fail=1; }
[ "$(cat "$WS/from-bash.txt" 2> /dev/null)" = "from-bash" ] || { echo "FAIL: bash tool did not write"; fail=1; }
grep -q "smoke-ok" "$WS/smoke.py" 2> /dev/null || { echo "FAIL: write tool did not write"; fail=1; }
tail -1 "$OUT/requests.jsonl" | grep -q 'smoke-ok' || { echo "FAIL: smoke.py did not run"; fail=1; }
tail -1 "$OUT/requests.jsonl" | grep -q 'ssh-denied' || { echo "FAIL: ~/.ssh was readable"; fail=1; }

expected="$ROOT/tests/smoke/expected-violations.txt"
unexpected="$(grep -v -E -f <(grep -v -E '^(#|$)' "$expected") "$OUT/violations.txt" || true)"
# The ~/.ssh read in the script is meant to be denied.
unexpected="$(printf '%s\n' "$unexpected" | grep -v 'id_smoke' | grep -v '^$' || true)"
if [ -n "$unexpected" ]; then
  echo "FAIL: unexpected sandbox violations:"
  printf '%s\n' "$unexpected"
  fail=1
fi
exit "$fail"
