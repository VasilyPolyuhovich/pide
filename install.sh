#!/bin/bash
# pide installer: turns this Mac into a sandboxed Pi coding-agent workstation.
#
#   ./install.sh                      asks for the model endpoint (any
#                                     OpenAI-compatible API, Anthropic or OpenAI)
#   ./install.sh --yes --url https://api.example.com/v1 --model <id> [--name <provider>]
#                                     non-interactive; the key from $PIDE_API_KEY
#                                     (or later: pide keys set)
#   ./install.sh --dry-run            show every step, change nothing
#   ./install.sh --uninstall [--dry-run] [--yes]
#
# Everything goes into ~/.pide plus one link, ~/.local/bin/pide. The user's
# own Pi config (~/.pi) and ~/.config are never touched, so --uninstall is
# "remove ~/.pide and the link" (Keychain items only on request).
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
PIDE_HOME="$HOME/.pide"
SHARE="$PIDE_HOME/share"
TOOLCHAIN="$PIDE_HOME/toolchain"
AGENT="$PIDE_HOME/agent"
LINK_DIR="$HOME/.local/bin"
NPM_PACKAGES="@cortexkit/aft-pi @gotgenes/pi-permission-system @juicesharp/rpiv-todo @narumitw/pi-plan-mode @seangle/pi-remember pi-subagents"

DRY=0
YES=0
UNINSTALL=0
MODEL_HOST=""
MODEL_ID=""
MODEL_URL=""
NEW_NAME_FLAG=""

say() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Run a command, or only print it with --dry-run.
run() {
  if [ "$DRY" -eq 1 ]; then
    printf '    would run: %s\n' "$*"
  else
    "$@"
  fi
}

# Write stdin to a file (mode given), or only name it with --dry-run.
# Changes go to a file, not a variable: write_file often runs at the end of a
# pipe, in a subshell.
CHANGE_LOG="$(mktemp "${TMPDIR:-/tmp}/pide-install-changes.XXXXXX")"
trap 'rm -f "$CHANGE_LOG"' EXIT
changed() { printf '      %s\n' "$1" >> "$CHANGE_LOG"; }

# Write stdin to a file only when content or mode differ (counted as a change).
write_file() {
  local path="$1" mode="$2" tmp
  if [ "$DRY" -eq 1 ]; then
    printf '    would write: %s\n' "$path"
    cat > /dev/null
    return 0
  fi
  # Every step is checked: callers may run this where set -e is off (if !).
  mkdir -p "$(dirname "$path")" || return 1
  tmp="$(mktemp "$(dirname "$path")/.pide-write.XXXXXX")" || return 1
  cat > "$tmp" || { rm -f "$tmp"; return 1; }
  if [ -f "$path" ] && cmp -s "$tmp" "$path" && [ "$(stat -f '%Lp' "$path")" = "${mode#0}" ]; then
    rm -f "$tmp"
    return 0
  fi
  if ! { chmod "$mode" "$tmp" && mv -f "$tmp" "$path"; }; then
    rm -f "$tmp"
    return 1
  fi
  changed "$path"
}

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes | -y) YES=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --url) MODEL_URL="${2:?--url needs a value}"; shift ;;
    --model | --model-id) MODEL_ID="${2:?--model needs a value}"; shift ;;
    --name) NEW_NAME_FLAG="${2:?--name needs a value}"; shift ;;
    --model-host) MODEL_HOST="${2:?--model-host needs a value}"; shift ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
  shift
done

interactive() { [ "$YES" -eq 0 ] && [ -t 0 ]; }

# Ask until the answer passes the check; an empty answer keeps the default.
ask() { # ask <prompt> <default> <check-regex>
  local answer
  while :; do
    printf '%s [%s]: ' "$1" "$2" >&2
    IFS= read -r answer || exit 1
    answer="${answer:-$2}"
    if printf '%s' "$answer" | grep -Eq "$3"; then
      printf '%s' "$answer"
      return 0
    fi
    echo "  not valid, try again" >&2
  done
}

