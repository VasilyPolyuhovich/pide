#!/bin/bash
# pide trust / untrust: record Pi project-trust decisions from outside the
# sandbox. Inside, the agent dir is read-only, so neither Pi's own trust
# prompt nor the agent can change trust (DECISIONS 4.1, C1).
#
#   pide trust [--yes] [dir]   show what the project would load, ask, save "trusted"
#   pide untrust [dir]         save "not trusted"
#   pide trust --list          show saved decisions
#
# Needs pide_prepare's variables: PI, and PI_CODING_AGENT_DIR exported.

_trust_node() {
  "$HOME/.pide/toolchain/bin/node" "$PIDE_SHARE/lib/trust.mjs" \
    "$HOME/.pide/toolchain/node_modules/@earendil-works/pi-coding-agent" "$@"
}

# Print the project files that trust would let Pi load.
_trust_show() {
  local dir="$1" found=0 p
  for p in .pi .agents/skills AGENTS.md; do
    [ -e "$dir/$p" ] || continue
    found=1
    find "$dir/$p" -maxdepth 3 -type f 2> /dev/null | sed "s#^$dir/#  #" | head -40
  done
  if [ -f "$dir/.pi/settings.json" ]; then
    local pkgs
    pkgs="$(jq -r '(.packages // [])[] | if type == "string" then . else (.source // tostring) end' "$dir/.pi/settings.json" 2> /dev/null || true)"
    if [ -n "$pkgs" ]; then
      echo "Packages in .pi/settings.json (they run code inside Pi):"
      printf '%s\n' "$pkgs" | sed 's/^/  /'
    fi
  fi
  [ "$found" -eq 1 ] || echo "  (no .pi or .agents/skills here: trust changes nothing yet)"
}

# y/n prompt on stdin; Enter, EOF or no terminal mean "no".
_trust_confirm() {
  local answer
  [ -t 0 ] || return 1
  while :; do
    printf '%s [y/N] ' "$1" >&2
    IFS= read -r answer || return 1
    case "$answer" in
      y | Y | yes | YES) return 0 ;;
      n | N | no | NO | "") return 1 ;;
      *) echo "Please answer y or n." >&2 ;;
    esac
  done
}

pide_trust() {
  local cmd="$1" yes=0 dir="" arg
  shift
  for arg in "$@"; do
    case "$arg" in
      --yes) yes=1 ;;
      --list)
        local f="$PI_CODING_AGENT_DIR/trust.json"
        if [ -s "$f" ]; then
          jq -r 'to_entries[] | "\(if .value then "trusted  " else "untrusted" end)  \(.key)"' "$f"
        else
          echo "No saved trust decisions."
        fi
        return 0
        ;;
      -h | --help)
        echo "usage: pide trust [--yes] [dir] | pide untrust [dir] | pide trust --list"
        return 0
        ;;
      -*) _pide_err "unknown option: $arg"; return 2 ;;
      *)
        [ -z "$dir" ] || { _pide_err "only one directory"; return 2; }
        dir="$arg"
        ;;
    esac
  done
  dir="$(cd "${dir:-.}" 2> /dev/null && pwd -P)" || { _pide_err "no such directory: ${dir:-.}"; return 1; }

  if [ "$cmd" = untrust ]; then
    _trust_node set "$dir" false || return 1
    echo "Not trusted: $dir"
    return 0
  fi

  echo "Trusting $dir lets Pi load these project files in every pide session there:"
  _trust_show "$dir"
  if [ "$yes" -eq 0 ] && ! _trust_confirm "Trust $dir?"; then
    echo "Not changed."
    return 1
  fi
  _trust_node set "$dir" true || return 1
  echo "Trusted: $dir (undo: pide untrust $dir)"
}
