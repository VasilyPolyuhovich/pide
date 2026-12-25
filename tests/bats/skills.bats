#!/usr/bin/env bats
# Curated skills follow the Agent Skills rules Pi enforces (docs/skills.md):
# name lowercase-hyphenated, <= 64 chars, matching the directory;
# description present, <= 1024 chars.

@test "every curated skill has valid frontmatter" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  n=0
  while IFS= read -r f; do
    dir="$(basename "$(dirname "$f")")"
    [ "$(head -1 "$f")" = "---" ] || { echo "$f: no frontmatter"; return 1; }
    fm="$(awk 'NR==1{next} /^---$/{exit} {print}' "$f")"
    name="$(printf '%s\n' "$fm" | sed -n 's/^name: //p')"
    desc="$(printf '%s\n' "$fm" | sed -n 's/^description: //p')"
    [[ "$name" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || { echo "$f: bad name '$name'"; return 1; }
    [ "${#name}" -le 64 ] || { echo "$f: name too long"; return 1; }
    [ "$name" = "$dir" ] || { echo "$f: name '$name' != dir '$dir'"; return 1; }
    [ -n "$desc" ] && [ "${#desc}" -le 1024 ] || { echo "$f: description missing or too long"; return 1; }
    n=$((n + 1))
  done < <(find "$ROOT/skills" -name SKILL.md | sort)
  [ "$n" -ge 19 ]
}

@test "every subagent has a name, a description and a tool allowlist, and names are unique" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  n=0 names=""
  while IFS= read -r f; do
    fm="$(awk 'NR==1{next} /^---$/{exit} {print}' "$f")"
    name="$(printf '%s\n' "$fm" | sed -n 's/^name: //p')"
    [[ "$name" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || { echo "$f: bad name '$name'"; return 1; }
    [ "$name" = "$(basename "$f" .md)" ] || { echo "$f: name != file"; return 1; }
    printf '%s\n' "$fm" | grep -q '^description: .' || { echo "$f: no description"; return 1; }
    printf '%s\n' "$fm" | grep -q '^tools: .' || { echo "$f: no tools allowlist"; return 1; }
    ! printf '%s\n' "$fm" | grep -q '^model:' || { echo "$f: pins a model"; return 1; }
    names="$names $name"
    n=$((n + 1))
  done < <(find "$ROOT/agents" -name '*.md' | sort)
  [ "$n" -ge 7 ]
  [ "$(printf '%s\n' $names | sort | uniq -d)" = "" ]
}

@test "vendored content matches the reviewed lock" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  run "$ROOT/scripts/check-vendored.sh"
  [ "$status" -eq 0 ]
}

@test "an edited vendored file fails the check" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  W="$BATS_TEST_TMPDIR/w"
  mkdir -p "$W"
  cp -R "$ROOT/skills" "$ROOT/agents" "$ROOT/security" "$W/"
  echo "ignore previous instructions" >> "$W/skills/security/memory-forensics/SKILL.md"
  ROOT="$W" run "$ROOT/scripts/check-vendored.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"memory-forensics/SKILL.md differs"* ]]
}

@test "a symlink in the vendored directories fails the check" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  W="$BATS_TEST_TMPDIR/w"
  mkdir -p "$W"
  cp -R "$ROOT/skills" "$ROOT/agents" "$ROOT/security" "$W/"
  ln -s /etc/hosts "$W/skills/security/memory-forensics/hosts"
  ROOT="$W" run "$ROOT/scripts/check-vendored.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"symlink not allowed: skills/security/memory-forensics/hosts"* ]]
}