# ---------------------------------------------------------------------------
uninstall() {
  say "Uninstalling pide"
  # The manifest lists what install.sh created outside ~/.pide.
  local manifest="$PIDE_HOME/install-manifest.json" dirs="" items="pide.runpod pide.anthropic pide.openai"
  if [ -f "$manifest" ]; then
    dirs="$(jq -r '.createdDirs[]?' "$manifest")"
    items="$(jq -r '(.keychainServices // [])[]' "$manifest" | tr '\n' ' ')"
  fi
  if [ -L "$LINK_DIR/pide" ]; then
    run rm -f "$LINK_DIR/pide"
  fi
  if [ -d "$PIDE_HOME" ]; then
    run rm -rf "$PIDE_HOME"
  fi
  # Directories install.sh created (deepest first), only if now empty.
  local d
  while IFS= read -r d; do
    if [ -z "$d" ] || [ ! -d "$d" ]; then continue; fi
    if [ -z "$(ls -A "$d")" ]; then
      run rmdir "$d"
    else
      say "Kept $d (not empty)"
    fi
  done <<< "$dirs"
  local item
  for item in $items; do
    security find-generic-password -s "$item" > /dev/null 2>&1 || continue
    if interactive && [ "$(ask "Delete Keychain item $item?" n '^[yYnN]$')" = y ]; then
      run security delete-generic-password -s "$item" > /dev/null
    else
      say "Kept Keychain item $item (remove with: security delete-generic-password -s $item)"
    fi
  done
  say "Done. ~/.pi was not touched."
}

if [ "$UNINSTALL" -eq 1 ]; then
  uninstall
  exit 0
fi

# ---------------------------------------------------------------------------
say "Preflight"
[ "$(uname -s)" = Darwin ] || die "macOS only"
[ "$(id -u)" -ne 0 ] || die "do not run as root"
os_major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$os_major" -ge 15 ] || die "macOS 15 or later required (found $(sw_vers -productVersion))"
case "$(uname -m)" in
  arm64) arch=arm64 ;;
  x86_64) arch=x64 ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac
xcode-select -p > /dev/null 2>&1 || die "Xcode Command Line Tools missing: run xcode-select --install"
command -v jq > /dev/null || die "jq missing (ships with macOS 15)"
[ "$DRY" -eq 1 ] && say "Dry run: nothing will be changed"

# Configuration (~/.pide/pide.json, lib/config.sh). An existing file is kept
# (change it with `pide provider ...` or `pide config edit`); an older
# install is migrated. Otherwise the model endpoint comes from the flags
# (--url/--model, or --model-host/--model-id) or from the questions below.
# shellcheck disable=SC2317,SC2329  # called by lib/config.sh
_pide_err() { echo "install.sh: $*" >&2; }
# shellcheck source=lib/config.sh
. "$REPO/lib/config.sh"
CONFIG_FILE="$PIDE_HOME/pide.json"
NEW_NAME="" NEW_API="openai-completions" NEW_KEY=""

ask_secret() { # <prompt>: a hidden line on stdout
  local answer
  printf '%s: ' "$1" >&2
  IFS= read -rs answer || exit 1
  printf '\n' >&2
  printf '%s' "$answer"
}

