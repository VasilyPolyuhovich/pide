#!/usr/bin/env bats
# Unit tests for bin/pide with a fake toolchain: a fake srt records its argv,
# environment and the settings file it was given. Nothing real is started.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  export TMPDIR="$TMP/tmp"
  REC="$TMP/rec"
  mkdir -p "$HOME/.pide/agent" "$HOME/.pide/toolchain/node_modules/.bin" "$HOME/.pide/toolchain/bin" "$TMPDIR" "$REC"
  printf '#!/bin/sh\nexit 0\n' > "$HOME/.pide/toolchain/node_modules/.bin/pi"
  printf '#!/bin/sh\nexit 0\n' > "$HOME/.pide/toolchain/bin/node"
  cat > "$HOME/.pide/toolchain/node_modules/.bin/srt" <<FAKE
#!/bin/bash
printf '%s\n' "\$@" > "$REC/argv"
env > "$REC/env"
settings="\$2"
cp "\$settings" "$REC/settings.json"
stat -f '%Lp' "\$settings" > "$REC/mode"
umask > "$REC/umask"
exit "\${FAKE_SRT_EXIT:-0}"
FAKE
  chmod +x "$HOME"/.pide/toolchain/node_modules/.bin/* "$HOME/.pide/toolchain/bin/node"
  write_config runpod anthropic openai
  # Fake Keychain: items are files in $TMP/keychain/<service>. Always first in
  # PATH so the developer's real Keychain is never read by these tests.
  mkdir -p "$TMP/bin" "$TMP/keychain"
  cat > "$TMP/bin/security" <<FAKE
#!/bin/bash
printf '%s\\n' "\$@" > "$REC/security-argv"
f="$TMP/keychain/\$3"
case "\$1" in
  find-generic-password)
    [ "\$2" = -s ] || exit 2
    [ -f "\$f" ] || { echo "security: The specified item could not be found in the keychain." >&2; exit 44; }
    [ "\${4:-}" = -w ] && cat "\$f"
    exit 0 ;;
  delete-generic-password)
    [ -f "\$f" ] || exit 44
    rm "\$f" ;;
  add-generic-password) echo "stored-by-fake" > "$TMP/keychain/\$3" ;;
  *) exit 2 ;;
esac
FAKE
  chmod +x "$TMP/bin/security"
  export PATH="$TMP/bin:$PATH"
  # Launch from a project dir: pide refuses $HOME and its ancestors.
  mkdir -p "$HOME/proj"
  cd "$HOME/proj" || return 1
}

# write_config <provider>...: pide.json with the given providers; runpod is
# active (llm.example.com), anthropic and openai use their public APIs.
write_config() {
  local p providers='{}'
  for p in "$@"; do
    case "$p" in
      runpod) providers="$(jq '.runpod = {url: "https://llm.example.com/v1", api: "openai-completions", models: ["test-model"]}' <<< "$providers")" ;;
      anthropic) providers="$(jq '.anthropic = {url: "https://api.anthropic.com", api: "anthropic-messages"}' <<< "$providers")" ;;
      openai) providers="$(jq '.openai = {url: "https://api.openai.com/v1", api: "openai-responses"}' <<< "$providers")" ;;
    esac
  done
  jq -n --argjson p "$providers" '{version: 1, provider: "runpod", model: "test-model", providers: $p}' > "$HOME/.pide/pide.json"
}

teardown() {
  cd / || true
  rm -rf "$TMP"
}

@test "runs pi through srt with settings, then -- and the user's args" {
  run "$ROOT/bin/pide" --print "two words" -c
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$REC/argv")" = "--settings" ]
  [ "$(sed -n 3p "$REC/argv")" = "--" ]
  [ "$(sed -n 4p "$REC/argv")" = "$HOME/.pide/toolchain/node_modules/.bin/pi" ]
  [ "$(sed -n 5p "$REC/argv")" = "--print" ]
  [ "$(sed -n 6p "$REC/argv")" = "two words" ]
  [ "$(sed -n 7p "$REC/argv")" = "-c" ]
}

@test "refuses to start without srt (no unsandboxed fallback)" {
  rm "$HOME/.pide/toolchain/node_modules/.bin/srt"
  run "$ROOT/bin/pide"
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing to run Pi without the sandbox"* ]]
}

@test "settings file is private while srt runs and removed afterwards" {
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(cat "$REC/mode")" = "600" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "settings file is removed when srt fails, and the exit code is kept" {
  FAKE_SRT_EXIT=3 run "$ROOT/bin/pide"
  [ "$status" -eq 3 ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "settings come from the default profile and the providers in pide.json" {
  run "$ROOT/bin/pide"
  jq -e '.network.allowedDomains | index("llm.example.com")' "$REC/settings.json"
  jq -e '.filesystem.denyRead | index("~/.ssh")' "$REC/settings.json"
}

@test "every provider host is allowed once; extraHosts are added" {
  jq '.extraHosts = ["127.0.0.1:18080"]' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.network.allowedDomains | map(select(test("example|anthropic|openai|127")))' "$REC/settings.json")" = '["127.0.0.1:18080","api.anthropic.com","api.openai.com","llm.example.com"]' ]
}

@test "Pi's models.json and default model are generated from pide.json" {
  echo '{"packages": []}' > "$HOME/.pide/agent/settings.json"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.providers.runpod.baseUrl' "$HOME/.pide/agent/models.json")" = https://llm.example.com/v1 ]
  [ "$(jq -r '.providers.anthropic.apiKey' "$HOME/.pide/agent/models.json")" = '$PIDE_ANTHROPIC_API_KEY' ]
  [ "$(jq -r '.providers.anthropic | has("models")' "$HOME/.pide/agent/models.json")" = false ]
  [ "$(jq -r '.defaultProvider + " " + .defaultModel' "$HOME/.pide/agent/settings.json")" = "runpod test-model" ]
}

@test "each key is masked only at its own provider's host" {
  run "$ROOT/bin/pide"
  [ "$(jq -c '.credentials.envVars[] | select(.name == "PIDE_ANTHROPIC_API_KEY") | .injectHosts' "$REC/settings.json")" = '["api.anthropic.com"]' ]
  [ "$(jq -c '.credentials.envVars[] | select(.name == "PIDE_RUNPOD_API_KEY") | .injectHosts' "$REC/settings.json")" = '["llm.example.com"]' ]
}

@test "maskKeys false in pide.json turns masking off" {
  jq '.maskKeys = false' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'has("credentials")' "$REC/settings.json")" = false ]
}

@test "the profile comes from pide.json; --profile overrides it" {
  jq '.profile = "strict"' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide"
  [ "$(jq -c '.network.allowedDomains | index("registry.npmjs.org")' "$REC/settings.json")" = null ]
  run "$ROOT/bin/pide" --profile default
  [ "$(jq -c '.network.allowedDomains | index("registry.npmjs.org") != null' "$REC/settings.json")" = true ]
}

@test "an older install (models.json + model-hosts) is migrated to pide.json once" {
  rm "$HOME/.pide/pide.json"
  echo '{"providers": {"runpod": {"baseUrl": "https://old.example.com/v1", "api": "openai-completions", "apiKey": "$PIDE_RUNPOD_API_KEY", "models": [{"id": "old-model"}]}}}' > "$HOME/.pide/agent/models.json"
  echo '{"packages": [], "defaultProvider": "runpod", "defaultModel": "old-model"}' > "$HOME/.pide/agent/settings.json"
  echo old.example.com > "$HOME/.pide/agent/model-hosts"
  echo runpod > "$HOME/.pide/agent/providers"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.providers.runpod.url + " " + .model' "$HOME/.pide/pide.json")" = "https://old.example.com/v1 old-model" ]
  [ ! -e "$HOME/.pide/agent/model-hosts" ] && [ ! -e "$HOME/.pide/agent/providers" ]
  jq -e '.network.allowedDomains | index("old.example.com")' "$REC/settings.json"
}

@test "an invalid pide.json stops the launch and names the problem" {
  jq '.provider = "nope"' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide"
  [ "$status" -ne 0 ]
  [[ "$output" == *"active provider must be one of"* ]]
  [ ! -e "$REC/argv" ]
}

@test "an invalid model host stops the launch" {
  jq '.providers.runpod.url = "https://*.proxy.runpod.net/v1"' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide"
  [ "$status" -ne 0 ]
  [ ! -e "$REC/argv" ]
}

@test "environment points Pi and tools at pide's own dirs" {
  run "$ROOT/bin/pide"
  grep -qx "PI_CODING_AGENT_DIR=$HOME/.pide/agent" "$REC/env"
  grep -qx "PI_CODING_AGENT_SESSION_DIR=$HOME/.pide/state/sessions" "$REC/env"
  grep -qx "PI_OFFLINE=1" "$REC/env"
  grep -qx "npm_config_cache=$HOME/.pide/cache/npm" "$REC/env"
  grep -qx "UV_CACHE_DIR=$HOME/.pide/cache/uv" "$REC/env"
  grep -qx "AFT_CACHE_DIR=$HOME/.pide/cache/aft" "$REC/env"
  grep -qx "AFT_STORAGE_DIR=$HOME/.pide/state/aft" "$REC/env"
  grep -qx "REMEMBER_GLOBAL_DIR=$HOME/.pide/state/memory" "$REC/env"
  grep -qx "XDG_CONFIG_HOME=$HOME/.pide/config" "$REC/env"
}

@test "writable state and cache dirs exist before the sandbox starts" {
  run "$ROOT/bin/pide"
  for d in state/sessions state/memory state/audit state/aft cache/npm cache/uv cache/aft worktrees; do
    [ -d "$HOME/.pide/$d" ] || { echo "missing $d"; return 1; }
  done
}

@test "a key in the environment never appears in srt's argv" {
  PIDE_RUNPOD_API_KEY=sk-test-secret-123 run "$ROOT/bin/pide" --print hi
  [ "$status" -eq 0 ]
  [ -s "$REC/argv" ]
  run ! grep -q 'sk-test-secret-123' "$REC/argv"
}

@test "an unsafe profile name is rejected" {
  PIDE_PROFILE=../../etc run "$ROOT/bin/pide"
  [ "$status" -ne 0 ]
  [[ "$output" == *"profile"* ]]
  [ ! -e "$REC/argv" ]
}

@test "pide works when called through a symlink" {
  ln -s "$ROOT/bin/pide" "$TMP/pide-link"
  run "$TMP/pide-link"
  [ "$status" -eq 0 ]
  [ -e "$REC/argv" ]
}

@test "the user's umask is passed through unchanged" {
  umask 022
  run "$ROOT/bin/pide"
  [ "$(cat "$REC/umask")" = "0022" ]
}

@test "a Keychain key is exported to srt's environment" {
  echo sk-runpod-123 > "$TMP/keychain/pide.runpod"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  grep -qx 'PIDE_RUNPOD_API_KEY=sk-runpod-123' "$REC/env"
}

@test "a missing Keychain item is skipped, not an error" {
  echo sk-ant-1 > "$TMP/keychain/pide.anthropic"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  grep -qx 'PIDE_ANTHROPIC_API_KEY=sk-ant-1' "$REC/env"
  run ! grep -q '^PIDE_RUNPOD_API_KEY=' "$REC/env"
  run ! grep -q '^PIDE_OPENAI_API_KEY=' "$REC/env"
}

@test "a Keychain key is in neither argv nor the settings file" {
  echo sk-openai-xyz > "$TMP/keychain/pide.openai"
  run "$ROOT/bin/pide" --print hi
  [ "$status" -eq 0 ]
  grep -qx 'PIDE_OPENAI_API_KEY=sk-openai-xyz' "$REC/env"
  run ! grep -q sk-openai-xyz "$REC/argv" "$REC/settings.json"
}

@test "only keys of configured providers are loaded" {
  write_config runpod
  echo sk-runpod-1 > "$TMP/keychain/pide.runpod"
  echo sk-openai-1 > "$TMP/keychain/pide.openai"
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  grep -qx 'PIDE_RUNPOD_API_KEY=sk-runpod-1' "$REC/env"
  run ! grep -q '^PIDE_OPENAI_API_KEY=' "$REC/env"
}

@test "a provider name with shell syntax is rejected, never run" {
  # shellcheck disable=SC2016  # literal $(...) on purpose: it must never run
  jq --arg n "evil\$(touch $TMP/pwned)" '.providers[$n] = .providers.runpod' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide"
  [ "$status" -ne 0 ]
  [ ! -e "$TMP/pwned" ]
}

@test "refuses to run in the home directory" {
  cd "$HOME" || return 1
  run "$ROOT/bin/pide"
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing to run"* ]]
  [ ! -f "$REC/argv" ]
}

@test "refuses to run in an ancestor of the home directory" {
  cd "$TMP" || return 1
  run "$ROOT/bin/pide"
  [ "$status" -eq 1 ]
  [ ! -f "$REC/argv" ]
}

@test "refuses to run inside ~/.pide, ~/Library, ~/.local and ~/.config" {
  for d in .pide/state Library/LaunchAgents .local/bin .config/x; do
    mkdir -p "$HOME/$d"
    cd "$HOME/$d" || return 1
    run "$ROOT/bin/pide"
    [ "$status" -eq 1 ] || { echo "started in $d"; return 1; }
  done
  [ ! -f "$REC/argv" ]
}

@test "package state dirs in the agent dir exist and are private" {
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(stat -f '%Lp' "$HOME/.pide/agent/pi-plan-mode")" = 700 ]
  [ "$(stat -f '%Lp' "$HOME/.pide/state/permission-logs")" = 700 ]
  [ "$(readlink "$HOME/.pide/agent/extensions/pi-permission-system/logs")" = "$HOME/.pide/state/permission-logs" ]
  [ "$(stat -f '%Lp' "$HOME/.pide/state/missions")" = 700 ]
  [ "$(readlink "$HOME/.pide/agent/missions")" = "$HOME/.pide/state/missions" ]
}

@test "npm, uv and subagents are pointed at pide's own config and dirs" {
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  grep -qx "npm_config_userconfig=$HOME/.pide/config/npmrc" "$REC/env"
  [ -f "$HOME/.pide/config/npmrc" ]
  grep -qx "UV_PYTHON_DOWNLOADS=never" "$REC/env"
  grep -qx "PYTHONPYCACHEPREFIX=$HOME/.pide/cache/python" "$REC/env"
  grep -qx "PI_SUBAGENTS_WORKTREE_DIR=$HOME/.pide/worktrees" "$REC/env"
}

# pide trust runs outside the sandbox: srt is never started.
fake_node() {
  cat > "$HOME/.pide/toolchain/bin/node" <<FAKE
#!/bin/bash
printf '%s\n' "\$@" > "$REC/node-argv"
FAKE
  chmod +x "$HOME/.pide/toolchain/bin/node"
}

@test "pide trust --yes saves trust for the current dir, outside the sandbox" {
  fake_node
  mkdir -p .pi && echo '{"packages":["npm:x@1.0.0"]}' > .pi/settings.json
  run "$ROOT/bin/pide" trust --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *".pi/settings.json"* ]]
  [[ "$output" == *"npm:x@1.0.0"* ]]
  [ "$(sed -n 3,5p "$REC/node-argv" | tr '\n' ' ')" = "set $(pwd -P) true " ]
  [ ! -f "$REC/argv" ]
}

@test "pide trust without a terminal changes nothing" {
  fake_node
  run "$ROOT/bin/pide" trust < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"Not changed"* ]]
  [ ! -f "$REC/node-argv" ]
}

@test "pide untrust saves 'not trusted' for the given dir" {
  fake_node
  mkdir -p "$HOME/other"
  run "$ROOT/bin/pide" untrust "$HOME/other"
  [ "$status" -eq 0 ]
  [ "$(sed -n 3,5p "$REC/node-argv" | tr '\n' ' ')" = "set $(cd "$HOME/other" && pwd -P) false " ]
}

@test "pide trust --list reads trust.json without starting anything" {
  echo '{"/a": true, "/b": false}' > "$HOME/.pide/agent/trust.json"
  run "$ROOT/bin/pide" trust --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"trusted    /a"* ]]
  [[ "$output" == *"untrusted  /b"* ]]
  [ ! -f "$REC/argv" ]
}

@test "pide trust rejects an unknown option" {
  run "$ROOT/bin/pide" trust --bogus
  [ "$status" -eq 2 ]
}

@test "Pi's lockable agent files exist before the sandbox starts" {
  run "$ROOT/bin/pide"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.pide/agent/auth.json")" = "{}" ]
  [ "$(stat -f '%Lp' "$HOME/.pide/agent/auth.json")" = 600 ]
  [ "$(readlink "$HOME/.pide/agent/models-store.json")" = "$HOME/.pide/state/pi/models-store.json" ]
  [ -f "$HOME/.pide/state/pi/models-store.json" ]
}

@test "an existing auth.json is left alone" {
  echo '{"x":1}' > "$HOME/.pide/agent/auth.json"
  run "$ROOT/bin/pide"
  [ "$(cat "$HOME/.pide/agent/auth.json")" = '{"x":1}' ]
}

@test "pide keys list shows configured providers, stored or missing, never values" {
  echo "sk-secret" > "$TMP/keychain/pide.runpod"
  run "$ROOT/bin/pide" keys list
  [ "$status" -eq 0 ]
  [[ "$output" == *"runpod  stored"* ]]
  [[ "$output" == *"anthropic  missing"* ]]
  [[ "$output" != *"sk-secret"* ]]
  [ ! -f "$REC/argv" ]
}

@test "pide keys set needs a terminal and never takes the key as an argument" {
  run "$ROOT/bin/pide" keys set runpod < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"needs a terminal"* ]]
  [ ! -f "$TMP/keychain/pide.runpod" ]
}

@test "pide keys set rejects a provider that is not configured" {
  write_config runpod
  run "$ROOT/bin/pide" keys set openai
  [ "$status" -eq 1 ]
  [[ "$output" == *"not configured"* ]]
}

@test "pide keys rm deletes the item" {
  echo "sk-secret" > "$TMP/keychain/pide.runpod"
  run "$ROOT/bin/pide" keys rm runpod
  [ "$status" -eq 0 ]
  [[ "$output" == *"Removed pide.runpod"* ]]
  [ ! -f "$TMP/keychain/pide.runpod" ]
}

@test "pide keys rejects an unknown command" {
  run "$ROOT/bin/pide" keys frobnicate
  [ "$status" -eq 2 ]
}

@test "pide doctor fails and names R4 when srt is missing, without starting Pi" {
  rm "$HOME/.pide/toolchain/node_modules/.bin/srt"
  run "$ROOT/bin/pide" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  R4"* ]]
  [[ "$output" == *"FAIL  R1"* ]] # the fake toolchain is incomplete too
}

@test "pide doctor warns, but does not fail, on a missing key" {
  run "$ROOT/bin/pide" doctor
  [[ "$output" == *"WARN  key  pide.runpod missing"* ]]
}

@test "pide init python writes AGENTS.md and markdownlint config, without starting Pi" {
  run "$ROOT/bin/pide" init python
  [ "$status" -eq 0 ]
  grep -q 'uv run pytest' "$HOME/proj/AGENTS.md"
  [ -f "$HOME/proj/.markdownlint-cli2.jsonc" ]
  [ -d "$HOME/proj/.agents/memory" ]
  [ ! -f "$REC/argv" ]
}

@test "pide init typescript targets a given directory" {
  mkdir -p "$HOME/other"
  run "$ROOT/bin/pide" init typescript "$HOME/other"
  [ "$status" -eq 0 ]
  grep -q 'npx tsc --noEmit' "$HOME/other/AGENTS.md"
}

@test "pide init never overwrites an existing file" {
  echo mine > "$HOME/proj/AGENTS.md"
  run "$ROOT/bin/pide" init python
  [ "$status" -eq 1 ]
  [[ "$output" == *"not overwriting"* ]]
  [ "$(cat "$HOME/proj/AGENTS.md")" = mine ]
  [ ! -f "$HOME/proj/.markdownlint-cli2.jsonc" ]
}

@test "pide init rejects an unknown kind with usage" {
  run "$ROOT/bin/pide" init rust
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage: pide init"* ]]
}

@test "pide new-extension scaffolds source, test and manifest in the agent extensions dir" {
  run "$ROOT/bin/pide" new-extension my-guard
  [ "$status" -eq 0 ]
  d="$HOME/.pide/agent/extensions/my-guard"
  for f in package.json index.ts lib.ts lib.test.ts README.md; do [ -f "$d/$f" ]; done
  [ "$(jq -r '.pi.extensions[0]' "$d/package.json")" = ./index.ts ]
  [ "$(jq -r .name "$d/package.json")" = my-guard ]
  grep -q 'name: "my_guard"' "$d/index.ts"
  ! grep -rq '__NAME__\|__TOOL__' "$d"
  [ ! -f "$REC/argv" ]
}

@test "pide new-extension --dir creates the extension elsewhere" {
  run "$ROOT/bin/pide" new-extension demo --dir "$HOME/src"
  [ "$status" -eq 0 ]
  [ -f "$HOME/src/demo/index.ts" ]
}

@test "pide new-extension rejects invalid names" {
  for bad in My-Ext "a--b" "-x" "x-" "a/b" ""; do
    run "$ROOT/bin/pide" new-extension "$bad"
    [ "$status" -eq 2 ]
  done
}

@test "pide new-extension never overwrites" {
  mkdir -p "$HOME/.pide/agent/extensions/taken"
  echo mine > "$HOME/.pide/agent/extensions/taken/index.ts"
  run "$ROOT/bin/pide" new-extension taken
  [ "$status" -eq 1 ]
  [[ "$output" == *"not overwriting"* ]]
  [ "$(cat "$HOME/.pide/agent/extensions/taken/index.ts")" = mine ]
}

@test "pide --profile strict: only the model host, CI configs read-only, flag not passed to Pi" {
  write_config runpod
  run "$ROOT/bin/pide" --profile strict --print hi
  [ "$status" -eq 0 ]
  [ "$(jq -c '.network.allowedDomains' "$REC/settings.json")" = '["llm.example.com"]' ]
  jq -e '.filesystem.denyWrite | index("**/.github/**")' "$REC/settings.json"
  ! grep -qx -- '--profile' "$REC/argv"
  grep -qx -- '--print' "$REC/argv"
}

@test "pide --profile without a name is a usage error" {
  run "$ROOT/bin/pide" --profile
  [ "$status" -eq 2 ]
  [ ! -f "$REC/argv" ]
}

@test "pide --profile with an unknown name refuses to start" {
  run "$ROOT/bin/pide" --profile nope
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown profile: nope"* ]]
  [ ! -f "$REC/argv" ]
}

@test "pide doctor names every requirement R1-R9" {
  run "$ROOT/bin/pide" doctor
  for r in R1 R2 R3 R4 R5 R6 R7 R8 R9; do
    [[ "$output" == *" $r "* ]] || { echo "no line for $r"; return 1; }
  done
}

@test "pide doctor fails R7 when no skills are configured" {
  jq 'del(.skills)' "$HOME/.pide/agent/settings.json" > "$TMP/s.json" && mv "$TMP/s.json" "$HOME/.pide/agent/settings.json"
  run "$ROOT/bin/pide" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  R7"* ]]
}

@test "pide provider add/use/rm edits pide.json and validates it" {
  run "$ROOT/bin/pide" provider add qwen --url https://qwen.example.com/v1 --model Qwen/Q3
  [ "$status" -eq 0 ]
  run "$ROOT/bin/pide" provider use qwen
  [ "$status" -eq 0 ]
  [ "$(jq -r '.provider + " " + .model' "$HOME/.pide/pide.json")" = "qwen Qwen/Q3" ]
  run "$ROOT/bin/pide" provider rm qwen
  [ "$status" -eq 1 ]
  [[ "$output" == *"active provider"* ]]
  run "$ROOT/bin/pide" provider add bad --url 'https://*.example.com' --model m
  [ "$status" -ne 0 ]
  [ "$(jq -r '.providers | has("bad")' "$HOME/.pide/pide.json")" = false ]
}

@test "pide provider add anthropic needs no url; use takes a model id" {
  write_config runpod
  run "$ROOT/bin/pide" provider add anthropic
  [ "$status" -eq 0 ]
  run "$ROOT/bin/pide" provider use anthropic
  [ "$status" -eq 2 ]
  run "$ROOT/bin/pide" provider use anthropic claude-sonnet-5-5
  [ "$status" -eq 0 ]
  [ "$(jq -r '.providers.anthropic.url' "$HOME/.pide/pide.json")" = https://api.anthropic.com ]
}

@test "pide config shows the active provider and sets the profile" {
  run "$ROOT/bin/pide" config
  [ "$status" -eq 0 ]
  [[ "$output" == *"active:   runpod / test-model"* ]]
  run "$ROOT/bin/pide" config set profile strict
  [ "$status" -eq 0 ]
  [ "$(jq -r .profile "$HOME/.pide/pide.json")" = strict ]
  run "$ROOT/bin/pide" config set profile nope
  [ "$status" -eq 1 ]
  run "$ROOT/bin/pide" config set mask-keys off
  [ "$(jq -r .maskKeys "$HOME/.pide/pide.json")" = false ]
}

@test "provider add refuses to bind an existing Keychain key to a new host" {
  echo old-key > "$TMP/keychain/pide.qwen"
  run "$ROOT/bin/pide" provider add qwen --url https://qwen.example.com/v1 --model m
  [ "$status" -ne 0 ]
  [[ "$output" == *"not known to belong to https://qwen.example.com/v1"* ]]
  [ "$(jq -r '.providers.qwen // "none"' "$HOME/.pide/pide.json")" = none ]
}

@test "provider rm removes the provider's Keychain key too" {
  run "$ROOT/bin/pide" provider add qwen --url https://qwen.example.com/v1 --model m
  [ "$status" -eq 0 ]
  echo k > "$TMP/keychain/pide.qwen"
  run "$ROOT/bin/pide" provider rm qwen
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/keychain/pide.qwen" ]
}

@test "provider add removes the new key again when pide.json cannot be written" {
  chmod 0555 "$HOME/.pide"
  run "$ROOT/bin/pide" provider add qwen --url https://qwen.example.com/v1 --model m
  chmod 0755 "$HOME/.pide"
  [ "$status" -ne 0 ]
  [[ "$output" == *"could not write"* ]]
  [ ! -e "$TMP/keychain/pide.qwen" ]
}

@test "an unreadable Keychain counts as a key that must not be rebound" {
  printf '#!/bin/sh\nexit 51\n' > "$TMP/bin/security"
  run "$ROOT/bin/pide" provider add qwen --url https://qwen.example.com/v1 --model m
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot check the Keychain for pide.qwen"* ]]
}

@test "a pide.json url with user:password@ is rejected without printing it" {
  write_config runpod
  jq '.providers.runpod.url = "https://user:s3cr/et@llm.example.com/v1"' "$HOME/.pide/pide.json" > "$TMP/c" && mv "$TMP/c" "$HOME/.pide/pide.json"
  run "$ROOT/bin/pide" config show
  [ "$status" -ne 0 ]
  [[ "$output" == *"must not contain user:password@"* ]]
  [[ "$output" != *s3cr* ]]
}
