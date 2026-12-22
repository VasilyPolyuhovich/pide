#!/usr/bin/env bats
# shellcheck disable=SC2088  # literal "~" paths are srt policy strings, not shell paths
# Unit tests for lib/sandbox.sh: rendering the srt settings from the base
# policy (config/sandbox/base.json) and a profile (config/profiles/*.json).
# The expected paths below are DECISIONS.md §4.1-4.2, written out on purpose:
# a change to the policy must change this file too.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=lib/sandbox.sh
  . "$ROOT/lib/sandbox.sh"
  BASE="$ROOT/config/sandbox/base.json"
  DEFAULT="$ROOT/config/profiles/default.json"
  TMP="$(mktemp -d)"
  export TMPDIR="$TMP/tmpdir/"
  mkdir -p "$TMPDIR"
}

teardown() {
  rm -rf "$TMP"
}

render_default() {
  sandbox_render "$BASE" "$DEFAULT" "llm.example.com" > "$TMP/out.json"
}

has() { # has <jq-array-path> <value>
  jq -e --arg v "$2" "$1 | index(\$v) != null" "$TMP/out.json" > /dev/null
}

@test "every read-deny path from DECISIONS 4.1 is denied" {
  render_default
  for p in '~/.ssh' '~/Library/Keychains' '~/.aws' '~/.config/gcloud' '~/.azure' \
           '~/.kube' '~/.docker' '~/.netrc' '~/.npmrc' '~/.pypirc' \
           '~/.git-credentials' '~/.config/gh' '~/.pi' \
           '**/.env*' '**/*.pem' '**/*.key'; do
    has '.filesystem.denyRead' "$p" || { echo "missing denyRead $p"; return 1; }
  done
}

@test "agent-config paths are write-denied, as dirs and as contents" {
  render_default
  for d in .pi .agents/skills .cortexkit .vscode; do
    has '.filesystem.denyWrite' "**/$d" || { echo "missing denyWrite **/$d"; return 1; }
    has '.filesystem.denyWrite' "**/$d/**" || { echo "missing denyWrite **/$d/**"; return 1; }
  done
}

@test "paths that run code on the host automatically are write-denied" {
  render_default
  # git hooks (also srt mandatory denies, kept explicit), hooksPath dirs,
  # direnv and commit-time hook runners
  # (submodules and worktrees included: hooks/config at any depth in .git)
  for p in '**/.git/hooks' '**/.git/hooks/**' '**/.git/config' \
           '**/.git/**/hooks' '**/.git/**/hooks/**' '**/.git/**/config' '**/.git/**/config.worktree' \
           '**/.husky' '**/.husky/**' '**/.githooks' '**/.githooks/**' '**/.envrc' \
           '**/.pre-commit-config.*' '**/lefthook.*' '**/lefthook-local.*' \
           '**/.lefthook.*' '**/.lefthook-local.*' '**/.config/lefthook*'; do
    has '.filesystem.denyWrite' "$p" || { echo "missing denyWrite $p"; return 1; }
  done
}

@test "read-only pide paths and login-time code dirs are write-denied" {
  render_default
  for p in '~/.pide/toolchain' '~/.pide/share' '~/.pide/config' '~/.config/cortexkit/aft.jsonc' \
    '~/Library/LaunchAgents' '~/.local/bin'; do
    has '.filesystem.denyWrite' "$p" || { echo "missing denyWrite $p"; return 1; }
  done
}

@test "the agent dir is not writable, except package state from the write map" {
  # Pi takes trust.json.lock (a directory) even to read trust decisions;
  # pi-plan-mode keeps drafts in the agent dir. (permission-system logs are a
  # symlink into ~/.pide/state, so extensions/** stays denied.)
  render_default
  run jq -r '.filesystem.allowWrite[] | select(startswith("~/.pide/agent"))' "$TMP/out.json"
  [ "$output" = "$(printf '%s\n' '~/.pide/agent/trust.json.lock' '~/.pide/agent/settings.json.lock' '~/.pide/agent/auth.json.lock' '~/.pide/agent/pi-plan-mode')" ]
  # Defense in depth: policy files are denied explicitly as well, so a later,
  # broader allowWrite cannot expose them.
  for p in settings.json models.json model-hosts providers trust.json auth.json models-store.json pi-plan-mode.json plan-mode.json \
    extensions 'extensions/**' skills prompts themes agents; do
    has '.filesystem.denyWrite' "~/.pide/agent/$p" || { echo "missing denyWrite ~/.pide/agent/$p"; return 1; }
  done
}

@test "write is allowed only for the workspace, TMPDIR and pide state/cache" {
  render_default
  expected="$(printf '%s\n' . "$TMP/tmpdir" \
    '~/.pide/state/sessions' '~/.pide/state/memory' '~/.pide/state/audit' '~/.pide/state/aft' \
    '~/.pide/cache/npm' '~/.pide/cache/uv' '~/.pide/cache/python' '~/.pide/cache/aft' '~/.pide/worktrees' \
    '~/.pide/agent/trust.json.lock' '~/.pide/agent/pi-plan-mode' \
    '~/.pide/state/permission-logs' '~/.pide/state/pi' '~/.pide/state/missions' \
    '~/.pide/agent/settings.json.lock' '~/.pide/agent/auth.json.lock' | LC_ALL=C sort)"
  actual="$(jq -r '.filesystem.allowWrite[]' "$TMP/out.json" | LC_ALL=C sort)"
  [ "$actual" = "$expected" ]
}

