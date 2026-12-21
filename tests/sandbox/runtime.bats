#!/usr/bin/env bats
# Runtime checks inside pide's sandbox (spikes S1, S7, S10). CI only, after
# tests/ci/install-skeleton.sh, via tests/ci/run.sh.
# shellcheck disable=SC2016  # single-quoted code is run by the inner python

bats_require_minimum_version 1.5.0

setup() {
  [ "${CI:-}" = "true" ] || { echo "runtime.bats: CI only" >&2; return 1; }
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WS="$HOME/work/rt-$BATS_TEST_NUMBER"
  mkdir -p "$WS" "$HOME/.pide/agent"
}

sb() {
  (cd "$WS" && "$ROOT/tests/sandbox/run-in-pide.sh" "$@")
}

@test "S7: logger from inside the sandbox reaches the unified log" {
  marker="pide-audit-test-$$-$RANDOM"
  run sb /usr/bin/logger -t pide-audit "$marker"
  [ "$status" -eq 0 ]
  sleep 2
  run /usr/bin/log show --last 2m --style compact --predicate "eventMessage CONTAINS \"$marker\""
  echo "$output"
  [[ "$output" == *"$marker"* ]]
}

@test "S10: a unix socket served outside the sandbox cannot be reached" {
  sock="$TMPDIR/pide-s10.sock"
  rm -f "$sock"
  /usr/bin/python3 -c '
import os, socket, sys
s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1)
s.settimeout(30)
try:
    c, _ = s.accept(); c.sendall(b"reached"); c.close()
except socket.timeout:
    pass
' "$sock" &
  server=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -S "$sock" ] && break; sleep 0.5; done
  [ -S "$sock" ]
  run sb /usr/bin/python3 -c '
import socket, sys
c = socket.socket(socket.AF_UNIX); c.connect(sys.argv[1]); print(c.recv(16).decode())
' "$sock"
  kill "$server" 2> /dev/null || true
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" != *reached* ]]
}

@test "S1: Pi TUI starts under a pty inside the sandbox and quits on /quit" {
  run bash -c "cd '$WS' && /usr/bin/expect '$ROOT/tests/sandbox/tui.exp' '$ROOT/bin/pide'"
  echo "$output" | tail -c 4000
  [ "$status" -eq 0 ]
}

@test "S1: Pi does not need to write the read-only agent dir" {
  run bash -c "cd '$WS' && /usr/bin/expect '$ROOT/tests/sandbox/tui.exp' '$ROOT/bin/pide'"
  [[ "$output" != *"Operation not permitted"* ]]
  [[ "$output" != *EPERM* ]]
  [[ "$output" != *EROFS* ]]
}

@test "S1: a sandboxed process cannot inject input into its terminal (TIOCSTI)" {
  # If TIOCSTI works, injected characters would be read by the user's shell
  # after pide exits, outside the sandbox.
  run /usr/bin/expect "$ROOT/tests/sandbox/tiocsti.exp" "$ROOT/tests/sandbox/run-in-pide.sh" \
    /usr/bin/python3 -c '
import fcntl, termios
try:
    fcntl.ioctl(0, termios.TIOCSTI, b"X")
    print("TIOCSTI-ALLOWED")
except OSError as e:
    print("TIOCSTI-DENIED", e)
'
  echo "$output"
  [[ "$output" == *TIOCSTI-DENIED* ]]
}

# Project trust: decided outside the sandbox with pide trust (DECISIONS 4.1).
# Observable through `pi list`, which shows project packages only when trusted.
@test "project packages load only after pide trust; -a trusts for one run" {
  PIDE="$HOME/.local/bin/pide"
  pkg="$HOME/.pide/toolchain/node_modules/@juicesharp/rpiv-todo"
  mkdir -p "$WS/.pi"
  printf '{"packages":["%s"]}\n' "$pkg" > "$WS/.pi/settings.json"
  cd "$WS"
  run "$PIDE" list
  echo "untrusted: $output"
  [[ "$output" != *"Project packages"* ]]
  run "$PIDE" list -a
  echo "with -a: $output"
  [[ "$output" == *"Project packages"* ]]
  run "$PIDE" trust --yes
  echo "$output"
  [ "$status" -eq 0 ]
  run "$PIDE" list
  echo "trusted: $output"
  [[ "$output" == *"Project packages"* ]]
  run "$PIDE" untrust
  [ "$status" -eq 0 ]
  run "$PIDE" list
  [[ "$output" != *"Project packages"* ]]
}

@test "npm works inside the sandbox when the user has a ~/.npmrc" {
  echo '//registry.npmjs.org/:_authToken=not-a-real-token' > "$HOME/.npmrc"
  run sb npm view prettier@3.10.3 version
  rm -f "$HOME/.npmrc"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"3.10.3"* ]]
}
