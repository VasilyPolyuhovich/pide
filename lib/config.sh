#!/bin/bash
# pide's one user-facing configuration file, ~/.pide/pide.json, and the
# commands that edit it (pide config, pide provider).
#
#   {
#     "version": 1,
#     "provider": "runpod",                       active provider
#     "model": "Qwen/Qwen3-Coder",                active model
#     "providers": {
#       "runpod":    { "url": "https://abc-8000.proxy.runpod.net/v1",
#                      "api": "openai-completions", "models": ["Qwen/Qwen3-Coder"] },
#       "anthropic": { "url": "https://api.anthropic.com", "api": "anthropic-messages" }
#     },
#     "profile": "default",                       config/profiles/<name>.json
#     "maskKeys": true,                           key masking (DECISIONS 4.3)
#     "extraHosts": []                            more exact hosts the sandbox may reach
#   }
#
# Everything else is generated from it at launch, outside the sandbox: Pi's
# models.json and its defaultProvider/defaultModel, the model hosts of the
# network allowlist, and which keys are read from the Keychain (item
# pide.<provider>, exported as PIDE_<PROVIDER>_API_KEY) and masked. The
# sandbox cannot write this file.
#
# Every function reads the configuration JSON on stdin. Requires jq.

PIDE_CONFIG="${PIDE_CONFIG:-$HOME/.pide/pide.json}"

# Shared jq definitions: names, hosts, key variables.
# shellcheck disable=SC2016  # jq program, not shell
_CONFIG_JQ_DEFS='
  def name_re: "^[a-z][a-z0-9]*(-[a-z0-9]+)*$";
  def host_re: "^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+(:[0-9]{1,5})?$";
  def url_host: capture("^https?://(?<h>[^/?#]+)").h;
  # For messages: a URL with any "@" is not shown at all (it may carry
  # user:password, in any form); others lose ?query and #fragment.
  def safe_url: tostring | if test("@") then "(a URL with credentials, not shown)" else sub("[?#].*$"; ""; "s") end;
  def key_var($n): "PIDE_" + ($n | ascii_upcase | gsub("-"; "_")) + "_API_KEY";
'

# Exit 1 with a message naming the first problem; print nothing when valid.
_config_fail_if() { # <jq stderr>: print the first message, fail if any
  [ -z "$1" ] && return 0
  printf '%s\n' "$1" | head -1 | sed -E 's/^jq: error \(at [^)]*\): //' >&2
  return 1
}

