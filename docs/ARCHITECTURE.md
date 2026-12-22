# Architecture

pide is a shell launcher and an installer around the
[Pi coding agent](https://github.com/earendil-works/pi-coding-agent). It adds
no agent logic of its own beyond two small Pi extensions; its job is to start
Pi with a fixed toolchain, a curated set of packages and a sandbox it cannot
leave.

## Layout on disk

Everything lives in `~/.pide`, plus one link `~/.local/bin/pide`.

| Path | What | Agent can write |
|---|---|---|
| `pide.json` | The user's configuration: providers, active model, profile, key masking (`pide config`, `pide provider`) | no |
| `share/` | Copy of this repo's `bin`, `lib`, `config`, `toolchain`, `extensions`, `skills`, `templates` | no |
| `toolchain/` | Node, Python, uv, ruff, ripgrep, fd (mise, locked); Pi, srt, Pi packages, language servers (npm, locked) | no |
| `agent/` | Pi's agent dir (`PI_CODING_AGENT_DIR`): `settings.json`, `models.json` (generated from `pide.json`), policy, `trust.json` | no (a few lock dirs and symlinks into `state/`) |
| `state/` | Sessions, audit logs, memory, AFT state, permission logs, subagent missions, Pi's model cache | yes |
| `cache/` | npm, uv, Python bytecode, AFT caches | yes |
| `worktrees/` | Git worktrees for subagents | yes |
| `config/` | `XDG_CONFIG_HOME` for tools (AFT config, empty npmrc) | no |

The project directory where `pide` starts is writable, except for the paths
in the policy (below).

## Start-up

`bin/pide` → `lib/launch.sh` (`pide_prepare`) → `srt --settings <file> -- pi`:

1. Subcommands that must run outside the sandbox are handled first and never
   start Pi: `trust`/`untrust`, `keys`, `doctor`, `init`, `new-extension`.
2. `pide_prepare` refuses to run in `$HOME`, its ancestors or config dirs,
   reads API keys from the macOS Keychain (`pide.<provider>`) into
   `PIDE_<PROVIDER>_API_KEY`, creates the state dirs and symlinks Pi's
   packages expect, and sets the environment (tool caches into `~/.pide`,
   `PI_OFFLINE=1`, `UV_PYTHON_DOWNLOADS=never`, ...).
3. `lib/sandbox.sh` renders the srt settings from
   `config/sandbox/base.json`, the profile (`config/profiles/<name>.json`) and
   the providers' hosts from `pide.json`, into a 0600 temp file.
4. srt (`@anthropic-ai/sandbox-runtime`) starts Pi under a Seatbelt profile
   with a filtering proxy; Pi and every process it starts stay inside.

## Environment set by `pide`

| Variable | Value | Why |
|---|---|---|
| `PI_CODING_AGENT_DIR` | `~/.pide/agent` | Pi's config, separate from your `~/.pi` |
| `PI_CODING_AGENT_SESSION_DIR` | `~/.pide/state/sessions` | Sessions in a writable place |
| `PI_OFFLINE` | `1` | No version checks or catalog refresh |
| `PIDE_<PROVIDER>_API_KEY` | from Keychain | Model key; a sentinel inside the sandbox (srt puts the real key back on requests to the model host); removed from agent commands |
| `PIDE_MASK_KEYS` | from `pide.json` | `0` turns key masking off for one run (`pide config set mask-keys off` to keep it off) |
| `XDG_CONFIG_HOME` | `~/.pide/config` | AFT config and other tool configs |
| `npm_config_cache`, `npm_config_userconfig` | `~/.pide/cache/npm`, `~/.pide/config/npmrc` | No access to your `~/.npmrc` |
| `UV_CACHE_DIR`, `UV_PYTHON_DOWNLOADS` | `~/.pide/cache/uv`, `never` | Cache in `~/.pide`; no Python downloads |
| `PYTHONPYCACHEPREFIX` | `~/.pide/cache/python` | Bytecode out of the read-only toolchain |
| `AFT_CACHE_DIR`, `AFT_STORAGE_DIR` | `~/.pide/cache/aft`, `~/.pide/state/aft` | AFT state |
| `REMEMBER_GLOBAL_DIR` | `~/.pide/state/memory` | Global memory |
| `PI_SUBAGENTS_WORKTREE_DIR` | `~/.pide/worktrees` | Subagent worktrees |
| `PIDE_AUDIT_DIR` | `~/.pide/state/audit` | Audit log |
| `PIDE_PROFILE` | from `pide.json` | Sandbox profile for one run (`--profile`) |

## Layers

| Layer | Component | Decides |
|---|---|---|
| Outer sandbox | srt (Seatbelt + HTTP/SOCKS proxy) | Which files can be read or written, which hosts can be reached. Applies to Pi itself and all children. |
| Policy | `@gotgenes/pi-permission-system` with `config/permissions/config.json` | Which tool calls run, ask or are refused (`sudo`, `rm -rf`, external paths, ...). Gives the model a reason. |
| Project trust | Pi `defaultProjectTrust: never` + `pide trust` | Whether project `.pi/` settings, extensions, packages and skills load. Decided outside the sandbox. |
| Key hygiene | `extensions/src/env-scrub.ts` | Removes `PIDE_*_API_KEY` from every command the agent runs. |
| Audit | `extensions/src/audit-log.ts` | One JSONL per session in `state/audit` (0600) plus the unified log (`pide-audit`). |

## Packages

Installed from `toolchain/package-lock.json` with `npm ci --ignore-scripts`
and listed in `agent/settings.json` as absolute paths (no runtime installs):
AFT (`@cortexkit/aft-pi`, edits and LSP diagnostics), permission system,
todo, plan mode, memory (`@seangle/pi-remember`), subagents, and pide's own
`extensions/`. Skills load from `share/skills` through the `skills` setting.

## Tests

- `tests/bats`: unit tests with a fake srt, fake Keychain and fake toolchain.
- `tests/sandbox`: escape tests and runtime checks against the real srt (CI).
- `tests/smoke`: real `pide --print` runs against a scripted mock model
  (`mock_llm.py`); every Seatbelt denial must be listed in
  `expected-violations.txt` with a reason.
- See [TESTING.md](TESTING.md).