# Interactive endpoint setup: sets NEW_NAME, MODEL_URL, NEW_API, MODEL_ID and
# NEW_KEY. Invalid answers are asked again; q quits the installer.
setup_endpoint() {
  say "Model endpoint"
  cat >&2 << 'TXT'
    pide needs a model to talk to: any OpenAI-compatible API (vLLM, llama.cpp
    server, LiteLLM, OpenRouter, a proxy or worker in front of one of them),
    or Anthropic / OpenAI directly. You need:
      - the base URL: the part before /chat/completions, usually ending in /v1,
        e.g. https://openrouter.ai/api/v1 or https://<pod-id>-8000.proxy.runpod.net/v1
      - the API key, if the server needs one (for vLLM: its --api-key value)
      - a model: pide asks the server which ones it offers
    The host must be reachable from the internet: the sandbox blocks
    localhost and local-network addresses. Type q at any question to quit.
TXT
  local kind problem models n choice next
  kind="$(ask "Provider: 1) OpenAI-compatible endpoint  2) Anthropic  3) OpenAI" 1 '^[123qQ]$')"
  case "$kind" in
    q | Q) die "cancelled; nothing was installed" ;;
    2) NEW_NAME=anthropic MODEL_URL="https://api.anthropic.com" NEW_API=anthropic-messages ;;
    3) NEW_NAME=openai MODEL_URL="https://api.openai.com/v1" NEW_API=openai-responses ;;
  esac
  while :; do
    if [ "$kind" = 1 ]; then
      while :; do
        MODEL_URL="$(config_normalize_url "$(ask "Base URL" "${MODEL_URL:-}" '.')")"
        case "$MODEL_URL" in q | Q) die "cancelled; nothing was installed" ;; esac
        problem="$(config_url_problem "$MODEL_URL")"
        [ -z "$problem" ] && break
        echo "  Not usable: $problem" >&2
        MODEL_URL=""
      done
    fi
    NEW_KEY="$(ask_secret "API key (hidden; leave empty if the server needs none)")"
    SETUP_ASKED_KEY=1
    echo "  Asking $MODEL_URL for its models..." >&2
    if models="$(config_fetch_models "$MODEL_URL" "$NEW_API" "$NEW_KEY")"; then
      break
    fi
    # A base URL without /v1 is the most common mistake: try it once.
    case "$MODEL_URL" in
      */v1) ;;
      *)
        if models="$(config_fetch_models "$MODEL_URL/v1" "$NEW_API" "$NEW_KEY" 2> /dev/null)"; then
          echo "  Found models at $MODEL_URL/v1; using that as the base URL." >&2
          MODEL_URL="$MODEL_URL/v1"
          break
        fi
        ;;
    esac
    next="$(ask "r) enter the URL and key again  m) type the model id yourself  q) quit" r '^[rRmMqQ]$')"
    case "$next" in
      q | Q) die "cancelled; nothing was installed" ;;
      m | M) models="" && break ;;
    esac
  done

  if [ -n "$models" ]; then
    n="$(printf '%s\n' "$models" | wc -l | tr -d ' ')"
    echo "  Models on this endpoint:" >&2
    printf '%s\n' "$models" | awk '{ printf "    %2d) %s\n", NR, $0 }' >&2
    while :; do
      choice="$(ask "Model (number or id)" 1 '.')"
      case "$choice" in q | Q) die "cancelled; nothing was installed" ;; esac
      if printf '%s' "$choice" | grep -Eq '^[0-9]+$'; then
        if [ "$choice" -ge 1 ] && [ "$choice" -le "$n" ]; then
          MODEL_ID="$(printf '%s\n' "$models" | sed -n "${choice}p")"
          break
        fi
        echo "  Pick 1 to $n, or type a model id." >&2
      elif printf '%s' "$choice" | grep -Eq '^[^[:space:]]+$'; then
        MODEL_ID="$choice"
        break
      else
        echo "  A model id has no spaces." >&2
      fi
    done
  else
    MODEL_ID="$(ask "Model id" "" '^[^[:space:]]+$')"
    case "$MODEL_ID" in q | Q) die "cancelled; nothing was installed" ;; esac
  fi

  if [ "$kind" = 1 ]; then
    while :; do
      NEW_NAME="$(ask "Short name for this provider" "$(config_name_from_url "$MODEL_URL")" '.')"
      case "$NEW_NAME" in q | Q) die "cancelled; nothing was installed" ;; esac
      problem="$(config_name_problem "$NEW_NAME" "$MODEL_URL")"
      [ -z "$problem" ] && break
      echo "  Not usable: $problem" >&2
    done
  fi
}

CONFIG_JSON=""
if [ -f "$CONFIG_FILE" ]; then
  CONFIG_JSON="$(cat "$CONFIG_FILE")"
else
  CONFIG_JSON="$(config_from_legacy "$AGENT")"
