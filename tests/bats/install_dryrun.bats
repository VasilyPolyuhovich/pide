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

@test "a missing model host stops a non-interactive install" {
  run "$ROOT/install.sh" --dry-run --yes --model-id qwen-test
  [ "$status" -ne 0 ]
  [[ "$output" == *"--model-host"* ]]
}

@test "a wildcard model host is rejected" {
  run "$ROOT/install.sh" --dry-run --yes --model-host '*.proxy.runpod.net' --model-id x
  [ "$status" -ne 0 ]
  [[ "$output" == *"exact host"* ]]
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