config_check() {
  local msg
  msg="$(jq -r "$_CONFIG_JQ_DEFS"'
    def fail($m): error($m);
    if type != "object" then fail("not a JSON object") else . end
    | if (.version // 1) != 1 then fail("unsupported version \(.version)") else . end
    | (keys - ["version", "provider", "model", "providers", "profile", "maskKeys", "extraHosts"]) as $unknown
    | if ($unknown | length) > 0 then fail("unknown key(s): \($unknown | join(", "))") else . end
    | if (.providers | type) != "object" or (.providers | length) == 0 then fail("providers: at least one provider is needed") else . end
    | .providers | to_entries[] as {key: $n, value: $p}
      | if ($n | test(name_re) | not) then fail("provider name \"\($n)\": use lower-case letters, digits and -") else . end
      | if ($p | type) != "object" then fail("provider \($n): not an object") else . end
      | ($p | keys - ["url", "api", "models"]) as $pk
      | if ($pk | length) > 0 then fail("provider \($n): unknown key(s): \($pk | join(", "))") else . end
      | if (($p.url // "") | test("^https?://[^/?#]+(/[^?#[:space:]]*)?$") | not) then
          fail("provider \($n): url \($p.url // "" | safe_url) must look like https://host[:port][/path], e.g. https://api.example.com/v1") else . end
      | if ($p.url | test("@")) then
          fail("provider \($n): the url must not contain user:password@ (store the key with: pide keys set \($n))") else . end
      | if ($p.url | url_host | test(host_re) | not) then
          fail("provider \($n): url \($p.url | safe_url): host \($p.url | url_host) is not allowed. Use a public host name with a dot, like api.example.com (localhost, single names and wildcards cannot be reached from the sandbox)") else . end
      | if ($p.api != null) and (($p.api | type) != "string" or ($p.api | test("^[a-z0-9-]+$") | not)) then
          fail("provider \($n): api must be a Pi API name such as openai-completions") else . end
      | if ($p.models != null) and (($p.models | type) != "array" or ($p.models | all(type == "string" and test("^[^[:space:]]+$")) | not)) then
          fail("provider \($n): models must be a list of model ids") else . end
      | if ($n | IN("anthropic", "openai") | not) and (($p.api == null) or (($p.models // []) | length) == 0) then
          fail("provider \($n): a custom provider needs api and at least one model") else . end
    | empty
  ' 2>&1 >/dev/null <<< "$1")" || true
  _config_fail_if "$msg" || return 1
  msg="$(jq -r "$_CONFIG_JQ_DEFS"'
    def fail($m): error($m);
    if (.provider | type) != "string" or (.providers[.provider] == null) then
      fail("provider: the active provider must be one of: \(.providers | keys | join(", "))") else . end
    | if (.model | type) != "string" or (.model | test("^[^[:space:]]+$") | not) then fail("model: a model id is needed") else . end
    | (.model as $mod | (.providers[.provider].models // []) as $m
       | if ($m | length) > 0 and ($m | index($mod) | not) then
           fail("model \(.model) is not listed for provider \(.provider) (listed: \($m | join(", ")))") else . end)
    | if (.profile // "default" | test("^[a-z0-9-]+$") | not) then fail("profile: invalid name") else . end
    | if (.maskKeys != null) and ((.maskKeys | type) != "boolean") then fail("maskKeys must be true or false") else . end
    | if ((.extraHosts // []) | all(type == "string" and test(host_re)) | not) then
        fail("extraHosts: exact host names only (host or host:port)") else . end
    | empty
  ' 2>&1 >/dev/null <<< "$1")" || true
  _config_fail_if "$msg" || return 1
  return 0
}

# Pi's models.json: one provider entry per configured provider; the key is
# the PIDE_<NAME>_API_KEY environment variable, never a literal.
config_models_json() {
  jq "$_CONFIG_JQ_DEFS"'{
    providers: (.providers | with_entries(.key as $n | .value |= (
      {baseUrl: .url, apiKey: ("$" + key_var($n))}
      + (if .api then {api: .api} else {} end)
      + (if ((.models // []) | length) > 0 then {models: [.models[] | {id: .}]} else {} end)
    )))
  }'
}

# Exact hosts the sandbox may reach for the models: every provider's url
# host, plus extraHosts. One per line.
config_hosts() {
  jq -r "$_CONFIG_JQ_DEFS"'[(.providers[].url | url_host), (.extraHosts // [])[]] | unique[]'
}

# Keys to mask, as srt wants them: [{name, hosts}] with each key injected only
# at its own provider's host (no port: srt domain patterns take none).
# Plain-http providers are left out: srt only substitutes over verified TLS,
# so a masked key would never reach them (doctor warns about them).
config_mask_spec() {
  jq -c "$_CONFIG_JQ_DEFS"'
    if (.maskKeys != false) then
      [.providers | to_entries[] | select(.value.url | startswith("https://"))
        | {name: key_var(.key), hosts: [.value.url | url_host | sub(":[0-9]+$"; "")]}]
    else [] end'
}

config_get() { # <jq-expression>
  jq -r "$1 // empty"
}

config_providers() {
  jq -r '.providers | keys[]'
}

config_key_var() { # <provider-name>
  jq -rn "$_CONFIG_JQ_DEFS"'key_var($n)' --arg n "$1"
}

# A configuration built from the files of an install made before pide.json
# (models.json with a runpod provider, settings.json defaultModel). Prints
# nothing when there is nothing to migrate.
config_from_legacy() { # <agent-dir>
  local agent="$1"
  [ -f "$agent/models.json" ] && [ -f "$agent/settings.json" ] || return 0
  jq -n --slurpfile m "$agent/models.json" --slurpfile s "$agent/settings.json" '
    ($m[0].providers.runpod // empty) as $r
    | {version: 1, provider: "runpod", model: ($s[0].defaultModel // ($r.models[0].id)),
       providers: {runpod: {url: $r.baseUrl, api: ($r.api // "openai-completions"),
                            models: [$r.models[]?.id]}},
       profile: "default", maskKeys: true}' 2> /dev/null
}

# Write stdin to <path> only when it differs; mode 0644. Returns 0 if written.
# Returns 0 when written, 1 when unchanged, 2 when the write failed.
_config_write_if_changed() { # <path>
  local path="$1" tmp
  mkdir -p "$(dirname "$path")" || return 2
  tmp="$(mktemp "$(dirname "$path")/.pide-cfg.XXXXXX")" || return 2
  cat > "$tmp" || { rm -f "$tmp"; return 2; }
  if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
    rm -f "$tmp"
    return 1
  fi
  if ! { chmod 0644 "$tmp" && mv -f "$tmp" "$path"; }; then
    rm -f "$tmp"
    return 2
  fi
}

# Read and check the configuration: prints it on stdout. When pide.json is
# missing, migrates an older install's files once.
config_load() {
  local cfg agent="$HOME/.pide/agent"
  if [ ! -f "$PIDE_CONFIG" ]; then
    cfg="$(config_from_legacy "$agent")"
    [ -n "$cfg" ] || { _pide_err "no configuration at $PIDE_CONFIG; run install.sh"; return 1; }
    config_check "$cfg" || { _pide_err "could not migrate the old configuration; run install.sh"; return 1; }
    printf '%s\n' "$cfg" | jq . | _config_write_if_changed "$PIDE_CONFIG" || true
    rm -f "$agent/model-hosts" "$agent/providers"
    echo "pide: configuration moved to $PIDE_CONFIG" >&2
  fi
  cfg="$(cat "$PIDE_CONFIG")"
  jq -e . > /dev/null 2>&1 <<< "$cfg" || { _pide_err "$PIDE_CONFIG is not valid JSON"; return 1; }
  local msg
  msg="$(config_check "$cfg" 2>&1)" || { _pide_err "$PIDE_CONFIG: $msg"; return 1; }
  printf '%s\n' "$cfg"
}

# Generate Pi's files from the configuration (stdin): models.json, and
# defaultProvider/defaultModel in settings.json.
config_apply() { # <agent-dir>
  local agent="$1" cfg
  cfg="$(cat)"
  config_models_json <<< "$cfg" | _config_write_if_changed "$agent/models.json" || true
  if [ -f "$agent/settings.json" ]; then
    jq --arg p "$(config_get .provider <<< "$cfg")" --arg m "$(config_get .model <<< "$cfg")" \
      '.defaultProvider = $p | .defaultModel = $m' "$agent/settings.json" |
      _config_write_if_changed "$agent/settings.json" || true
  fi
}

# Save a new configuration (stdin) after checking it.
_config_save() {
  local cfg
  cfg="$(jq . 2> /dev/null)" || { _pide_err "not valid JSON"; return 1; }
  config_check "$cfg" || return 1
  local rc=0
  printf '%s\n' "$cfg" | _config_write_if_changed "$PIDE_CONFIG" || rc=$?
  [ "$rc" -ne 2 ] || { _pide_err "could not write $PIDE_CONFIG"; return 1; }
}

_config_show() {
  local cfg="$1" p
  echo "config:   $PIDE_CONFIG"
  echo "active:   $(config_get .provider <<< "$cfg") / $(config_get .model <<< "$cfg")"
  echo "profile:  $(jq -r '.profile // "default"' <<< "$cfg")"
  echo "masking:  $(jq -r 'if (.maskKeys != false) then "on" else "off" end' <<< "$cfg")"
  echo "providers:"
  while IFS= read -r p; do
    printf '  %-10s %s  [%s]  key %s\n' "$p" \
      "$(jq -r --arg p "$p" '.providers[$p].url' <<< "$cfg")" \
      "$(jq -r --arg p "$p" '(.providers[$p].models // []) | if length > 0 then join(", ") else "Pi built-in models" end' <<< "$cfg")" \
      "$(security find-generic-password -s "pide.$p" > /dev/null 2>&1 && echo stored || echo "missing (pide keys set $p)")"
  done < <(config_providers <<< "$cfg")
  local extra
  extra="$(jq -r '(.extraHosts // []) | join(" ")' <<< "$cfg")"
  [ -z "$extra" ] || echo "extra hosts: $extra"
}

# pide config [show] | edit | set profile <name> | set mask-keys on|off
pide_config() {
  local cmd="${1:-show}" cfg
  shift || true
  case "$cmd" in
    show)
      cfg="$(config_load)" || return 1
      _config_show "$cfg"
      ;;
    path) echo "$PIDE_CONFIG" ;;
    edit)
      config_load > /dev/null || return 1
      [ -t 0 ] || { _pide_err "pide config edit needs a terminal"; return 1; }
      local tmp
      tmp="$(mktemp "${TMPDIR:-/tmp}/pide-config.XXXXXX")"
      cp "$PIDE_CONFIG" "$tmp"
      while true; do
        "${EDITOR:-vi}" "$tmp" || { rm -f "$tmp"; _pide_err "editor failed; nothing saved"; return 1; }
        if _config_save < "$tmp"; then
          rm -f "$tmp"
          echo "Saved $PIDE_CONFIG."
          return 0
        fi
        printf 'Edit again? [Y/n] '
        local answer
        read -r answer || answer=n
        case "$answer" in n | N | no) rm -f "$tmp"; echo "Nothing saved."; return 1 ;; esac
      done
      ;;
    set)
      cfg="$(config_load)" || return 1
      case "${1:-}" in
        profile)
          [ -n "${2:-}" ] || { _pide_err "usage: pide config set profile <name>"; return 2; }
          [ -f "$PIDE_SHARE/config/profiles/$2.json" ] ||
            { _pide_err "unknown profile: $2 (have: $(find "$PIDE_SHARE/config/profiles" -name '*.json' -exec basename {} .json \; | sort | tr '\n' ' '))"; return 1; }
          jq --arg v "$2" '.profile = $v' <<< "$cfg" | _config_save || return 1
          ;;
        mask-keys)
          case "${2:-}" in
            on) jq '.maskKeys = true' <<< "$cfg" | _config_save || return 1 ;;
            off) jq '.maskKeys = false' <<< "$cfg" | _config_save || return 1 ;;
            *) _pide_err "usage: pide config set mask-keys on|off"; return 2 ;;
          esac
          ;;
        *) _pide_err "usage: pide config set profile <name> | mask-keys on|off"; return 2 ;;
      esac
      echo "Saved $PIDE_CONFIG."
      ;;
    -h | --help | help)
      echo "usage: pide config [show] | pide config edit | pide config set profile <name> | pide config set mask-keys on|off"
      ;;
    *) _pide_err "unknown config command: $cmd"; return 2 ;;
  esac
}

# pide provider list | add <name> [--url URL] [--api API] [--model ID]... |
#                      models <name> | use <name> [model] | rm <name>
# anthropic and openai are known: --url and --api default to their APIs.
pide_provider() {
  local cmd="${1:-list}" cfg name
  shift || true
  case "$cmd" in
    list)
      cfg="$(config_load)" || return 1
      _config_show "$cfg" | sed -n '/^providers:/,$p'
      ;;
    add)
      name="${1:-}"
      [ -n "$name" ] || { _pide_err "usage: pide provider add <name> [--url URL] [--api API] [--model ID]..."; return 2; }
      shift
      local url="" api="" models='[]' new_key="" stored=0
      case "$name" in
        anthropic) url="https://api.anthropic.com" api="anthropic-messages" ;;
        openai) url="https://api.openai.com/v1" api="openai-responses" ;;
      esac
      while [ $# -gt 0 ]; do
        case "$1" in
          --url) url="${2:-}"; shift 2 || { _pide_err "--url needs a value"; return 2; } ;;
          --api) api="${2:-}"; shift 2 || { _pide_err "--api needs a value"; return 2; } ;;
          --model) models="$(jq -c --arg m "${2:-}" '. + [$m]' <<< "$models")"; shift 2 || { _pide_err "--model needs a value"; return 2; } ;;
          *) _pide_err "unknown option: $1"; return 2 ;;
        esac
      done
      [ -n "$url" ] || { _pide_err "provider $name needs --url (e.g. https://abc-8000.proxy.runpod.net/v1)"; return 2; }
      url="$(config_normalize_url "$url")"
      local problem
      problem="$(config_url_problem "$url")"
      [ -z "$problem" ] || { _pide_err "--url: $problem"; return 2; }
      problem="$(config_name_problem "$name" "$url")"
      [ -z "$problem" ] || { _pide_err "provider $name: $problem"; return 2; }
      case "$name" in
        anthropic | openai) ;;
        *)
          [ -n "$api" ] || api="openai-completions"
          if [ "$models" = '[]' ]; then
            [ -t 0 ] || { _pide_err "provider $name needs --model <id> (run in a terminal to pick one from the endpoint's list)"; return 2; }
            local listed choice n
            printf 'API key for %s (hidden; empty if none): ' "$name" >&2
            IFS= read -rs new_key || return 1
            printf '\n' >&2
            while :; do
              if listed="$(config_fetch_models "$url" "$api" "$new_key")"; then
                n="$(printf '%s\n' "$listed" | wc -l | tr -d ' ')"
                printf '%s\n' "$listed" | awk '{ printf "  %2d) %s\n", NR, $0 }' >&2
                printf 'Model (number or id, q to cancel) [1]: ' >&2
                IFS= read -r choice || return 1
                choice="${choice:-1}"
                case "$choice" in q | Q) echo "Cancelled; nothing changed." >&2; return 1 ;; esac
                if printf '%s' "$choice" | grep -Eq '^[0-9]+$'; then
                  if [ "$choice" -lt 1 ] || [ "$choice" -gt "$n" ]; then
                    echo "  Pick 1 to $n." >&2
                    continue
                  fi
                  choice="$(printf '%s\n' "$listed" | sed -n "${choice}p")"
                fi
              else
                printf 'Model id (q to cancel): ' >&2
                IFS= read -r choice || return 1
                case "$choice" in q | Q) echo "Cancelled; nothing changed." >&2; return 1 ;; esac
              fi
              printf '%s' "$choice" | grep -Eq '^[^[:space:]]+$' && break
              echo "  A model id has no spaces." >&2
            done
            models="$(jq -c --arg m "$choice" '[$m]' <<< '[]')"
          fi
          ;;
      esac
      cfg="$(config_load)" || return 1
      problem="$(config_key_rebind_problem "$name" "$url" "$cfg")"
      if [ -n "$problem" ] && [ -z "$new_key" ]; then
        _pide_err "$problem. Run without --model to enter the key, or remove the old key first: pide keys rm $name"
        return 1
      fi
      local new_cfg
      new_cfg="$(jq --arg n "$name" --arg url "$url" --arg api "$api" --argjson models "$models" '
        .providers[$n] = ({url: $url}
          + (if $api != "" then {api: $api} else {} end)
          + (if ($models | length) > 0 then {models: $models} else {} end))' <<< "$cfg")" || return 1
      config_check "$new_cfg" || { new_key=""; return 1; }
      if [ -n "$new_key" ]; then
        # Stored only once the new configuration is known to be valid.
        config_store_key "$name" "$new_key" || { new_key=""; return 1; }
        new_key=""
        stored=1
      fi
      if ! _config_save <<< "$new_cfg"; then
        # Fail closed: a new key never stays behind for the old host.
        [ "$stored" = 0 ] || security delete-generic-password -s "pide.$name" > /dev/null 2>&1 || true
        return 1
      fi
      [ "$stored" = 0 ] || echo "Stored the key as pide.$name in the Keychain."
      if [ "$stored" = 1 ]; then
        echo "Added provider $name. Make it active: pide provider use $name"
      else
        echo "Added provider $name. Store its key: pide keys set $name; make it active: pide provider use $name <model>"
      fi
      ;;
    models)
      name="${1:-}"
      [ -n "$name" ] || { _pide_err "usage: pide provider models <name>"; return 2; }
      cfg="$(config_load)" || return 1
      jq -e --arg n "$name" '.providers[$n]' > /dev/null <<< "$cfg" || { _pide_err "no provider $name"; return 1; }
      local key=""
      key="$(security find-generic-password -s "pide.$name" -w 2> /dev/null)" || key=""
      config_fetch_models "$(jq -r --arg n "$name" '.providers[$n].url' <<< "$cfg")" \
        "$(jq -r --arg n "$name" '.providers[$n].api // "openai-completions"' <<< "$cfg")" "$key" || return 1
      ;;
    use)
      name="${1:-}"
      [ -n "$name" ] || { _pide_err "usage: pide provider use <name> [model]"; return 2; }
      cfg="$(config_load)" || return 1
      jq -e --arg n "$name" '.providers[$n]' > /dev/null <<< "$cfg" ||
        { _pide_err "no provider $name (have: $(config_providers <<< "$cfg" | tr '\n' ' '))"; return 1; }
      local model="${2:-}"
      [ -n "$model" ] || model="$(jq -r --arg n "$name" '(.providers[$n].models // [])[0] // empty' <<< "$cfg")"
      [ -n "$model" ] || { _pide_err "provider $name lists no models: pide provider use $name <model>"; return 2; }
      jq --arg n "$name" --arg m "$model" '.provider = $n | .model = $m' <<< "$cfg" | _config_save || return 1
      echo "Active: $name / $model"
      ;;
    rm)
      name="${1:-}"
      [ -n "$name" ] || { _pide_err "usage: pide provider rm <name>"; return 2; }
      cfg="$(config_load)" || return 1
      [ "$(config_get .provider <<< "$cfg")" != "$name" ] ||
        { _pide_err "$name is the active provider; pide provider use another one first"; return 1; }
      jq -e --arg n "$name" '.providers[$n]' > /dev/null <<< "$cfg" || { _pide_err "no provider $name"; return 1; }
      jq --arg n "$name" 'del(.providers[$n])' <<< "$cfg" | _config_save || return 1
      # Its key goes too, so a later provider of that name cannot inherit it.
      if security delete-generic-password -s "pide.$name" > /dev/null 2>&1; then
        echo "Removed provider $name and its Keychain key pide.$name."
      else
        echo "Removed provider $name."
      fi
      ;;
    -h | --help | help)
      echo "usage: pide provider [list] | add <name> --url URL [--api API] [--model ID]... | models <name> | use <name> [model] | rm <name>"
      ;;
    *) _pide_err "unknown provider command: $cmd"; return 2 ;;
  esac
}

