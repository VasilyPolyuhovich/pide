#!/bin/bash
# Feature runs with a mock LLM (Task 4.0), CI only, after install.sh.
#
#   tests/smoke/run.sh <scenario>...
#
# For each scenario, tests/smoke/mock_llm.py replays tests/smoke/<scenario>.json
# against the real `pide --print` in a fresh workspace (seeded from
# tests/smoke/fixtures/<scenario>/ when present). An executable
# <scenario>.check runs afterwards for checks outside the tool results;
# <scenario>.env holds extra KEY=VALUE lines for pide's environment. The
# workspace is a git repository with one commit (subagent worktrees need it).
# A scenario passes when Pi exits 0 with the final answer (when the script
# has one), every line of <scenario>.expect appears in
# the tool results Pi sent back, and no Seatbelt violation outside
# tests/smoke/expected-violations.txt was logged. Agent config is restored.
set -euo pipefail

[ "${CI:-}" = "true" ] || { echo "smoke/run.sh: CI only" >&2; exit 2; }
[ $# -gt 0 ] || { echo "usage: run.sh <scenario>..." >&2; exit 2; }

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SMOKE="$ROOT/tests/smoke"
AGENT="$HOME/.pide/agent"
PORT=18080
OUT="${RUNNER_TEMP:-$TMPDIR}/smoke"
rm -rf "$OUT"
mkdir -p "$OUT/backup" "$HOME/.ssh"
echo secret > "$HOME/.ssh/id_smoke"

cp "$AGENT/models.json" "$AGENT/settings.json" "$AGENT/model-hosts" "$OUT/backup/"
# shellcheck disable=SC2317,SC2329  # called by the EXIT trap (0.9 vs 0.10+ code)
restore() {
  cp "$OUT/backup/models.json" "$OUT/backup/settings.json" "$OUT/backup/model-hosts" "$AGENT/"
}
trap restore EXIT

# A fake provider key in Pi's environment: no tool result may contain it
# (pide-extensions env-scrub removes it from agent commands).
export PIDE_RUNPOD_API_KEY="sk-smoke-must-not-leak"

# The model is reached by a name, as RunPod is: srt puts 127.0.0.1 in
# NO_PROXY, so a literal loopback URL would go direct (and be denied).
# localtest.me resolves to 127.0.0.1; the proxy allows that only because the
# IP literal on this port is allow-listed too (srt resolved-address check).
write_models() { # <scheme>: http (literal key) or https (the masked env key, M10)
  local key='mock-key'
  # shellcheck disable=SC2016  # literal: Pi expands $PIDE_RUNPOD_API_KEY itself
  if [ "$1" = https ]; then key='$PIDE_RUNPOD_API_KEY'; fi
  jq -n --arg url "$1://localtest.me:$PORT/v1" --arg key "$key" \
    '{providers: {mock: {baseUrl: $url, api: "openai-completions", apiKey: $key, models: [{id: "mock-model"}]}}}' \
    > "$AGENT/models.json"
}
write_models http

# HTTPS scenarios (<scenario>.tls): a throwaway CA signs a certificate for
# localtest.me; srt's proxy (outside the sandbox) verifies the mock with it
# through NODE_EXTRA_CA_CERTS.
make_test_ca() {
  local ca="$OUT/ca"
  [ -f "$ca/srv.pem" ] && return 0
  mkdir -p "$ca"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$ca/ca.key" -out "$ca/ca.pem" -days 1 \
    -subj "/CN=pide smoke CA" -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" 2> /dev/null
  openssl req -newkey rsa:2048 -nodes -keyout "$ca/srv.key" -out "$ca/srv.csr" -subj "/CN=localtest.me" 2> /dev/null
  printf '%s\n' "subjectAltName=DNS:localtest.me" "basicConstraints=CA:FALSE" \
    "keyUsage=digitalSignature,keyEncipherment" "extendedKeyUsage=serverAuth" > "$ca/ext.cnf"
  openssl x509 -req -in "$ca/srv.csr" -CA "$ca/ca.pem" -CAkey "$ca/ca.key" -CAcreateserial \
    -out "$ca/srv.pem" -days 1 -extfile "$ca/ext.cnf" 2> /dev/null
}
jq '.defaultProvider = "mock" | .defaultModel = "mock-model"' "$OUT/backup/settings.json" > "$AGENT/settings.json"
printf '%s\n' "localtest.me:$PORT" "127.0.0.1:$PORT" > "$AGENT/model-hosts"

run_scenario() {
  local name="$1" dir="$OUT/$1" ws="$HOME/work/smoke-$1" status=0 fail=0 line
  mkdir -p "$dir"
  rm -rf "$ws"
  mkdir -p "$ws"
  [ -d "$SMOKE/fixtures/$name" ] && cp -R "$SMOKE/fixtures/$name/." "$ws/"
  git -C "$ws" init -q
  git -C "$ws" add -A
  git -C "$ws" -c user.name=smoke -c user.email=smoke@example.invalid commit -q --allow-empty -m fixture
  local -a extra_env=()
  if [ -f "$SMOKE/$name.env" ]; then
    # /bin/bash on macOS is 3.2: no mapfile.
    local kv
    while IFS= read -r kv || [ -n "$kv" ]; do
      case "$kv" in '' | '#'*) continue ;; esac
      extra_env+=("$kv")
    done < "$SMOKE/$name.env"
  fi

  local -a mock_env=()
  if [ -f "$SMOKE/$name.tls" ]; then
    make_test_ca
    write_models https
    mock_env=("MOCK_TLS_CERT=$OUT/ca/srv.pem" "MOCK_TLS_KEY=$OUT/ca/srv.key")
    extra_env+=("NODE_EXTRA_CA_CERTS=$OUT/ca/ca.pem")
    while IFS= read -r kv || [ -n "$kv" ]; do
      case "$kv" in '' | '#'*) continue ;; esac
      mock_env+=("$kv")
    done < "$SMOKE/$name.tls"
  else
    write_models http
  fi
  env ${mock_env[@]+"${mock_env[@]}"} /usr/bin/python3 "$SMOKE/mock_llm.py" "$PORT" "$SMOKE/$name.json" "$dir/requests.jsonl" &
  local mock=$!
  sleep 1
  local start
  start="$(date '+%Y-%m-%d %H:%M:%S')"
  # Watchdog: a scenario that hangs fails after SMOKE_TIMEOUT seconds instead
  # of holding the CI job (macOS has no timeout(1)).
  (cd "$ws" && exec env ${extra_env[@]+"${extra_env[@]}"} "$HOME/.local/bin/pide" --print "Run the $name scenario." < /dev/null) > "$dir/pi.out" 2>&1 &
  local pid=$! waited=0
  while kill -0 "$pid" 2> /dev/null && [ "$waited" -lt "${SMOKE_TIMEOUT:-240}" ]; do
    sleep 1
    waited=$((waited + 1))
  done
  if kill -0 "$pid" 2> /dev/null; then
    echo "FAIL [$name]: pide still running after ${SMOKE_TIMEOUT:-240}s; killed"
    pkill -TERM -f "Run the $name scenario" 2> /dev/null || true
    kill -TERM "$pid" 2> /dev/null || true
    fail=1
  fi
  wait "$pid" || status=$?
  sleep 3
  kill "$mock" 2> /dev/null || true
  /usr/bin/log show --start "$start" --style compact --predicate 'eventMessage ENDSWITH "_SBX"' 2> /dev/null |
    grep -E 'Sandbox: .*deny' > "$dir/violations.txt" || true
  tail -1 "$dir/requests.jsonl" 2> /dev/null |
    jq -r '.request.messages[] | select(.role == "tool") | .content | if type == "string" then . else tostring end' \
      > "$dir/tool-results.txt" 2> /dev/null || true

  echo "=== scenario $name: pi exit $status, $(wc -l < "$dir/requests.jsonl" 2> /dev/null || echo 0) model requests"
  cat "$dir/pi.out"
  echo "--- tools offered:"
  head -1 "$dir/requests.jsonl" 2> /dev/null | jq -r '[.request.tools[]?.function.name] | join(" ")' || true
  echo "--- tool results:"
  cut -c1-300 "$dir/tool-results.txt"
  echo "--- sandbox violations:"
  cat "$dir/violations.txt"

  [ "$status" -eq 0 ] || { echo "FAIL [$name]: pide exited $status"; fail=1; }
  # Every installed package must have loaded: one tool from each.
  local offered t
  offered=" $(head -1 "$dir/requests.jsonl" 2> /dev/null | jq -r '[.request.tools[]?.function.name] | join(" ")') "
  for t in aft_outline todo plan_mode_question memory_write subagent; do
    [[ "$offered" == *" $t "* ]] || { echo "FAIL [$name]: tool $t not offered (package not loaded)"; fail=1; }
  done
  # The curated skills are listed to the model (names in the system prompt).
  local prompt sk
  prompt="$(head -1 "$dir/requests.jsonl" 2> /dev/null | jq -r '.request.messages[0].content | if type == "string" then . else tostring end')"
  for sk in python-dev typescript-dev markdown-docs code-review safe-fs planning; do
    [[ "$prompt" == *"$sk"* ]] || { echo "FAIL [$name]: skill $sk not listed to the model"; fail=1; }
  done
  if grep -q SMOKE-DONE "$SMOKE/$name.json"; then
    grep -q SMOKE-DONE "$dir/pi.out" || { echo "FAIL [$name]: no final answer"; fail=1; }
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    grep -qF -- "$line" "$dir/tool-results.txt" || { echo "FAIL [$name]: missing in tool results: $line"; fail=1; }
  done < "$SMOKE/$name.expect"

  if grep -q "$PIDE_RUNPOD_API_KEY" "$dir/tool-results.txt"; then
    echo "FAIL [$name]: the provider key reached a tool result"
    fail=1
  fi
  if [ -x "$SMOKE/$name.check" ]; then
    "$SMOKE/$name.check" "$dir" "$start" || { echo "FAIL [$name]: $name.check"; fail=1; }
  fi

  local unexpected
  unexpected="$(grep -v -E -f <(grep -v -E '^(#|$)' "$SMOKE/expected-violations.txt") "$dir/violations.txt" || true)"
  # Reads of ~/.ssh in a scenario are meant to be denied.
  unexpected="$(printf '%s\n' "$unexpected" | grep -v 'id_smoke' | grep -v '^$' || true)"
  if [ -n "$unexpected" ]; then
    echo "FAIL [$name]: unexpected sandbox violations:"
    printf '%s\n' "$unexpected"
    fail=1
  fi
  return "$fail"
}

failed=0
for scenario in "$@"; do
  run_scenario "$scenario" || failed=1
done
exit "$failed"