@test "default network: registries plus the exact model host" {
  render_default
  actual="$(jq -r '.network.allowedDomains[]' "$TMP/out.json" | LC_ALL=C sort)"
  expected="$(printf '%s\n' files.pythonhosted.org llm.example.com pypi.org registry.npmjs.org | LC_ALL=C sort)"
  [ "$actual" = "$expected" ]
}

@test "private and CGNAT ranges are denied as resolved addresses" {
  render_default
  for r in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 fc00::/7; do
    has '.network.deniedResolvedAddresses' "$r" || { echo "missing $r"; return 1; }
  done
}

@test "output has only srt top-level keys" {
  render_default
  [ "$(jq -r 'keys | join(",")' "$TMP/out.json")" = "allowPty,filesystem,network" ]
  SANDBOX_KEYS='[{"name": "PIDE_RUNPOD_API_KEY", "hosts": ["llm.example.com"]}]' render_default
  [ "$(jq -r 'keys | join(",")' "$TMP/out.json")" = "allowPty,credentials,filesystem,network" ]
}

@test "pty access is on: Pi's TUI needs raw mode on its terminal" {
  render_default
  [ "$(jq -r '.allowPty' "$TMP/out.json")" = "true" ]
}

@test "a wildcard model host is rejected" {
  run sandbox_render "$BASE" "$DEFAULT" "*.proxy.runpod.net"
  [ "$status" -ne 0 ]
  [[ "$output" == *"exact host"* ]]
}

@test "a model host with a scheme or path is rejected" {
  run sandbox_render "$BASE" "$DEFAULT" "https://llm.example.com/v1"
  [ "$status" -ne 0 ]
}

@test "a profile cannot add filesystem rules" {
  echo '{"network":"default","filesystem":{"allowWrite":["~"]}}' > "$TMP/evil.json"
  run sandbox_render "$BASE" "$TMP/evil.json" "llm.example.com"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown profile key"* ]]
}

@test "a profile cannot pick an unknown network mode" {
  echo '{"network":"open"}' > "$TMP/evil.json"
  run sandbox_render "$BASE" "$TMP/evil.json" "llm.example.com"
  [ "$status" -ne 0 ]
}

@test "network mode model: only the model host" {
  echo '{"network":"model"}' > "$TMP/p.json"
  sandbox_render "$BASE" "$TMP/p.json" "llm.example.com" > "$TMP/out.json"
  [ "$(jq -c '.network.allowedDomains' "$TMP/out.json")" = '["llm.example.com"]' ]
}

@test "network mode none: no domains, even with a model host" {
  echo '{"network":"none"}' > "$TMP/p.json"
  sandbox_render "$BASE" "$TMP/p.json" "llm.example.com" > "$TMP/out.json"
  [ "$(jq -c '.network.allowedDomains' "$TMP/out.json")" = '[]' ]
}

@test "a profile can add read and write denies" {
  echo '{"network":"default","extraDenyRead":["~/Documents"],"extraDenyWrite":["./vendor"]}' > "$TMP/p.json"
  sandbox_render "$BASE" "$TMP/p.json" "llm.example.com" > "$TMP/out.json"
  has '.filesystem.denyRead' '~/Documents'
  has '.filesystem.denyWrite' './vendor'
  has '.filesystem.denyRead' '~/.ssh'
}

@test "every shipped profile renders" {
  for f in "$ROOT"/config/profiles/*.json; do
    run sandbox_render "$ROOT/config/sandbox/base.json" "$f" llm.example.com
    [ "$status" -eq 0 ] || { echo "$f: $output"; return 1; }
  done
}

@test "each key is masked only at its own host; registries and other hosts are not terminated" {
  export SANDBOX_KEYS='[{"name": "PIDE_RUNPOD_API_KEY", "hosts": ["llm.example.com"]}, {"name": "PIDE_ANTHROPIC_API_KEY", "hosts": ["api.anthropic.com"]}]'
  run sandbox_render "$ROOT/config/sandbox/base.json" "$ROOT/config/profiles/default.json" llm.example.com:8000 api.anthropic.com plain.example.com
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.credentials.envVars[] | .name]' <<< "$output")" = '["PIDE_RUNPOD_API_KEY","PIDE_ANTHROPIC_API_KEY"]' ]
  [ "$(jq -c '[.credentials.envVars[] | .mode] | unique' <<< "$output")" = '["mask"]' ]
  [ "$(jq -c '.credentials.envVars[1].injectHosts' <<< "$output")" = '["api.anthropic.com"]' ]
  [ "$(jq -c '.network.tlsTerminate.excludeDomains' <<< "$output")" = '["files.pythonhosted.org","plain.example.com","pypi.org","registry.npmjs.org"]' ]
  [ "$(jq -c '.credentials.allowPlaintextInject // false' <<< "$output")" = false ]
}

@test "PIDE_MASK_KEYS=0 renders plain env injection, no TLS termination" {
  export SANDBOX_KEYS='[{"name": "PIDE_RUNPOD_API_KEY", "hosts": ["llm.example.com"]}]'
  PIDE_MASK_KEYS=0 run sandbox_render "$ROOT/config/sandbox/base.json" "$ROOT/config/profiles/default.json" llm.example.com
  [ "$status" -eq 0 ]
  [ "$(jq -c 'has("credentials"), (.network | has("tlsTerminate"))' <<< "$output" | tr -d '\n')" = falsefalse ]
}

@test "no model host: nothing to mask, no TLS termination" {
  run sandbox_render "$ROOT/config/sandbox/base.json" "$ROOT/config/profiles/default.json"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'has("credentials")' <<< "$output")" = false ]
}
