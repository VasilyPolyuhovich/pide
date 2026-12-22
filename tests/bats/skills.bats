#!/usr/bin/env bats
# Curated skills follow the Agent Skills rules Pi enforces (docs/skills.md):
# name lowercase-hyphenated, <= 64 chars, matching the directory;
# description present, <= 1024 chars.

@test "every curated skill has valid frontmatter" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  n=0
  for f in "$ROOT"/skills/*/SKILL.md; do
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
  done
  [ "$n" -ge 6 ]
}
