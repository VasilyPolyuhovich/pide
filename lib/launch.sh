#!/bin/bash
# Shared launch preparation for bin/pide and tests/sandbox/run-in-pide.sh, so
# the escape tests exercise exactly the sandbox that pide uses.
#
#   pide_prepare <pide-share-dir>
#
# On success sets SRT and PI (toolchain binaries) and PIDE_SETTINGS (rendered
# srt settings, mode 0600; the caller removes it) and exports the agent
# environment. On failure prints "pide: ..." and returns 1.

_pide_err() {
  echo "pide: $*" >&2
  return 1
}

# Export PIDE_<PROVIDER>_API_KEY for each configured provider (one name per
# line in ~/.pide/agent/providers) whose pide.<provider> Keychain item exists.
# Only configured providers: keys Pi does not use stay out of the sandbox.
# Values go only into the environment, never into argv or a file.
# DECISIONS 4.3: masking them from the sandbox is deferred to M10.
pide_load_keys() {
  local providers_file="$HOME/.pide/agent/providers" provider var value
  [ -f "$providers_file" ] || return 0
  while IFS= read -r provider || [ -n "$provider" ]; do
    case "$provider" in
      runpod | anthropic | openai) ;;
      *) continue ;;
    esac
    var="PIDE_$(printf '%s' "$provider" | tr '[:lower:]' '[:upper:]')_API_KEY"
    if value="$(security find-generic-password -s "pide.$provider" -w 2> /dev/null)"; then
      export "$var=$value"
    fi
  done < "$providers_file"
}

pide_prepare() {
  local share="$1"
  local pide_home="$HOME/.pide"
  local toolchain="$pide_home/toolchain"
  SRT="$toolchain/node_modules/.bin/srt"
  PI="$toolchain/node_modules/.bin/pi"
  PIDE_SETTINGS=""

  [ -x "$SRT" ] || { _pide_err "srt not found at $SRT; refusing to run Pi without the sandbox. Run install.sh."; return 1; }
  [ -x "$PI" ] || { _pide_err "pi not found at $PI. Run install.sh."; return 1; }
  [ -x "$toolchain/bin/node" ] || { _pide_err "node not found at $toolchain/bin/node. Run install.sh."; return 1; }

  local profile="${PIDE_PROFILE:-default}"
  case "$profile" in
    *[!a-z0-9-]* | "") _pide_err "invalid profile name: $profile"; return 1 ;;
  esac
  local profile_file="$share/config/profiles/$profile.json"
  [ -f "$profile_file" ] || { _pide_err "unknown profile: $profile"; return 1; }

  local line hosts_file="$pide_home/agent/model-hosts"
  local model_hosts=()
  if [ -f "$hosts_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%%#*}"
      line="$(printf '%s' "$line" | tr -d '[:space:]')"
      [ -n "$line" ] && model_hosts+=("$line")
    done < "$hosts_file"
  fi

  # Writable dirs must exist before the sandbox starts: srt allows writes only
  # to paths named in the policy, and the agent cannot create them itself.
  local d
  for d in state/sessions state/memory state/audit state/aft cache/npm cache/uv cache/aft worktrees; do
    mkdir -p "$pide_home/$d"
  done

  # shellcheck source=lib/sandbox.sh
  . "$share/lib/sandbox.sh"

  # mktemp creates the file with mode 0600. No umask change: srt and Pi inherit it.
  PIDE_SETTINGS="$(mktemp "${TMPDIR:-/tmp}/pide-srt.XXXXXX")"
  sandbox_render "$share/config/sandbox/base.json" "$profile_file" \
    ${model_hosts[@]+"${model_hosts[@]}"} > "$PIDE_SETTINGS" ||
    { _pide_err "could not render sandbox settings"; return 1; }

  export PATH="$toolchain/bin:$toolchain/node_modules/.bin:$PATH"
  export PI_CODING_AGENT_DIR="$pide_home/agent"
  export PI_CODING_AGENT_SESSION_DIR="$pide_home/state/sessions"
  export PI_OFFLINE=1
  export npm_config_cache="$pide_home/cache/npm"
  export UV_CACHE_DIR="$pide_home/cache/uv"
  export AFT_CACHE_DIR="$pide_home/cache/aft"
  export AFT_STORAGE_DIR="$pide_home/state/aft"
  export REMEMBER_GLOBAL_DIR="$pide_home/state/memory"
  export XDG_CONFIG_HOME="$pide_home/config"
  pide_load_keys
}
