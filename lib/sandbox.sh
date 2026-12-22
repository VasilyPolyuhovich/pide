#!/bin/bash
# Render srt settings from the base policy and a profile.
#
#   sandbox_render <base.json> <profile.json> [model-host ...]
#
# Prints the srt settings JSON on stdout. A profile may only choose a network
# mode and add read/write denies; any other key is an error, so a profile can
# never loosen the base filesystem policy. Model hosts must be exact host names
# (optionally with :port), never wildcards. Requires jq (/usr/bin/jq on macOS 15+).
#
# Provider keys (PIDE_*_API_KEY) are masked (M10): inside the sandbox they
# hold a per-session sentinel; srt's proxy terminates TLS to the model
# host(s) only and puts the real value back on requests to them. Registries
# are tunnelled untouched. PIDE_MASK_KEYS=0 falls back to plain environment
# injection (the key then is readable inside the sandbox).

SANDBOX_HOST_RE='^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+(:[0-9]{1,5})?$'

sandbox_render() {
  local base="$1" profile="$2"
  shift 2

  local host hosts_json='[]'
  for host in "$@"; do
    if ! printf '%s' "$host" | grep -Eq "$SANDBOX_HOST_RE"; then
      echo "sandbox: model host must be an exact host name, got: $host" >&2
      return 1
    fi
    hosts_json="$(jq -c --arg h "$host" '. + [$h]' <<< "$hosts_json")"
  done

  local tmpdir="${TMPDIR:-}"
  tmpdir="${tmpdir%/}"
  case "$tmpdir" in
    /*) ;;
    *) echo "sandbox: TMPDIR must be an absolute path" >&2; return 1 ;;
  esac

  jq -n \
    --slurpfile base "$base" \
    --slurpfile profile "$profile" \
    --argjson hosts "$hosts_json" \
    --arg tmpdir "$tmpdir" \
    --arg mask "${PIDE_MASK_KEYS:-1}" '
    $base[0] as $b | $profile[0] as $p
    | (["description", "network", "extraDenyRead", "extraDenyWrite"]) as $allowed
    | ($p | keys - $allowed) as $unknown
    | if ($unknown | length) > 0 then
        error("unknown profile key(s): \($unknown | join(", "))")
      else . end
    | if ($p.network | IN("default", "model", "none") | not) then
        error("unknown network mode: \($p.network)")
      else . end
    | ($p.extraDenyRead // []) as $xr
    | ($p.extraDenyWrite // []) as $xw
    | if ([$xr[], $xw[]] | all(type == "string") | not) then
        error("extraDenyRead/extraDenyWrite must be arrays of strings")
      else . end
    | {
        allowPty: ($b.allowPty // false),
        filesystem: {
          denyRead: ($b.filesystem.denyRead + $xr),
          allowWrite: [$b.filesystem.allowWrite[] | if . == "$TMPDIR" then $tmpdir else . end],
          denyWrite: ($b.filesystem.denyWrite + $xw)
        },
        network: {
          allowedDomains: (
            if $p.network == "default" then $b.network.registries + $hosts
            elif $p.network == "model" then $hosts
            else [] end
          ),
          deniedDomains: [],
          deniedResolvedAddresses: $b.network.deniedResolvedAddresses
        }
      }
    | if $mask != "0" and ($hosts | length) > 0 and $p.network != "none" then
        .network.tlsTerminate = {
          excludeDomains: [.network.allowedDomains[] | select(. as $d | $hosts | index($d) | not)]
        }
        | .credentials = {
            envVars: [("PIDE_RUNPOD_API_KEY", "PIDE_ANTHROPIC_API_KEY", "PIDE_OPENAI_API_KEY")
              | {name: ., mode: "mask", injectHosts: ($hosts | map(sub(":[0-9]+$"; "")) | unique)}]
          }
      else . end
  '
}