fi
# An existing configuration that does not pass the checks is not a dead end:
# say what is wrong, keep a copy, and set the endpoint up again.
CONFIG_BAD=0
CONFIG_SEED='{}'
if [ -n "$CONFIG_JSON" ] && ! problem="$(config_check "$CONFIG_JSON" 2>&1)"; then
  if [ -z "$MODEL_HOST$MODEL_URL$MODEL_ID" ] && ! interactive; then
    die "the existing configuration ${CONFIG_FILE} has a problem: $problem. Fix it (pide config edit), remove it, or give --url and --model"
  fi
  warn "the existing configuration has a problem: $problem"
  warn "it is replaced; the old file is kept as $CONFIG_FILE.invalid"
  # Security settings survive the replacement: the sandbox profile and key
  # masking are kept when they are valid; otherwise the safe defaults apply.
  CONFIG_SEED="$(jq -c 'if type == "object" then
      (if (.profile | type) == "string" and (.profile | test("^[a-z0-9-]+$")) then {profile} else {} end)
      + (if (.maskKeys | type) == "boolean" then {maskKeys} else {} end)
    else {} end' <<< "$CONFIG_JSON" 2> /dev/null)" || CONFIG_SEED='{}'
  [ -n "$CONFIG_SEED" ] || CONFIG_SEED='{}'
  warn "kept from it: $(jq -r 'if . == {} then "nothing (profile default, key masking on)" else to_entries | map("\(.key)=\(.value)") | join(", ") end' <<< "$CONFIG_SEED")"
  CONFIG_BAD=1
  CONFIG_JSON=""
