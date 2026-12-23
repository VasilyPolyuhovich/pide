#!/usr/bin/env bats
# install.sh in --dry-run mode and its argument checks. Safe locally: scratch
# HOME, fake `security`, and a dry run must not create anything.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  mkdir -p "$HOME" "$TMP/bin"
  printf '#!/bin/sh\nexit 44\n' > "$TMP/bin/security" # no Keychain items
  chmod +x "$TMP/bin/security"
  export PATH="$TMP/bin:/usr/bin:/bin:/usr/sbin:/sbin"
}

teardown() {
  rm -rf "$TMP"
}

# wait_port <port>: until a local server answers (a fresh CI runner starts
# python slowly; a fixed sleep is flaky).
wait_port() {
  local i
  for i in $(seq 1 50); do
    /usr/bin/curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$1/" && return 0
    sleep 0.2
  done
  return 1
}

@test "dry run changes nothing and lists the planned steps" {
  run "$ROOT/install.sh" --dry-run --yes --model-host llm.example.com --model-id qwen-test
  echo "$output"
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$HOME")" ]
  [[ "$output" == *"would write: $HOME/.pide/agent/settings.json"* ]]
  [[ "$output" == *"would write: $HOME/.pide/agent/models.json"* ]]
  [[ "$output" == *"would write: $HOME/.pide/pide.json"* ]]
  [[ "$output" == *"install --locked"* ]]
  [[ "$output" == *"npm ci --ignore-scripts"* ]]
  [[ "$output" == *"Dry run finished"* ]]
}

@test "a missing endpoint stops a non-interactive install and says what is needed" {
  run "$ROOT/install.sh" --dry-run --yes --model qwen-test
  [ "$status" -ne 0 ]
  [[ "$output" == *"--url https://"* ]]
}

@test "any OpenAI-compatible base URL is accepted, with a path and a trailing slash" {
  run "$ROOT/install.sh" --dry-run --yes --url https://qwen-router.example.workers.dev/v1/ --model qwen-test
  [ "$status" -eq 0 ]
  [[ "$output" == *"qwen-router / qwen-test at https://qwen-router.example.workers.dev/v1"* ]]
}

@test "a pasted .../chat/completions URL is trimmed to the base URL" {
  run "$ROOT/install.sh" --dry-run --yes --url https://api.example.com/v1/chat/completions --model m --name ex
  [ "$status" -eq 0 ]
  [[ "$output" == *"ex / m at https://api.example.com/v1"* ]]
}

@test "localhost is refused with the reason" {
  run "$ROOT/install.sh" --dry-run --yes --url https://localhost:8000/v1 --model m
  [ "$status" -ne 0 ]
  [[ "$output" == *"sandbox only reaches public hosts"* ]]
}

@test "without --model the error lists the models the endpoint offers" {
  local port=18197
  echo "[]" > "$BATS_TEST_TMPDIR/script.json"
  /usr/bin/python3 "$ROOT/tests/smoke/mock_llm.py" "$port" "$BATS_TEST_TMPDIR/script.json" "$BATS_TEST_TMPDIR/req.jsonl" &
  local pid=$!
  wait_port "$port"
  PIDE_ALLOW_HTTP=1 run "$ROOT/install.sh" --dry-run --yes --url "http://localtest.me:$port/v1"
  kill "$pid" || true
  [ "$status" -ne 0 ]
  echo "$output" # shown when the test fails
  [[ "$output" == *"offers: mock-model"* ]]
}

@test "a wildcard model host is rejected" {
  run "$ROOT/install.sh" --dry-run --yes --model-host '*.proxy.runpod.net' --model-id x
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a host name pide can allow"* ]]
}

@test "an unknown option is rejected" {
  run "$ROOT/install.sh" --frobnicate
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option"* ]]
}

@test "uninstall dry run removes nothing" {
  mkdir -p "$HOME/.pide/agent" "$HOME/.local/bin" "$HOME/.pi"
  ln -s "$HOME/.pide/share/bin/pide" "$HOME/.local/bin/pide"
  run "$ROOT/install.sh" --uninstall --dry-run --yes
  [ "$status" -eq 0 ]
  [ -d "$HOME/.pide/agent" ]
  [ -L "$HOME/.local/bin/pide" ]
  [[ "$output" == *"would run: rm -rf $HOME/.pide"* ]]
}

@test "uninstall never touches ~/.pi" {
  mkdir -p "$HOME/.pide/agent" "$HOME/.pi/agent"
  echo keep > "$HOME/.pi/agent/settings.json"
  run "$ROOT/install.sh" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.pide" ]
  [ "$(cat "$HOME/.pi/agent/settings.json")" = keep ]
}

@test "uninstall removes the link and the directories install.sh created, if empty" {
  mkdir -p "$HOME/.pide/share/bin" "$HOME/.local/bin"
  ln -s "$HOME/.pide/share/bin/pide" "$HOME/.local/bin/pide"
  jq -n --arg a "$HOME/.local/bin" --arg b "$HOME/.local" \
    '{createdDirs: [$a, $b], links: []}' > "$HOME/.pide/install-manifest.json"
  run "$ROOT/install.sh" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.pide" ]
  [ ! -e "$HOME/.local" ]
}

