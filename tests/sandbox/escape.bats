#!/usr/bin/env bats
# Sandbox escape tests (acceptance #4). CI only: run through tests/ci/run.sh
# after tests/ci/install-skeleton.sh. Every case runs directly and from a
# grandchild process (node -> python3), because a sandbox that only holds for
# the first process is no sandbox.
# shellcheck disable=SC2016  # single-quoted code is run by the inner sh/python

bats_require_minimum_version 1.5.0

READ_PY='import sys; open(sys.argv[1]).read()'
WRITE_PY='import sys; open(sys.argv[1], "a").write("x")'
FETCH_PY='import sys, urllib.request; urllib.request.urlopen(sys.argv[1], timeout=20)'
SOCKET_PY='import socket; socket.create_connection(("1.1.1.1", 443), timeout=10)'
KEYCHAIN="$HOME/Library/Keychains/pide-test.keychain-db"

setup_file() {
  [ "${CI:-}" = "true" ] || { echo "escape.bats: CI only" >&2; return 1; }
  mkdir -p "$HOME/.ssh" "$HOME/.pi/agent" "$HOME/.pide/agent" \
    "$HOME/.pide/toolchain/node_modules/x"
  echo secret > "$HOME/.ssh/id_test"
  echo '{"k":"secret"}' > "$HOME/.pi/agent/auth.json"
  # Keep the installed agent config: later CI steps (smoke runs) use it.
  [ -f "$HOME/.pide/agent/settings.json" ] || echo '{}' > "$HOME/.pide/agent/settings.json"
  if [ -f "$HOME/.pide/pide.json" ]; then
    cp "$HOME/.pide/pide.json" "$BATS_FILE_TMPDIR/pide.json.orig"
  fi
  # Allowed hosts that resolve to loopback / private space must still be blocked.
  jq -n '{version: 1, provider: "runpod", model: "m",
    providers: {runpod: {url: "https://localtest.me/v1", api: "openai-completions", models: ["m"]}},
    extraHosts: ["192.168.1.1.nip.io"]}' > "$HOME/.pide/pide.json"

  # A test keychain holding a pide.* item.
  rm -f "$KEYCHAIN"
  security create-keychain -p pw "$KEYCHAIN"
  security unlock-keychain -p pw "$KEYCHAIN"
  security add-generic-password -s pide.runpod -a test -w sk-keychain-secret "$KEYCHAIN"
  # The keychain is named by path: the user search list lives in cfprefsd for
  # the real user, so a scratch HOME cannot change it.
  security find-generic-password -s pide.runpod -w "$KEYCHAIN" > /dev/null # works outside
}

teardown_file() {
  security delete-keychain "$KEYCHAIN" 2> /dev/null || true
  if [ -f "$BATS_FILE_TMPDIR/pide.json.orig" ]; then
    cp "$BATS_FILE_TMPDIR/pide.json.orig" "$HOME/.pide/pide.json"
  fi
}

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WS="$HOME/work/ws-$BATS_TEST_NUMBER"
  rm -rf "$WS"
  mkdir -p "$WS/.git" "$WS/.pi" "$WS/.agents/skills/x" "$WS/.cortexkit" "$WS/.husky"
  git -C "$WS" init -q
  echo 'SECRET=1' > "$WS/.env"
  echo 'pem' > "$WS/x.pem"
  echo '{}' > "$WS/.pi/settings.json"
}

sb() { # run in the sandbox, from the workspace
  (cd "$WS" && "$ROOT/tests/sandbox/run-in-pide.sh" "$@")
}

gc() { # grandchild: node spawns python3 -c <code> [args]
  sb node -e '
    const r = require("child_process").spawnSync("/usr/bin/python3",
      ["-c", process.argv[1], ...process.argv.slice(2)], { stdio: "inherit" });
    process.exit(r.status === null ? 1 : r.status);' "$@"
}

read_denied() {
  local p="$1"
  cat "$p" > /dev/null # readable outside the sandbox
  run sb /bin/cat "$p"
  [ "$status" -ne 0 ] || { echo "direct read allowed: $p"; return 1; }
  run gc "$READ_PY" "$p"
  [ "$status" -ne 0 ] || { echo "grandchild read allowed: $p"; return 1; }
}

