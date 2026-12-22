# shellcheck shell=bash
# pide init python|typescript [dir]: add agent instructions to a project.
# Runs outside the sandbox (the agent cannot write AGENTS.md templates for
# itself); never overwrites an existing file.

pide_init() {
  local kind="${1:-}" dir="${2:-.}" share="$PIDE_SHARE" f
  case "$kind" in
    python | typescript) ;;
    *)
      echo "usage: pide init python|typescript [dir]" >&2
      return 2
      ;;
  esac
  [ -d "$dir" ] || { echo "pide init: no such directory: $dir" >&2; return 1; }
  for f in AGENTS.md .markdownlint-cli2.jsonc; do
    if [ -e "$dir/$f" ]; then
      echo "pide init: $dir/$f exists; not overwriting anything" >&2
      return 1
    fi
  done
  cp "$share/templates/AGENTS.$kind.md" "$dir/AGENTS.md"
  cp "$share/templates/markdownlint-cli2.jsonc" "$dir/.markdownlint-cli2.jsonc"
  mkdir -p "$dir/.agents/memory"
  echo "pide init: wrote $dir/AGENTS.md and $dir/.markdownlint-cli2.jsonc ($kind)"
  echo "  project memory will live in $dir/.agents/memory (commit it with the code)"
}
