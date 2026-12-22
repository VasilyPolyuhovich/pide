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
# Masked inside the sandbox by srt (lib/sandbox.sh, DECISIONS 4.3).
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

# Refuse to start where the workspace write grant (".") would cover the
# user's home, pide's own files or places that run code at login: from $HOME
# or an ancestor of it, the agent could write ~/Library/LaunchAgents or
# replace ~/.local/bin/pide; from ~/.pide, its own configuration.
pide_check_cwd() {
  local cwd home
  cwd="$(pwd -P)"
  home="$(cd "$HOME" && pwd -P)"
  case "$home/" in
    "$cwd"/* | "$cwd/") _pide_err "refusing to run in $cwd: the agent could write your whole home directory. cd into a project first."; return 1 ;;
  esac
  case "$cwd/" in
    "$home"/.pide/* | "$home"/Library/* | "$home"/.local/* | "$home"/.config/* | "$home"/.ssh/*)
      _pide_err "refusing to run in $cwd: it holds configuration that must not be writable by the agent. cd into a project first."
      return 1
      ;;
  esac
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
  pide_check_cwd || return 1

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
  for d in state/sessions state/memory state/audit state/aft cache/npm cache/uv cache/aft cache/python worktrees; do
    mkdir -p "$pide_home/$d"
  done
  # Package state that lives in the agent dir (DECISIONS write map):
  # pi-plan-mode drafts (it requires mode 0700, no symlink) are writable in
  # place. permission-system logs go to ~/.pide/state through a symlink, so
  # the whole extensions tree stays write-denied and the link cannot be swapped.
  mkdir -p "$pide_home/agent/pi-plan-mode" "$pide_home/state/permission-logs"
  chmod 700 "$pide_home/agent/pi-plan-mode" "$pide_home/state/permission-logs"
  local logs="$pide_home/agent/extensions/pi-permission-system/logs"
  if [ ! -L "$logs" ]; then
    mkdir -p "$(dirname "$logs")"
    rm -rf "$logs"
    ln -s "$pide_home/state/permission-logs" "$logs"
  fi
  # pi-subagents keeps missions under <agentDir>/missions (no setting to move
  # it); same symlink approach, into ~/.pide/state/missions.
  mkdir -p "$pide_home/state/missions"
  chmod 700 "$pide_home/state/missions"
  if [ ! -L "$pide_home/agent/missions" ]; then
    rm -rf "$pide_home/agent/missions"
    ln -s "$pide_home/state/missions" "$pide_home/agent/missions"
  fi
  # Pi locks auth.json, models-store.json and settings.json with
  # proper-lockfile (a <file>.lock dir next to each), even to read, and needs
  # the files to exist. auth.json stays a read-only "{}" (keys come from the
  # environment); models-store.json is Pi's availability cache, so it lives in
  # ~/.pide/state/pi behind a symlink the agent cannot replace.
  [ -e "$pide_home/agent/auth.json" ] || { (umask 077 && echo '{}' > "$pide_home/agent/auth.json"); }
  mkdir -p "$pide_home/state/pi"
  chmod 700 "$pide_home/state/pi"
  [ -e "$pide_home/state/pi/models-store.json" ] || { (umask 077 && echo '{}' > "$pide_home/state/pi/models-store.json"); }
  if [ ! -L "$pide_home/agent/models-store.json" ]; then
    rm -f "$pide_home/agent/models-store.json"
    ln -s "$pide_home/state/pi/models-store.json" "$pide_home/agent/models-store.json"
  fi
  # npm reads ~/.npmrc, which is read-denied (it may hold tokens); give it an
  # empty user config of its own so it does not fail on EPERM.
  [ -f "$pide_home/config/npmrc" ] || { mkdir -p "$pide_home/config" && : > "$pide_home/config/npmrc"; }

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
  export npm_config_userconfig="$pide_home/config/npmrc"
  # uv downloads interpreters from GitHub, which the sandbox blocks: fail with
  # uv's own clear message and use the toolchain Python instead.
  export UV_PYTHON_DOWNLOADS=never
  export PI_SUBAGENTS_WORKTREE_DIR="$pide_home/worktrees"
  export UV_CACHE_DIR="$pide_home/cache/uv"
  # Bytecode goes to a writable cache: the toolchain stdlib is read-only.
  export PYTHONPYCACHEPREFIX="$pide_home/cache/python"
  export AFT_CACHE_DIR="$pide_home/cache/aft"
  export AFT_STORAGE_DIR="$pide_home/state/aft"
  export REMEMBER_GLOBAL_DIR="$pide_home/state/memory"
  export PIDE_AUDIT_DIR="$pide_home/state/audit"
  export XDG_CONFIG_HOME="$pide_home/config"
  pide_load_keys
}
