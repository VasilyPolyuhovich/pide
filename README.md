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
(then store the key: `pide keys set runpod`; `pide keys list` shows what is stored).

Everything goes into `~/.pide` and one link `~/.local/bin/pide`.
Your own `~/.pi` and `~/.config` are not touched.

## Use

```sh
cd ~/code/my-project
pide                 # Pi TUI inside the sandbox
pide --print "..."   # one-shot
```

`pide` refuses to start in your home directory (or `~/.pide`, `~/Library`,
`~/.local`, `~/.config`): the agent may write anywhere in the directory it starts in.

### Project trust

Project-local Pi files (`.pi/settings.json`, `.pi/extensions`, packages,
`.agents/skills`) load only in trusted projects. Trust is decided outside the
sandbox, so the agent cannot grant it to itself:

```sh
pide trust              # shows what the project would load, asks, saves
pide trust --list
pide untrust [dir]
pide -a                 # trust for this one run only
```

## Skills and project setup

pide ships curated skills (`skills/`): `python-dev`, `typescript-dev`,
`markdown-docs`, `code-review`, `safe-fs`, `planning`. Pi lists them to the
model and loads one when a task matches; force one with `/skill:<name>`.
Your own skills go in `~/.pide/agent/skills/<name>/SKILL.md` (added outside
the agent; the sandbox cannot write there).

Start a project with agent instructions:

```bash
cd ~/code/my-app
pide init python      # or: pide init typescript
```

This writes `AGENTS.md` and `.markdownlint-cli2.jsonc` and never overwrites
existing files. Project memory (`memory_write`) is kept in
`.agents/memory/`, next to the code.

## Your own extensions

```bash
pide new-extension my-guard        # in ~/.pide/agent/extensions/my-guard
```

creates a working Pi extension (a tool and a `tool_call` guard) with its
logic in `lib.ts` and tests in `lib.test.ts`
(`~/.pide/toolchain/bin/node --test`). Pi loads it at the next start. The
agent cannot write that directory, so only you add extensions.
`--dir <parent>` creates it elsewhere, for example in a repository.

## Known limits (MVP)

- **Git remotes:** `git clone`, `git init`, `push` and `pull` do not work inside
  `pide` (no write to `.git/config`, no network to git hosts). Run them in a
  normal terminal; `git add/commit/diff/log` work inside.
- **Settings do not persist:** `/model`, `/settings` and Pi's trust prompt cannot
  save (the agent config is read-only). Change the default model with
  `./install.sh --model-id ...`.
- **Model on a private network** (LAN, Tailscale, `localhost`) is blocked by the
  sandbox; the model host must have a public address (RunPod proxy works).
- **Other Python versions:** uv cannot download interpreters inside the
  sandbox; projects use the toolchain Python 3.13.
- **API key in the environment:** see below.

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

## Documentation

- [Architecture](docs/ARCHITECTURE.md): layout, start-up, layers
- [Security](docs/SECURITY.md): what is protected, how, known limits
- [Extending](docs/EXTENDING.md): skills, extensions, packages, policy, profiles
- [Updating](docs/UPDATING.md): bumping tools and packages
- [Testing](docs/TESTING.md), [Decisions](docs/DECISIONS.md), [Progress](docs/PROGRESS.md)

## Uninstall

```sh
./install.sh --uninstall
```

Docs: [DECISIONS](docs/DECISIONS.md) · [PLAN](docs/IMPLEMENTATION_PLAN.md) · [TESTING](docs/TESTING.md). License: MIT.
