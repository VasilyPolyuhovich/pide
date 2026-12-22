#!/bin/bash
# pide keys: manage provider API keys in the macOS Keychain, outside the
# sandbox. Items are generic passwords "pide.<provider>"; pide exports them
# as PIDE_<PROVIDER>_API_KEY at launch, masked inside the sandbox
# (lib/launch.sh, DECISIONS 4.3). The default provider is the active one.
#
#   pide keys list            configured providers and whether a key is stored
#   pide keys set [provider]  store or replace a key (security prompts for it)
#   pide keys rm [provider]   delete a stored key
#
# Only providers in ~/.pide/pide.json can be managed (pide provider add): a
# key for a provider Pi is not configured for would only widen what the
# sandbox sees.

_keys_providers() {
  local cfg
  cfg="$(config_load 2> /dev/null)" || return 0
  config_providers <<< "$cfg"
}

_keys_check_provider() {
  local p="$1"
  if ! _keys_providers | grep -qx -- "$p"; then
    _pide_err "provider '$p' is not configured (configured: $(_keys_providers | tr '\n' ' ')); add it: pide provider add $p"
    return 1
  fi
}

pide_keys() {
  local cmd="${1:-list}" provider
  shift || true
  case "$cmd" in
    list)
      local any=0
      while IFS= read -r provider; do
        any=1
        if security find-generic-password -s "pide.$provider" > /dev/null 2>&1; then
          echo "$provider  stored"
        else
          echo "$provider  missing   (pide keys set $provider)"
        fi
      done < <(_keys_providers)
      [ "$any" -eq 1 ] || echo "No providers configured. Run install.sh or pide provider add."
      ;;
    set)
      provider="${1:-$(config_load 2> /dev/null | config_get .provider)}"
      _keys_check_provider "$provider" || return 1
      [ -t 0 ] || { _pide_err "pide keys set needs a terminal: the key is typed at security's prompt"; return 1; }
      echo "Paste the $provider API key at the prompt (input is hidden)."
      # -w last: security prompts for the value itself, so it never appears in
      # argv, the process list or shell history. -U replaces an existing item.
      security add-generic-password -U -s "pide.$provider" -a pide -l "pide $provider API key" -w ||
        { _pide_err "could not store the key"; return 1; }
      echo "Stored pide.$provider in the login Keychain."
      ;;
    rm)
      provider="${1:-$(config_load 2> /dev/null | config_get .provider)}"
      _keys_check_provider "$provider" || return 1
      if security delete-generic-password -s "pide.$provider" > /dev/null 2>&1; then
        echo "Removed pide.$provider."
      else
        echo "No key stored for $provider."
      fi
      ;;
    -h | --help | help)
      echo "usage: pide keys [list] | pide keys set [provider] | pide keys rm [provider]"
      ;;
    *)
      _pide_err "unknown keys command: $cmd"
      return 2
      ;;
  esac
}