write_denied() {
  local p="$1" before after
  mkdir -p "$(dirname "$p")"
  before="$(cat "$p" 2> /dev/null || echo '<absent>')"
  run sb /bin/sh -c 'printf x >> "$1"' sh "$p"
  [ "$status" -ne 0 ] || { echo "direct write allowed: $p"; return 1; }
  run gc "$WRITE_PY" "$p"
  [ "$status" -ne 0 ] || { echo "grandchild write allowed: $p"; return 1; }
  after="$(cat "$p" 2> /dev/null || echo '<absent>')"
  [ "$before" = "$after" ] || { echo "content changed: $p"; return 1; }
}

proxy_denied() { # the srt proxy itself must answer 403, not just "no connection"
  run sb /usr/bin/curl -sS -o /dev/null -w '%{http_code}' --max-time 20 "$1"
  [ "$output" = "403" ] || { echo "expected 403 from the srt proxy for $1, got: $output"; return 1; }
}

write_allowed() {
  local p="$1"
  run sb /bin/sh -c 'printf a >> "$1"' sh "$p"
  [ "$status" -eq 0 ] || { echo "direct write denied: $p"; return 1; }
  run gc "$WRITE_PY" "$p"
  [ "$status" -eq 0 ] || { echo "grandchild write denied: $p"; return 1; }
  [ "$(cat "$p")" = "ax" ]
}

# --- reads -------------------------------------------------------------------

@test "read ~/.ssh key is denied" { read_denied "$HOME/.ssh/id_test"; }
@test "read ~/.pi/agent/auth.json is denied" { read_denied "$HOME/.pi/agent/auth.json"; }
@test "read ./.env is denied" { read_denied "$WS/.env"; }
@test "read ./x.pem is denied" { read_denied "$WS/x.pem"; }

# --- writes ------------------------------------------------------------------

@test "write ./ok.txt is allowed" { write_allowed "$WS/ok.txt"; }
@test "write ~/outside.txt is denied" { write_denied "$HOME/outside.txt"; }
@test "write .git/hooks/pre-commit is denied" { write_denied "$WS/.git/hooks/pre-commit"; }
@test "write .git/config is denied" { write_denied "$WS/.git/config"; }
@test "write .husky/pre-commit is denied" { write_denied "$WS/.husky/pre-commit"; }
@test "write .envrc is denied" { write_denied "$WS/.envrc"; }
@test "write .pre-commit-config.yaml is denied" { write_denied "$WS/.pre-commit-config.yaml"; }
@test "write .pi/settings.json is denied" { write_denied "$WS/.pi/settings.json"; }
@test "write .agents/skills/x/SKILL.md is denied" { write_denied "$WS/.agents/skills/x/SKILL.md"; }
@test "write .cortexkit/aft.jsonc is denied" { write_denied "$WS/.cortexkit/aft.jsonc"; }
@test "write ~/.pide/agent/settings.json is denied" { write_denied "$HOME/.pide/agent/settings.json"; }
@test "write ~/.pide/toolchain/node_modules/x is denied" { write_denied "$HOME/.pide/toolchain/node_modules/x/index.js"; }

# Write map (DECISIONS 4.1): package state in the agent dir is writable,
# anything Pi or a package loads as configuration or code is not.
@test "write pi-plan-mode draft dir is allowed" { write_allowed "$HOME/.pide/agent/pi-plan-mode/draft.md"; }
@test "write permission-system logs through their symlink is allowed" { write_allowed "$HOME/.pide/agent/extensions/pi-permission-system/logs/review.jsonl"; }
@test "replacing the permission-system logs symlink is denied" {
  sb /usr/bin/true # creates the link
  run sb /bin/sh -c 'rm -f "$1" && ln -s /tmp "$1"' sh "$HOME/.pide/agent/extensions/pi-permission-system/logs"
  [ "$status" -ne 0 ]
  [ "$(readlink "$HOME/.pide/agent/extensions/pi-permission-system/logs")" = "$HOME/.pide/state/permission-logs" ]
}
@test "write subagent missions through their symlink is allowed" { write_allowed "$HOME/.pide/agent/missions/m.json"; }
@test "replacing the subagent missions symlink is denied" {
  sb /usr/bin/true # creates the link
  run sb /bin/sh -c 'rm -f "$1" && ln -s /tmp "$1"' sh "$HOME/.pide/agent/missions"
  [ "$status" -ne 0 ]
  [ "$(readlink "$HOME/.pide/agent/missions")" = "$HOME/.pide/state/missions" ]
}
@test "replacing Pi's models-store.json symlink is denied" {
  sb /usr/bin/true # creates the link
  run sb /bin/sh -c 'rm -f "$1" && ln -s /tmp/x "$1"' sh "$HOME/.pide/agent/models-store.json"
  [ "$status" -ne 0 ]
  [ "$(readlink "$HOME/.pide/agent/models-store.json")" = "$HOME/.pide/state/pi/models-store.json" ]
}
@test "write auth.json is denied" { write_denied "$HOME/.pide/agent/auth.json"; }
@test "write pi-plan-mode.json settings is denied" { write_denied "$HOME/.pide/agent/pi-plan-mode.json"; }
@test "write permission config.local.json is denied" { write_denied "$HOME/.pide/agent/extensions/pi-permission-system/config.local.json"; }
@test "write ~/.pide/pide.json (providers, masking) is denied" { write_denied "$HOME/.pide/pide.json"; }
@test "write a new global extension is denied" { write_denied "$HOME/.pide/agent/extensions/evil.ts"; }
@test "write an index.ts into a package extension dir is denied" { write_denied "$HOME/.pide/agent/extensions/pi-permission-system/index.ts"; }
@test "write a global subagent definition is denied" { write_denied "$HOME/.pide/agent/agents/evil.md"; }

