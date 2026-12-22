#!/bin/bash
# pide doctor: check the installation; every line names the TASK requirement
# it verifies. Exit 1 if any check FAILs (WARNs do not fail).
#
# Runs outside the sandbox except for the live probe, which starts srt with
# the same rendered policy as pide (lib/launch.sh) from a scratch directory.

_doc_fail=0
_ok() { printf 'ok    %-4s %s\n' "$1" "$2"; }
_warn() { printf 'WARN  %-4s %s\n' "$1" "$2"; }
_fail() {
  printf 'FAIL  %-4s %s\n' "$1" "$2"
  _doc_fail=1
}

# Locked version of a top-level npm package, from the shared lockfile copy.
_locked_npm() {
  jq -r --arg p "node_modules/$1" '.packages[$p].version // empty' "$PIDE_SHARE/toolchain/package-lock.json"
}

pide_doctor() {
  local pide_home="$HOME/.pide" tc="$HOME/.pide/toolchain" agent="$HOME/.pide/agent"
  local want got p

  # R1: locked toolchain
  for p in node python3 uv ruff rg fd npm; do
    [ -x "$tc/bin/$p" ] || { _fail R1 "toolchain: $p missing in $tc/bin"; continue; }
  done
  want="$(sed -n 's/^node *= *"\(.*\)"/\1/p' "$PIDE_SHARE/toolchain/mise.toml")"
  got="$("$tc/bin/node" --version 2> /dev/null | sed 's/^v//')"
  if [ -n "$want" ] && [ "$got" = "$want" ]; then _ok R1 "node $got (locked)"; else _fail R1 "node ${got:-missing}, locked $want"; fi
  want="$(_locked_npm @earendil-works/pi-coding-agent)"
  # Through the toolchain node: pi's "#!/usr/bin/env node" needs node on PATH.
  got="$(PI_CODING_AGENT_DIR="$agent" PI_OFFLINE=1 "$tc/bin/node" "$tc/node_modules/.bin/pi" --version 2> /dev/null || true)"
  if [ -n "$want" ] && [ "$got" = "$want" ]; then _ok R1 "pi $got (locked)"; else _fail R1 "pi ${got:-missing}, locked $want"; fi
  for p in pyright typescript-language-server prettier markdownlint-cli2; do
    if [ -x "$tc/node_modules/.bin/$p" ]; then _ok R1 "$p $(_locked_npm "$p")"; else _fail R1 "$p missing"; fi
  done

  # R2: AFT binary present, hardened config
  if ls "$tc"/node_modules/@cortexkit/aft-darwin-*/bin/aft > /dev/null 2>&1; then
    _ok R2 "AFT $(_locked_npm @cortexkit/aft-pi) native binary"
  else
    _fail R2 "AFT native binary missing (@cortexkit/aft-darwin-*)"
  fi
  local aftcfg="$pide_home/config/cortexkit/aft.jsonc"
  if [ -f "$aftcfg" ] && grep -q '"auto_install": false' "$aftcfg" && grep -q '"semantic": false' "$aftcfg"; then
    _ok R2 "AFT config: no LSP auto-install, no semantic index downloads"
  else
    _fail R2 "AFT config missing or not hardened: $aftcfg"
  fi

  # R3 / R8: Pi config and packages
  if [ -f "$agent/extensions/pi-permission-system/config.json" ]; then
    _ok R3 "permission policy installed"
  else
    _fail R3 "permission policy missing"
  fi
  if [ "$(jq -r '.defaultProjectTrust // empty' "$agent/settings.json" 2> /dev/null)" = never ]; then
    _ok R3 "project config loads only after pide trust"
  else
    _fail R3 "defaultProjectTrust is not 'never'"
  fi
  local missing_pkgs=""
  for p in $(jq -r '.packages[]? | if type == "string" then . else .source end' "$agent/settings.json" 2> /dev/null); do
    [ -d "$p" ] || missing_pkgs="$missing_pkgs $p"
  done
  if [ -z "$missing_pkgs" ] && [ "$(jq '.packages | length' "$agent/settings.json" 2> /dev/null)" -gt 0 ]; then
    _ok R8 "$(jq '.packages | length' "$agent/settings.json") Pi packages, all present"
  else
    _fail R8 "Pi packages missing:${missing_pkgs:- none configured}"
  fi

  # R5: Markdown tools
  for p in markdownlint-cli2 prettier; do
    if [ -x "$tc/node_modules/.bin/$p" ]; then _ok R5 "$p $(_locked_npm "$p")"; else _fail R5 "$p missing"; fi
  done

  # R6: memory (pi-remember; global memory under ~/.pide, project memory in
  # <project>/.agents/memory)
  if [ -d "$tc/node_modules/@seangle/pi-remember" ] && [ -d "$pide_home/state/memory" ]; then
    _ok R6 "pi-remember $(_locked_npm @seangle/pi-remember); global memory in $pide_home/state/memory"
  else
    _fail R6 "pi-remember or $pide_home/state/memory missing"
  fi

  # R7: curated skills, each a SKILL.md, on Pi's skills path
  local skills_dir n_skills
  skills_dir="$(jq -r '.skills[0]? // empty' "$agent/settings.json" 2> /dev/null)"
  n_skills="$(find "${skills_dir:-/nonexistent}" -mindepth 2 -maxdepth 2 -name SKILL.md 2> /dev/null | wc -l | tr -d ' ')"
  if [ -n "$skills_dir" ] && [ "$n_skills" -gt 0 ]; then
    _ok R7 "$n_skills skills in $skills_dir"
  else
    _fail R7 "no skills configured (settings.json skills) or none found"
  fi

  # R9: pide's own extensions loaded, scaffold template present
  local own_ext=""
  for p in $(jq -r '.packages[]? | if type == "string" then . else .source end' "$agent/settings.json" 2> /dev/null); do
    [ "$(jq -r '.name // empty' "$p/package.json" 2> /dev/null)" = pide-extensions ] && own_ext="$p"
  done
  if [ -n "$own_ext" ]; then
    _ok R9 "own extensions (audit-log, env-scrub) configured: $own_ext"
  else
    _fail R9 "own extensions (pide-extensions) not in settings.json packages"
  fi
  if [ -f "$PIDE_SHARE/templates/extension/index.ts" ]; then
    _ok R9 "pide new-extension template present"
  else
    _fail R9 "extension template missing: $PIDE_SHARE/templates/extension"
  fi

  # Configuration, model and keys (~/.pide/pide.json)
  # shellcheck source=lib/config.sh
  . "$PIDE_SHARE/lib/config.sh"
  local cfg url active cfg_msg
  cfg_msg="$(config_load 2>&1 > /dev/null)" || true
  if cfg="$(config_load 2> /dev/null)"; then
    active="$(config_get .provider <<< "$cfg")"
    url="$(jq -r --arg p "$active" '.providers[$p].url' <<< "$cfg")"
    _ok cfg "$PIDE_CONFIG: $active / $(config_get .model <<< "$cfg") at $url"
    while IFS= read -r p; do
      if security find-generic-password -s "pide.$p" > /dev/null 2>&1; then
        _ok key "pide.$p stored in Keychain"
      else
        _warn key "pide.$p missing: pide keys set $p"
      fi
      case "$(jq -r --arg p "$p" '.providers[$p].url' <<< "$cfg")" in
        http://*) _warn key "provider $p uses plain http: its key is not masked and travels unencrypted" ;;
      esac
    done < <(config_providers <<< "$cfg")
    [ "$(jq -r '.maskKeys != false' <<< "$cfg")" = true ] ||
      _warn key "key masking is off (pide config set mask-keys on)"
    local probe="${url%/}/models"
    case "$url" in */v1 | */v1/) ;; *) probe="${url%/}/v1/models" ;; esac
    local code
    code="$(/usr/bin/curl -s -o /dev/null -w '%{http_code}' --max-time 8 "$probe" || true)"
    case "$code" in
      200 | 401 | 403) _ok net "model endpoint answers (HTTP $code)" ;;
      *) _warn net "model endpoint $url not answering (HTTP ${code:-none}); is the server running?" ;;
    esac
  else
    _fail cfg "${cfg_msg#pide: }"
  fi

  # R4: live sandbox probe, from a scratch dir (pide refuses $HOME)
  local probe_dir
  probe_dir="$(mktemp -d "${TMPDIR:-/tmp}/pide-doctor.XXXXXX")"
  if (
    cd "$probe_dir" || exit 1
    PIDE_SETTINGS=""
    trap 'rm -f "$PIDE_SETTINGS"' EXIT
    pide_prepare "$PIDE_SHARE" > /dev/null 2>&1 || exit 3
    # Must succeed: write in the workspace. Must fail: write in the home
    # directory, list ~/.ssh. The script is for the inner sh, hence the quotes.
    # shellcheck disable=SC2016
    "$SRT" --settings "$PIDE_SETTINGS" -- /bin/sh -c '
      echo x > ./probe.txt || exit 10
      if echo x > "$HOME/.pide-doctor-probe" 2>/dev/null; then rm -f "$HOME/.pide-doctor-probe"; exit 11; fi
      if [ -e "$HOME/.ssh" ] && ls "$HOME/.ssh" >/dev/null 2>&1; then exit 12; fi
      exit 0' > /dev/null 2>&1
  ); then
    _ok R4 "sandbox: workspace writable; home not writable; ~/.ssh not readable"
  else
    case $? in
      3) _fail R4 "sandbox could not be prepared (srt or policy missing)" ;;
      10) _fail R4 "sandbox: workspace not writable" ;;
      11) _fail R4 "sandbox: home directory is writable" ;;
      12) _fail R4 "sandbox: ~/.ssh is readable" ;;
      *) _fail R4 "sandbox probe failed to run" ;;
    esac
  fi
  rm -rf "$probe_dir"

  echo
  if [ "$_doc_fail" -eq 0 ]; then echo "pide doctor: all checks passed"; else echo "pide doctor: some checks FAILED"; fi
  return "$_doc_fail"
}
