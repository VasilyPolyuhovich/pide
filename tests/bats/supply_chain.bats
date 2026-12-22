#!/usr/bin/env bats
# scripts/check-pins.sh and scripts/check-reviews.sh on copies of the
# toolchain files, so the real ones are never changed.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  W="$(mktemp -d)"
  mkdir -p "$W/scripts" "$W/toolchain" "$W/security"
  cp "$ROOT"/scripts/check-*.sh "$W/scripts/"
  cp "$ROOT"/toolchain/{package.json,package-lock.json,mise.toml} "$W/toolchain/"
  cp "$ROOT/security/package-reviews.json" "$W/security/"
}

teardown() { rm -rf "$W"; }

edit_json() { jq "$2" "$1" > "$1.new" && mv "$1.new" "$1"; }

@test "the repo's pins and reviews pass" {
  run "$W/scripts/check-pins.sh"
  [ "$status" -eq 0 ]
  run "$W/scripts/check-reviews.sh"
  [ "$status" -eq 0 ]
}

@test "a caret range fails check-pins" {
  edit_json "$W/toolchain/package.json" '.dependencies.prettier = "^3.10.3"'
  run "$W/scripts/check-pins.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"prettier@^3.10.3"* ]]
}

@test "an unpinned mise tool fails check-pins" {
  sed -i '' 's/^uv = .*/uv = "latest"/' "$W/toolchain/mise.toml"
  run "$W/scripts/check-pins.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"uv = latest"* ]]
}

@test "a missing review entry fails check-reviews" {
  edit_json "$W/security/package-reviews.json" 'del(.npm.prettier)'
  run "$W/scripts/check-reviews.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"prettier@3.10.3 is locked but reviewed version is none"* ]]
}

@test "a version bump without a review fails check-reviews" {
  edit_json "$W/toolchain/package-lock.json" '.packages["node_modules/prettier"].version = "3.10.4"'
  run "$W/scripts/check-reviews.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"prettier@3.10.4"* ]]
}

@test "a changed tarball integrity fails check-reviews" {
  edit_json "$W/toolchain/package-lock.json" '.packages["node_modules/prettier"].integrity = "sha512-other"'
  run "$W/scripts/check-reviews.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"integrity differs"* ]]
}