# Model ids an endpoint offers, one per line (GET <url>/models, the OpenAI
# list format; Anthropic: <url>/v1/models). The key goes to curl through a
# file descriptor, never argv. On failure, prints why and what to check on
# stderr, and returns 1 (no answer / HTTP error) or 3 (no models listed).
config_fetch_models() { # <url> <api> <key>
  local url="${1%/}" api="$2" key="$3" murl hdr out code body proto="=https,http"
  if [ -n "$key" ]; then
    # A key is sent only over https (PIDE_ALLOW_HTTP=1: tests, a trusted LAN proxy).
    case "$url" in
      https://*) proto="=https" ;;
      *)
        if [ "${PIDE_ALLOW_HTTP:-0}" != 1 ]; then
          echo "  Not sending the API key over plain http ($url). Use an https URL." >&2
          return 1
        fi
        ;;
    esac
  fi
  case "$api" in
    anthropic-messages)
      murl="$url/v1/models"
      hdr="anthropic-version: 2023-06-01"
      [ -z "$key" ] || hdr="$hdr"$'\n'"x-api-key: $key"
      ;;
    *)
      murl="$url/models"
      hdr=""
      [ -z "$key" ] || hdr="Authorization: Bearer $key"
      ;;
  esac
  out="$(/usr/bin/curl -sS --proto "$proto" --max-time 20 -w '\n%{http_code}' -H @<(printf '%s\n' "$hdr") "$murl" 2>&1)" || true
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  case "$code" in
    200)
      # Ids with control characters (terminal escapes) are dropped.
      if ! jq -r '.data[]?.id | strings | select(test("[[:cntrl:]]") | not)' <<< "$body" 2> /dev/null | sort -u | grep .; then
        echo "  $murl answered, but listed no models." >&2
        return 3
      fi
      ;;
    401 | 403)
      echo "  The server refused the key (HTTP $code from $murl). Check the API key." >&2
      return 1
      ;;
    404)
      echo "  No model list at $murl (HTTP 404). The base URL is the part before" >&2
      echo "  /chat/completions; for most servers it ends with /v1." >&2
      return 1
      ;;
    000 | "")
      echo "  Could not reach $murl: $(printf '%s' "$body" | head -1 | sed 's/^curl: ([0-9]*) //' | LC_ALL=C tr -cd '\40-\176')" >&2
      echo "  Is the server running, and is the URL right?" >&2
      return 1
      ;;
    *)
      echo "  HTTP $code from $murl: $(printf '%s' "$body" | head -c 200 | LC_ALL=C tr -cd '\40-\176')" >&2
      return 1
      ;;
  esac
}

