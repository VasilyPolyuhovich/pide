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
  run "$ROOT/install.sh" --dry-run --yes --url http://localhost:8000/v1 --model m
  [ "$status" -ne 0 ]
  [[ "$output" == *"sandbox only reaches public hosts"* ]]
}

@test "without --model the error lists the models the endpoint offers" {
  local port=18197
  echo "[]" > "$BATS_TEST_TMPDIR/script.json"
  /usr/bin/python3 "$ROOT/tests/smoke/mock_llm.py" "$port" "$BATS_TEST_TMPDIR/script.json" "$BATS_TEST_TMPDIR/req.jsonl" &
  local pid=$!
  sleep 1
  run "$ROOT/install.sh" --dry-run --yes --url "http://localtest.me:$port/v1"
  kill "$pid" || true
  [ "$status" -ne 0 ]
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
