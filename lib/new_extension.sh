# shellcheck shell=bash
# pide new-extension <name> [--dir <parent>]: scaffold a Pi extension.
# Default parent is ~/.pide/agent/extensions, which Pi auto-discovers and the
# sandbox cannot write: extensions are added by the user, never by the agent.

pide_new_extension() {
  local name="" parent="$HOME/.pide/agent/extensions" share="$PIDE_SHARE"
  while [ $# -gt 0 ]; do
    case "$1" in
      --dir)
        [ $# -ge 2 ] || { echo "pide new-extension: --dir needs a path" >&2; return 2; }
        parent="$2"
        shift 2
        ;;
      -*)
        echo "usage: pide new-extension <name> [--dir <parent>]" >&2
        return 2
        ;;
      *)
        [ -z "$name" ] || { echo "usage: pide new-extension <name> [--dir <parent>]" >&2; return 2; }
        name="$1"
        shift
        ;;
    esac
  done
  if ! [[ "$name" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || [ "${#name}" -gt 64 ]; then
    echo "pide new-extension: name must be lowercase letters, digits and single hyphens (max 64): '$name'" >&2
    return 2
  fi
  local target="$parent/$name" tool f
  if [ -e "$target" ]; then
    echo "pide new-extension: $target exists; not overwriting" >&2
    return 1
  fi
  tool="${name//-/_}"
  mkdir -p "$target"
  for f in package.json index.ts lib.ts lib.test.ts README.md; do
    sed -e "s/__NAME__/$name/g" -e "s/__TOOL__/$tool/g" "$share/templates/extension/$f" > "$target/$f"
  done
  echo "pide new-extension: created $target"
  echo "  test:  (cd '$target' && ~/.pide/toolchain/bin/node --test)"
  echo "  load:  start pide (or /reload); the tool is '$tool'"
}
