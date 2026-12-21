#!/usr/bin/env bats
# shellcheck disable=SC2016  # single-quoted $VARS are expanded by the inner shell on purpose
# Tests for the CI harness. Safe on a developer Mac: nothing is installed,
# every test uses a throwaway RUNNER_TEMP.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMP"
}

@test "run.sh refuses to run outside CI" {
  run env -u CI RUNNER_TEMP="$TMP" "$ROOT/tests/ci/run.sh" true
  [ "$status" -eq 2 ]
  [[ "$output" == *"only runs in CI"* ]]
}

@test "run.sh refuses without RUNNER_TEMP" {
  run env -u RUNNER_TEMP CI=true "$ROOT/tests/ci/run.sh" true
  [ "$status" -eq 2 ]
  [[ "$output" == *"RUNNER_TEMP"* ]]
}

@test "run.sh uses a scratch HOME under RUNNER_TEMP" {
  run env CI=true RUNNER_TEMP="$TMP" "$ROOT/tests/ci/run.sh" /bin/sh -c 'echo "$HOME"'
  [ "$status" -eq 0 ]
  [ "$output" = "$TMP/home" ]
  [ -d "$TMP/home" ]
}

@test "run.sh uses a minimal PATH without Homebrew" {
  run env CI=true RUNNER_TEMP="$TMP" "$ROOT/tests/ci/run.sh" /bin/sh -c 'echo "$PATH"'
  [ "$status" -eq 0 ]
  [ "$output" = "/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "run.sh passes the exit code through" {
  run env CI=true RUNNER_TEMP="$TMP" "$ROOT/tests/ci/run.sh" /bin/sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "snapshot.sh lists HOME files, relative and sorted" {
  mkdir -p "$TMP/h/b" && touch "$TMP/h/b/y" "$TMP/h/a"
  run env HOME="$TMP/h" "$ROOT/tests/ci/snapshot.sh" "$TMP/snap.txt"
  [ "$status" -eq 0 ]
  grep -qx 'file a' "$TMP/snap.txt"
  grep -qx 'file b/y' "$TMP/snap.txt"
  [ "$(grep '^file ' "$TMP/snap.txt")" = "$(grep '^file ' "$TMP/snap.txt" | LC_ALL=C sort)" ]
}

@test "snapshot.sh output is identical for an unchanged HOME" {
  mkdir -p "$TMP/h" && touch "$TMP/h/a"
  HOME="$TMP/h" "$ROOT/tests/ci/snapshot.sh" "$TMP/1.txt"
  HOME="$TMP/h" "$ROOT/tests/ci/snapshot.sh" "$TMP/2.txt"
  diff "$TMP/1.txt" "$TMP/2.txt"
}