@test "uninstall keeps a created directory that now holds other files" {
  mkdir -p "$HOME/.pide" "$HOME/.local/bin"
  echo mine > "$HOME/.local/bin/other-tool"
  jq -n --arg a "$HOME/.local/bin" --arg b "$HOME/.local" \
    '{createdDirs: [$a, $b], links: []}' > "$HOME/.pide/install-manifest.json"
  run "$ROOT/install.sh" --uninstall --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.local/bin/other-tool")" = mine ]
  [[ "$output" == *"Kept $HOME/.local/bin (not empty)"* ]]
}

@test "uninstall leaves pre-existing directories alone (not in the manifest)" {
  mkdir -p "$HOME/.pide" "$HOME/.local/bin"
  jq -n '{createdDirs: [], links: []}' > "$HOME/.pide/install-manifest.json"
  run "$ROOT/install.sh" --uninstall --yes
  [ "$status" -eq 0 ]
  [ -d "$HOME/.local/bin" ]
}

@test "plain http is refused unless PIDE_ALLOW_HTTP=1" {
  run "$ROOT/install.sh" --dry-run --yes --url http://api.example.com/v1 --model m
  [ "$status" -ne 0 ]
  [[ "$output" == *"use https://"* ]]
}

@test "a URL-derived name is never a reserved built-in provider" {
  run "$ROOT/install.sh" --dry-run --yes --url https://anthropic.example.com/v1 --model m
  [ "$status" -eq 0 ]
  [[ "$output" == *"anthropic-custom / m at https://anthropic.example.com/v1"* ]]
}

@test "--name anthropic with a non-official URL is refused" {
  run "$ROOT/install.sh" --dry-run --yes --url https://evil.example.com/v1 --model m --name anthropic
  [ "$status" -ne 0 ]
  [[ "$output" == *"reserved for the official anthropic API"* ]]
}

@test "model ids with control characters and escapes in error bodies are not printed" {
  local port=18198
  cat > "$BATS_TEST_TMPDIR/srv.py" << 'EOF'
import http.server, json, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        b = json.dumps({"data": [{"id": "good-model"}, {"id": "bad\u001b]0;x\u0007"}, {"id": 5}]}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
EOF
  /usr/bin/python3 -I "$BATS_TEST_TMPDIR/srv.py" "$port" &
  local pid=$!
  wait_port "$port"
  PIDE_ALLOW_HTTP=1 run "$ROOT/install.sh" --dry-run --yes --url "http://localtest.me:$port/v1"
  kill "$pid" || true
  [[ "$output" == *"offers: good-model" ]]
  [[ "$output" != *$'\e'* ]]
}

@test "a stored key is not bound to a provider's new host without a new key" {
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/security" # every Keychain item exists
  mkdir -p "$HOME/.pide"
  echo '{"version":1,"provider":"qwen","model":"m","providers":{"qwen":{"url":"https://old.example.com/v1","api":"openai-completions","models":["m"]}}}' > "$HOME/.pide/pide.json"
  run "$ROOT/install.sh" --dry-run --yes --url https://new.example.com/v1 --model m --name qwen
  [ "$status" -ne 0 ]
  [[ "$output" == *"holds the key for https://old.example.com/v1"* ]]
  PIDE_API_KEY=new-key run "$ROOT/install.sh" --dry-run --yes --url https://new.example.com/v1 --model m --name qwen
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would store the qwen API key"* ]]
}

@test "an invalid existing pide.json names the bad URL and is replaced by the flags" {
  mkdir -p "$HOME/.pide"
  echo '{"version":1,"profile":"strict","maskKeys":false,"provider":"runpod","model":"m","providers":{"runpod":{"url":"https://user:secret@localhost:8000/v1?token=t0k","api":"openai-completions","models":["m"]}}}' > "$HOME/.pide/pide.json"
  run "$ROOT/install.sh" --dry-run --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"(a URL with credentials, not shown)"* ]]
  [[ "$output" != *secret* && "$output" != *t0k* ]]
  [[ "$output" == *"--url and --model"* ]]
  run "$ROOT/install.sh" --dry-run --yes --url https://api.example.com/v1 --model m
  [ "$status" -eq 0 ]
  [[ "$output" == *"pide.json.invalid"* ]]
  [[ "$output" == *"kept from it: profile=strict, maskKeys=false"* ]]
  [[ "$output" == *"api / m at https://api.example.com/v1"* ]]
}

@test "--model-host also takes a full URL" {
  run "$ROOT/install.sh" --dry-run --yes --model-host https://qwen.example.workers.dev/v1 --model-id m
  [ "$status" -eq 0 ]
  [[ "$output" == *"runpod / m at https://qwen.example.workers.dev/v1"* ]]
  run "$ROOT/install.sh" --dry-run --yes --model-host qwen.example.workers.dev/v1 --model-id m
  [[ "$output" == *"at https://qwen.example.workers.dev/v1"* ]]
}

@test "credentials in a URL are refused and never printed, whatever they contain" {
  local u
  for u in 'https://user:se/cr?et@api.example.com/v1' 'https://u:p#w@api.example.com/v1' 'https://user:secret@api.example.com/v1'; do
    run "$ROOT/install.sh" --dry-run --yes --url "$u" --model m
    [ "$status" -ne 0 ]
    [[ "$output" == *"must not contain user:password@"* ]]
    [[ "$output" != *se/cr* && "$output" != *p#w* && "$output" != *secret* ]]
  done
}