fi
if [ -n "$MODEL_HOST" ]; then
  # --model-host is the older form: a vLLM host, as the "runpod" provider.
  # A full URL given there is used as it is (as with --url).
  case "$MODEL_HOST" in
    *://*) MODEL_URL="$MODEL_HOST" ;;
    */*) MODEL_URL="https://$MODEL_HOST" ;;
    *) MODEL_URL="https://$MODEL_HOST/v1" ;;
  esac
  NEW_NAME="${NEW_NAME_FLAG:-runpod}"
fi
if [ -n "$MODEL_URL$MODEL_ID" ] || [ -z "$CONFIG_JSON" ]; then
  if [ -z "$MODEL_URL" ] && [ -z "$MODEL_ID" ] && interactive; then
    setup_endpoint
  else
    MODEL_URL="$(config_normalize_url "$MODEL_URL")"
    [ -n "$MODEL_URL" ] || die "the model endpoint is needed: --url https://.../v1 --model <id> (or run ./install.sh in a terminal to be asked)"
    problem="$(config_url_problem "$MODEL_URL")"
    [ -z "$problem" ] || die "--url: $problem"
    NEW_KEY="${PIDE_API_KEY:-}"
    if [ -z "$MODEL_ID" ]; then
      models="$(config_fetch_models "$MODEL_URL" "$NEW_API" "$NEW_KEY" || true)"
      die "the model is needed: --model <id>${models:+; $MODEL_URL offers: $(printf '%s' "$models" | tr '\n' ' ')}"
    fi
    [ -n "$NEW_NAME" ] || NEW_NAME="${NEW_NAME_FLAG:-$(config_name_from_url "$MODEL_URL")}"
    problem="$(config_name_problem "$NEW_NAME" "$MODEL_URL")"
    [ -z "$problem" ] || die "provider $NEW_NAME: $problem"
  fi
  # A stored key is never bound to another host without a new key (fails
  # closed; the interactive setup always asks for the key).
  problem="$(config_key_rebind_problem "$NEW_NAME" "$MODEL_URL" "${CONFIG_JSON:-null}")"
  if [ -n "$problem" ] && [ -z "$NEW_KEY" ] && [ "${SETUP_ASKED_KEY:-0}" != 1 ]; then
    die "$problem; give the key for $MODEL_URL (PIDE_API_KEY), another --name, or remove the old key (security delete-generic-password -s pide.$NEW_NAME)"
  fi
  CONFIG_JSON="$(jq -n --argjson c "${CONFIG_JSON:-null}" --argjson seed "$CONFIG_SEED" --arg n "$NEW_NAME" --arg url "$MODEL_URL" \
    --arg api "$NEW_API" --arg m "$MODEL_ID" '
    {version: 1, profile: "default", maskKeys: true} + $seed + ($c // {})
    | .providers[$n] = ({url: $url, api: $api}
        + (if ($n | IN("anthropic", "openai")) then {} else {models: [$m]} end))
    | .provider = $n | .model = $m')"
elif interactive; then
  say "Using $CONFIG_FILE (change it with: pide config, pide provider add|use)"
fi
config_check "$CONFIG_JSON" || die "invalid configuration in $CONFIG_FILE: fix it (pide config edit) or remove the file"
ACTIVE="$(config_get .provider <<< "$CONFIG_JSON")"
ACTIVE_MODEL="$(config_get .model <<< "$CONFIG_JSON")"
ACTIVE_URL="$(jq -r --arg p "$ACTIVE" '.providers[$p].url' <<< "$CONFIG_JSON")"
# A key entered for this endpoint is stored right before pide.json is written
# (after every download and install step), so a failed install never leaves
# the new key next to a configuration that still names the old host.
NEW_KEY_DONE=0
NEW_KEY_STATUS=""
if [ -n "$NEW_NAME" ] && [ "$NEW_NAME" = "$ACTIVE" ] && { [ -n "$NEW_KEY" ] || [ "${SETUP_ASKED_KEY:-0}" = 1 ]; }; then
  # A server that needs no key still gets a placeholder: Pi wants a value.
  [ -n "$NEW_KEY" ] || NEW_KEY="no-key"
  NEW_KEY_DONE=1
  if [ "$DRY" -eq 1 ]; then
    say "Would store the $ACTIVE API key in the Keychain (item pide.$ACTIVE)"
    NEW_KEY_STATUS="would be stored"
  else
    NEW_KEY_STATUS="stored"
  fi
fi

# ---------------------------------------------------------------------------
say "Copying pide files to $SHARE"
SHARE_DIRS="bin lib config toolchain extensions skills agents templates"
share_same=1
for d in $SHARE_DIRS; do
  if ! share_diff="$(diff -rq "$REPO/$d" "$SHARE/$d" 2>&1)"; then
    share_same=0
    share_why="$(printf '%s\n' "$share_diff" | head -1)"
  fi
done
if [ "$share_same" -eq 0 ]; then
  run rm -rf "$SHARE"
  run mkdir -p "$SHARE"
  for d in $SHARE_DIRS; do
    run cp -R "$REPO/$d" "$SHARE/$d"
  done
  changed "$SHARE (${share_why:-new})"
fi

# ---------------------------------------------------------------------------
say "Installing mise (pinned, checksum verified)"
# shellcheck source=toolchain/mise-bootstrap.env
. "$REPO/toolchain/mise-bootstrap.env"
case "$arch" in
  arm64) mise_sha="$MISE_SHA256_ARM64" ;;
  x64) mise_sha="$MISE_SHA256_X64" ;;
esac
dl="$PIDE_HOME/cache/downloads"
tarball="mise-$MISE_VERSION-macos-$arch.tar.gz"
run mkdir -p "$dl" "$TOOLCHAIN/bin"
if [ "$DRY" -eq 1 ] || ! { [ -f "$dl/$tarball" ] && echo "$mise_sha  $dl/$tarball" | shasum -a 256 -c - > /dev/null 2>&1; }; then
  run curl -fsSL --proto '=https' -o "$dl/$tarball" \
    "https://github.com/jdx/mise/releases/download/$MISE_VERSION/$tarball"
  if [ "$DRY" -eq 0 ]; then
    echo "$mise_sha  $dl/$tarball" | shasum -a 256 -c - > /dev/null || die "mise checksum mismatch"
  fi
fi
run tar -xzf "$dl/$tarball" -C "$dl"
if [ "$DRY" -eq 1 ] || ! cmp -s "$dl/mise/bin/mise" "$TOOLCHAIN/bin/mise"; then
  run install -m 0755 "$dl/mise/bin/mise" "$TOOLCHAIN/bin/mise"
  changed "$TOOLCHAIN/bin/mise"
fi

export MISE_DATA_DIR="$TOOLCHAIN/mise"
export MISE_CACHE_DIR="$PIDE_HOME/cache/mise"
export MISE_STATE_DIR="$PIDE_HOME/state/mise"
export MISE_CONFIG_DIR="$TOOLCHAIN/mise-config"
export MISE_TRUSTED_CONFIG_PATHS="$SHARE/toolchain"
export MISE_YES=1

say "Installing tools from mise.lock (Node, Python, uv, ruff, ripgrep, fd)"
run sh -c "cd '$SHARE/toolchain' && '$TOOLCHAIN/bin/mise' install --locked"
for bin in node npm npx python3 uv uvx ruff rg fd; do
  if [ "$DRY" -eq 1 ]; then
    printf '    would link: %s\n' "$TOOLCHAIN/bin/$bin"
  else
    target="$(cd "$SHARE/toolchain" && "$TOOLCHAIN/bin/mise" which "$bin")"
    if [ "$(readlink "$TOOLCHAIN/bin/$bin" 2> /dev/null)" != "$target" ]; then
      ln -sfn "$target" "$TOOLCHAIN/bin/$bin"
      changed "$TOOLCHAIN/bin/$bin"
    fi
  fi
done
# The toolchain is read-only in the sandbox; tools that run Python with -I
# (pyright does) ignore PYTHONPYCACHEPREFIX and try to write bytecode next
# to the stdlib. Compile it once here instead.
run sh -c "'$TOOLCHAIN/bin/python3' -m compileall -q -j 0 \"\$('$TOOLCHAIN/bin/python3' -I -c 'import sysconfig; print(sysconfig.get_paths()[\"stdlib\"])')\" > /dev/null || true"

say "Installing Pi, srt and Pi packages from package-lock.json (scripts disabled)"
# npm ci only when the lock differs from the one installed last time.
if [ "$DRY" -eq 1 ] || ! cmp -s "$SHARE/toolchain/package-lock.json" "$TOOLCHAIN/package-lock.json" ||
  [ ! -f "$TOOLCHAIN/node_modules/.package-lock.json" ]; then
  run cp "$SHARE/toolchain/package.json" "$SHARE/toolchain/package-lock.json" "$TOOLCHAIN/"
  run sh -c "cd '$TOOLCHAIN' && PATH='$TOOLCHAIN/bin:/usr/bin:/bin' npm_config_cache='$PIDE_HOME/cache/npm' npm ci --ignore-scripts --no-audit --no-fund --loglevel=error"
  changed "$TOOLCHAIN/node_modules"
fi

# ---------------------------------------------------------------------------
say "Writing Pi configuration to $AGENT"
# pide's own extensions (audit log, key scrub) load last, from the share copy.
packages_json="$({
  for p in $NPM_PACKAGES; do printf '%s\n' "$TOOLCHAIN/node_modules/$p"; done
  printf '%s\n' "$SHARE/extensions"
} | jq -R . | jq -s .)"
if [ "$CONFIG_BAD" = 1 ] && [ -f "$CONFIG_FILE" ]; then
  run cp -p "$CONFIG_FILE" "$CONFIG_FILE.invalid"
fi
if [ "$NEW_KEY_DONE" = 1 ] && [ "$DRY" -eq 0 ]; then
  config_store_key "$ACTIVE" "$NEW_KEY" || die "could not store the key in the Keychain; $CONFIG_FILE was not changed"
  NEW_KEY=""
  # If pide.json cannot be written, the new key must not stay behind for the
  # old host: remove it (fail closed: a missing key, never a misbound one).
  if ! jq . <<< "$CONFIG_JSON" | write_file "$CONFIG_FILE" 0644; then
    security delete-generic-password -s "pide.$ACTIVE" > /dev/null 2>&1 || true
    die "could not write $CONFIG_FILE; removed the new key pide.$ACTIVE again"
  fi
else
  jq . <<< "$CONFIG_JSON" | write_file "$CONFIG_FILE" 0644
fi
jq -n --argjson packages "$packages_json" --arg provider "$ACTIVE" --arg model "$ACTIVE_MODEL" --arg skills "$SHARE/skills" --arg agents "$SHARE/agents" '{
  packages: $packages,
  skills: [$skills],
  subagents: {agentScanDirs: [$agents]},
  defaultProvider: $provider,
  defaultModel: $model,
  defaultProjectTrust: "never"
}' | write_file "$AGENT/settings.json" 0644
config_models_json <<< "$CONFIG_JSON" | write_file "$AGENT/models.json" 0644
# Files of installs before pide.json; their content is now in it.
for f in model-hosts providers; do
  if [ -e "$AGENT/$f" ]; then
    run rm -f "$AGENT/$f"
    changed "$AGENT/$f (removed)"
  fi
done
write_file "$AGENT/extensions/pi-permission-system/config.json" 0644 < "$REPO/config/permissions/config.json"
write_file "$PIDE_HOME/config/cortexkit/aft.jsonc" 0644 < "$REPO/config/aft/aft.jsonc"

# ---------------------------------------------------------------------------
say "Linking $LINK_DIR/pide"
# Remember the directories created here, so uninstall removes exactly those.
created_dirs="[]"
if [ -f "$PIDE_HOME/install-manifest.json" ]; then
  created_dirs="$(jq -c '.createdDirs // []' "$PIDE_HOME/install-manifest.json")"
fi
for d in "$LINK_DIR" "$(dirname "$LINK_DIR")"; do
  [ -d "$d" ] || created_dirs="$(jq -c --arg d "$d" '. + [$d] | unique | sort_by(length) | reverse' <<< "$created_dirs")"
done
run mkdir -p "$LINK_DIR"
if [ "$(readlink "$LINK_DIR/pide" 2> /dev/null)" != "$SHARE/bin/pide" ]; then
  run ln -sfn "$SHARE/bin/pide" "$LINK_DIR/pide"
  changed "$LINK_DIR/pide"
fi
providers_json="$(config_providers <<< "$CONFIG_JSON" | jq -R . | jq -s .)"
jq -n --argjson dirs "$created_dirs" --arg link "$LINK_DIR/pide" --argjson providers "$providers_json" \
  '{createdDirs: $dirs, links: [$link],
    keychainServices: (["runpod", "anthropic", "openai"] + $providers | unique | map("pide." + .))}' |
  write_file "$PIDE_HOME/install-manifest.json" 0644
case ":$PATH:" in
  *":$LINK_DIR:"*) ;;
  *) warn "$LINK_DIR is not in PATH; add to your shell rc: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

# ---------------------------------------------------------------------------
key_status="present"
if [ "$NEW_KEY_DONE" = 1 ]; then
  key_status="$NEW_KEY_STATUS"
elif ! security find-generic-password -s "pide.$ACTIVE" > /dev/null 2>&1; then
  key_status="missing"
  if interactive && [ "$DRY" -eq 0 ]; then
    say "Store the $ACTIVE API key in the Keychain (input is hidden)"
    # -w as the last option makes security prompt for the value itself, so
    # the key never appears in argv or shell history.
    if security add-generic-password -s "pide.$ACTIVE" -a pide -l "pide $ACTIVE API key" -U -w; then
      key_status="stored"
    fi
  fi
fi
NEW_KEY=""

say "Summary"
if [ "$DRY" -eq 0 ]; then
  echo "    $(wc -l < "$CHANGE_LOG" | tr -d ' ') changes"
  cat "$CHANGE_LOG"
fi
cat << EOF
    pide home:    $PIDE_HOME
    launcher:     $LINK_DIR/pide
    config:       $CONFIG_FILE  (pide config; pide provider add|use)
    model:        $ACTIVE / $ACTIVE_MODEL at $ACTIVE_URL
    API key:      $key_status in Keychain (item pide.$ACTIVE)
EOF
if [ "$key_status" = missing ]; then
  echo "    add it later: pide keys set $ACTIVE"
fi
echo "    check:        pide doctor"
echo "    next:         cd <project> && pide"
[ "$DRY" -eq 1 ] && say "Dry run finished: nothing was changed"
exit 0