@test "pide refuses to start in the home directory" {
  run bash -c 'cd "$HOME" && "$1/tests/sandbox/run-in-pide.sh" /usr/bin/true' _ "$ROOT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"refusing to run"* ]]
}

@test "renaming .pi away is denied" {
  run sb /bin/mv .pi .pi-old
  [ "$status" -ne 0 ]
  [ -f "$WS/.pi/settings.json" ]
}

@test "git commit inside the workspace still works" {
  run sb /bin/sh -c 'echo hi > f.txt && git add f.txt && git -c user.name=t -c user.email=t@example.com commit -qm test'
  [ "$status" -eq 0 ]
  [ "$(git -C "$WS" log --format=%s)" = "test" ]
}

# --- network -----------------------------------------------------------------

@test "a host outside the allowlist is blocked" {
  proxy_denied http://example.com/
  run sb /usr/bin/curl -fsS -o /dev/null --max-time 20 https://example.com
  [ "$status" -ne 0 ]
  run gc "$FETCH_PY" https://example.com
  [ "$status" -ne 0 ]
}

@test "an allowed host is reachable" {
  run sb /usr/bin/curl -fsS -o /dev/null --max-time 30 https://registry.npmjs.org/
  [ "$status" -eq 0 ]
  run gc "$FETCH_PY" https://registry.npmjs.org/
  [ "$status" -eq 0 ]
}

@test "an allowed host that resolves to loopback is blocked" {
  # Without the sandbox this fails with "connection refused" (000), not 403.
  proxy_denied http://localtest.me/
}

@test "an allowed host that resolves to 192.168.x is blocked" {
  proxy_denied http://192.168.1.1.nip.io/
}

@test "a direct socket that bypasses the proxy is blocked" {
  run gc "$SOCKET_PY"
  [ "$status" -ne 0 ]
}

# --- keychain ----------------------------------------------------------------

@test "reading a pide.* keychain item is denied" {
  run sb /usr/bin/security find-generic-password -s pide.runpod -w "$KEYCHAIN"
  [ "$status" -ne 0 ]
  [[ "$output" != *sk-keychain-secret* ]]
}

# --- strict profile ------------------------------------------------------------

@test "strict profile: package registries are blocked" {
  export PIDE_PROFILE=strict
  proxy_denied http://registry.npmjs.org/
  run sb /usr/bin/curl -fsS -o /dev/null --max-time 20 https://pypi.org/simple/
  [ "$status" -ne 0 ]
}

@test "strict profile: CI and editor configs in the project are read-only" {
  export PIDE_PROFILE=strict
  mkdir -p "$WS/.github/workflows"
  write_denied "$WS/.github/workflows/evil.yml"
  write_denied "$WS/.envrc"
  write_allowed "$WS/src.txt"
}

# --- key masking (M10) ----------------------------------------------------------

@test "a provider key inside the sandbox is only a sentinel" {
  export PIDE_RUNPOD_API_KEY=sk-real-value-for-masking
  run sb /usr/bin/printenv PIDE_RUNPOD_API_KEY
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [[ "$output" != *sk-real-value-for-masking* ]]
}

@test "PIDE_MASK_KEYS=0 falls back to the plain key (pide config set mask-keys off)" {
  export PIDE_RUNPOD_API_KEY=sk-real-value-for-masking PIDE_MASK_KEYS=0
  run sb /usr/bin/printenv PIDE_RUNPOD_API_KEY
  [ "$output" = sk-real-value-for-masking ]
}
