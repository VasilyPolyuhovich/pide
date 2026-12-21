#!/bin/bash
# Record the system state that install/uninstall may change, one item per
# line, sorted, so two snapshots can be compared with diff(1).
# Usage: tests/ci/snapshot.sh <output-file>
# Read-only: safe to run anywhere.
set -euo pipefail

out="${1:?usage: snapshot.sh <output-file>}"

{
  # Files, directories and links under HOME, relative to HOME.
  (cd "$HOME" && /usr/bin/find . -mindepth 1 \( -type f -o -type d -o -type l \) -print) |
    while IFS= read -r p; do
      rel="${p#./}"
      if [ -L "$HOME/$rel" ]; then
        echo "link $rel"
      elif [ -d "$HOME/$rel" ]; then
        echo "dir $rel"
      else
        echo "file $rel"
      fi
    done

  # Homebrew formulas (the installer may add some; uninstall must account for them).
  for brew in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$brew" ]; then
      "$brew" list --formula -1 2>/dev/null | sed 's/^/brew /'
      break
    fi
  done

  # Keychain items created by pide (service names only, never secrets).
  /usr/bin/security dump-keychain 2>/dev/null |
    sed -n 's/^ *"svce"<blob>="\(pide\.[^"]*\)".*/keychain \1/p' || true
} | LC_ALL=C sort -u > "$out"