# Store <key> as Keychain item pide.<provider>. The value goes to security on
# stdin (its -i command mode), never in argv; a value that mode cannot quote
# falls back to security's own hidden prompt.
config_store_key() { # <provider> <key>
  local provider="$1" key="$2"
  case "$key" in
    *'"'* | *\\* | *$'\n'*)
      echo "Paste the key once more at security's prompt (input is hidden)." >&2
      security add-generic-password -U -s "pide.$provider" -a pide -l "pide $provider API key" -w
      return
      ;;
  esac
  printf 'add-generic-password -U -s "pide.%s" -a pide -l "pide %s API key" -w "%s"\n' \
    "$provider" "$provider" "$key" | security -i > /dev/null
  # security -i exits 0 even when a command fails: read the value back.
  [ "$(security find-generic-password -s "pide.$provider" -w 2> /dev/null)" = "$key" ] || {
    _pide_err "could not store the key as pide.$provider in the Keychain"
    return 1
  }
}

# Why the Keychain key pide.<name> must not be used for <url>, or nothing. A
# stored key belongs to the host it was entered for: when <name> has a key but
# is new in <cfg> or pointed elsewhere, the caller needs a new key (stored
# before the configuration changes) or another name. Fails closed.
config_key_rebind_problem() { # <name> <url> <cfg-json or empty>
  local name="$1" url="$2" cfg="${3:-null}" old rc=0
  security find-generic-password -s "pide.$name" > /dev/null 2>&1 || rc=$?
  case "$rc" in
    0) ;;
    44) return 0 ;; # errSecItemNotFound: no key to misbind
    *) echo "cannot check the Keychain for pide.$name (security exit $rc)"; return 0 ;;
  esac
  old="$(jq -r --arg n "$name" '.providers[$n].url // empty' <<< "$cfg" 2> /dev/null)" || old=""
  [ "$old" != "$url" ] || return 0
  if [ -n "$old" ]; then
    echo "pide.$name in the Keychain holds the key for $old, not $url"
  else
    echo "a Keychain key pide.$name exists from before; it is not known to belong to $url"
  fi
}

