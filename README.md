# pide — Pi Dev Environment

`./install.sh` turns a Mac (macOS 15+) into a workstation for the
[Pi coding agent](https://github.com/earendil-works/pi-coding-agent) that always
runs inside a sandbox. Start it with `pide`.

**Status:** MVP. See [docs/PROGRESS.md](docs/PROGRESS.md).

## Install

```sh
git clone https://github.com/VasilyPolyuhovich/pide.git
cd pide
./install.sh --dry-run          # show what would happen, change nothing
./install.sh                    # asks for the vLLM host, model id and API key
```

Non-interactive: `./install.sh --yes --model-host abc-8000.proxy.runpod.net --model-id Qwen/Qwen3-Coder`
(then store the key: `security add-generic-password -s pide.runpod -a pide -U -w`).

Everything goes into `~/.pide` and one link `~/.local/bin/pide`.
Your own `~/.pi` and `~/.config` are not touched.

## Use

```sh
cd ~/code/my-project
pide                 # Pi TUI inside the sandbox
pide --print "..."   # one-shot
```

## What you get

- Pi 1.10.0 with: permission system (allow/ask/deny for tools and bash),
  AFT (symbol-level edits + LSP diagnostics; Python via pyright, TS via
  typescript-language-server), memory (pi-remember), subagents, plan mode, todo.
- Locked toolchain: Node 24, Python 3.13, uv, ruff, ripgrep, fd, prettier,
  markdownlint (`toolchain/mise.lock`, `toolchain/package-lock.json`, all with checksums).
- Sandbox (srt / Seatbelt): no reads of `~/.ssh`, Keychains, cloud credentials,
  `.env*`, `*.pem`, `*.key`; writes only to the project, `$TMPDIR` and pide's
  state; no writes to git hooks, `.git/config` or agent config; network only to
  the model host and package registries.
- API key in the Keychain (`pide.runpod`), given to Pi at launch.
  Known limit: commands inside the sandbox can read it from the environment;
  the network allowlist limits where it can go ([DECISIONS §4.3](docs/DECISIONS.md)).

## Uninstall

```sh
./install.sh --uninstall
```

Docs: [DECISIONS](docs/DECISIONS.md) · [PLAN](docs/IMPLEMENTATION_PLAN.md) · [TESTING](docs/TESTING.md). License: MIT.