# Why <name> cannot be used for <url>, or nothing: anthropic and openai are
# Pi's built-in providers and stay bound to their official hosts.
config_name_problem() { # <name> <url>
  case "$1:${2%/}" in
    anthropic:https://api.anthropic.com | openai:https://api.openai.com/v1) ;;
    anthropic:* | openai:*) echo "$1 is reserved for the official $1 API; pick another name" ;;
    *) printf '%s' "$1" | grep -Eq '^[a-z][a-z0-9]*(-[a-z0-9]+)*$' \
         || echo "use lower-case letters, digits and -, starting with a letter" ;;
  esac
}

# A provider name from a URL: the first label of the host, lower-case; never
# a reserved name (anthropic.example.com gives anthropic-custom).
config_name_from_url() { # <url>
  local h
  h="$(printf '%s' "$1" | sed -E 's#^[a-zA-Z]+://##; s#[:/].*$##; s#\..*$##' | tr '[:upper:]_' '[:lower:]-')"
  h="$(printf '%s' "$h" | sed -E 's/[^a-z0-9-]//g; s/^[^a-z]+//; s/-+$//')"
  case "$h" in anthropic | openai) h="$h-custom" ;; esac
  printf '%s' "${h:-custom}"
}

# Normalise what a user pastes as a base URL: trim, drop a trailing slash and
# a trailing /chat/completions or /models.
config_normalize_url() { # <url>
  printf '%s' "$1" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s#/+$##; s#/(chat/completions|completions|models)$##'
}

# Why a URL cannot be used, or nothing when it can.
config_url_problem() { # <url>
  local url="$1" host
  case "$url" in
    *@*)
      echo "the URL must not contain user:password@; the installer asks for the key separately"
      return
      ;;
  esac
  case "$url" in
    https://*) ;;
    http://*)
      if [ "${PIDE_ALLOW_HTTP:-0}" != 1 ]; then
        echo "use https://: over http:// the API key and your code travel unencrypted (PIDE_ALLOW_HTTP=1 overrides)"
        return
      fi
      ;;
    *) echo "it must start with https://"; return ;;
  esac
  host="$(printf '%s' "$url" | sed -E 's#^[a-z]+://##; s#/.*$##')"
  case "${host%%:*}" in
    localhost | *.local | *.internal | *.lan)
      echo "$host is on your machine or local network; the sandbox only reaches public hosts (see README, Known limits)"
      return
      ;;
  esac
  if ! printf '%s' "$host" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+(:[0-9]{1,5})?$'; then
    echo "$host is not a host name pide can allow (a public name like api.example.com, optionally :port)"
  fi
}
