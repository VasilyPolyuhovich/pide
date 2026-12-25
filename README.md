# pide — a sandboxed AI coding agent for your Mac

**Let an AI agent work on your code without handing it your whole computer.**

pide sets up the [Pi coding agent](https://github.com/earendil-works/pi)
on macOS so that it always runs inside an operating-system sandbox. The agent
can read and change the project you start it in, run your tests and install
packages. It cannot read your SSH keys, cloud credentials or `.env` files,
write outside the project, or send data anywhere but your model provider and
the package registries. This holds for every program it starts, not only for
the agent itself.

One command installs everything, with pinned versions. Bring your own model:
any OpenAI-compatible API (vLLM, llama.cpp server, LiteLLM, OpenRouter, a
proxy in front of one of them), Anthropic or OpenAI. The installer asks for
the base URL and key, then lets you pick from the models the endpoint offers.

```sh
git clone https://github.com/VasilyPolyuhovich/pide.git && cd pide
./install.sh                          # asks for the endpoint URL and key, lists its models
cd ~/code/my-project && pide          # Pi, inside the sandbox
```

## What you get

- **A sandbox the agent cannot talk its way out of.** It is enforced by macOS
  (Seatbelt, through Anthropic's [sandbox-runtime](https://github.com/anthropics/sandbox-runtime)),
  not by asking the model to behave. There is no unsandboxed mode.
- **Your API key stays out of the agent's reach.** Keys live in the macOS
  Keychain. Inside the sandbox the agent sees only a placeholder; the real key
  is added on the way out, and only on requests to that key's own provider.
- **A capable agent, ready to use:** symbol-level edits with type-checker
  feedback for Python and TypeScript, plan mode, subagents in separate git
  worktrees, a todo list, project memory and curated skills (Python,
  TypeScript, Markdown, code review, planning).
- **A second line of rules** for what the sandbox does not cover:
  `sudo`, `rm -rf ~` and similar are refused, `git push` and `git reset --hard`
  need your approval, and every shell command is written to an audit log.
- **Nothing hidden on your machine.** Everything lives in `~/.pide`;
  `./install.sh --dry-run` shows each step first; `./install.sh --uninstall`
  removes exactly what was installed. Your own `~/.pi` and `~/.config` are not touched.
- **Tested on real Macs.** Every change runs a full install, sandbox-escape
  tests and agent sessions against a mock model on GitHub's macOS 15 and
  macOS 26 machines.

## Honest limits

- **Early version (MVP).** It works and is tested, but expect rough edges.
- **macOS 15 or later on Apple silicon.** Intel Macs are not tested; Linux and
  Windows are not supported.
- **The project folder is fully writable by the agent.** pide protects
  everything around your project, not the project itself. Use git, and
  review what the agent changed.
- **Some work stays in your normal terminal:** `git clone`, `push` and `pull`;
  models on a private network (LAN, Tailscale, `localhost`) are blocked by the sandbox.
- **What the agent reads can reach your model provider.** That is inherent to
  using a remote model; the sandbox only makes sure it goes nowhere else.
- **Key masking relies on an experimental sandbox-runtime feature.** If it gets
  in the way, `pide config set mask-keys off` passes the key in plain form
  (the network rules still limit where it can go).

---

## For advanced users

### Install options

```sh
./install.sh --dry-run        # every step and its source; changes nothing
./install.sh --yes --url https://api.example.com/v1 --model <id> [--name <provider>]
                              # key from $PIDE_API_KEY, or later: pide keys set
                              # without --model, the error lists the endpoint's models
                              # https only: a key is never sent over plain http
                              # (PIDE_ALLOW_HTTP=1 overrides, e.g. a trusted LAN proxy)
pide doctor                   # checks every requirement R1–R9 by name
./install.sh --uninstall      # removes ~/.pide, the link and the dirs it created
```

Re-running `install.sh` is safe: it reports `0 changes` when nothing is out
of date. Requirements: macOS 15+, Xcode Command Line Tools, `jq` (ships with
macOS 15). No Homebrew needed: the toolchain comes from a pinned,
checksum-verified [mise](https://mise.jdx.dev) release.

### Daily use

```sh
pide                          # interactive TUI
pide --print "fix the failing test in tests/test_api.py"
pide --profile strict         # one run with the strict sandbox profile
pide init python              # AGENTS.md + markdownlint config (or: typescript)
```

`pide` refuses to start in your home directory, `~/.pide`, `~/Library`,
`~/.local` or `~/.config`: the agent may write anywhere in the directory it
starts in.

### Configuration: one file

Everything you can change is in `~/.pide/pide.json`. At every start pide
generates Pi's model files and the sandbox policy from it; the agent cannot
edit it.

```sh
pide config                                     # what is configured, which keys are stored
pide provider add anthropic                     # anthropic and openai are known
pide provider add qwen --url https://abc-8000.proxy.runpod.net/v1   # asks the key, lists models
pide provider models qwen                       # the models an endpoint offers
pide keys set anthropic                         # Keychain item pide.anthropic
pide provider use anthropic claude-sonnet-5-5   # the active provider and model
pide config set profile strict
pide config set mask-keys off                   # or: on (the default)
pide config edit                                # $EDITOR; checked before it is saved
```

Several providers can be configured, one is active. Pi's `/model` switches
between them inside a session. Each key is injected only at its own
provider's host. A provider on plain `http://` is reachable, but its key is
not masked (and `pide doctor` says so).

### Project trust

Project-local Pi files (`.pi/settings.json`, `.pi/extensions`, packages,
`.agents/skills`) are code the agent would run. They load only in projects
you trust, and trust is decided outside the sandbox, so the agent cannot
grant it to itself:

```sh
pide trust              # shows what the project would load, asks, saves
pide trust --list
pide untrust [dir]
pide -a                 # trust for this one run only
```

### How it works

```text
pide   (outside the sandbox: reads pide.json, the Keychain, trust decisions;
  │     renders the srt policy = base + profile + provider hosts)
  └─ srt   (Seatbelt profile + filtering proxy)
       └─ Pi, its packages and every child process (bash, node, python, git, LSP)
            files:   project rw, $TMPDIR rw, ~/.pide/state rw; the rest ro or denied
            network: provider hosts + npm/PyPI only; private addresses blocked
            keys:    placeholders; the proxy swaps in the real key per host
```

| Layer | What it does | Where |
|---|---|---|
| OS sandbox (srt) | File and network rules for the whole process tree; denies `~/.ssh`, Keychains, cloud credentials, `.env*`, `*.pem`, `*.key`, git hooks, `.git/config` and agent config; blocks private address ranges | `config/sandbox/base.json`, `lib/sandbox.sh` |
| Profiles | `default`: provider hosts + npm/PyPI. `strict`: provider hosts only; `.github`, CI and editor configs, `.envrc` read-only | `config/profiles/` |
| Key masking | srt `credentials` with TLS termination for provider hosts only; registries keep end-to-end TLS | `lib/sandbox.sh`, `lib/config.sh` |
| Permission rules | `pi-permission-system`: deny `sudo`, `rm -rf /*`, `rm -rf ~*` and `.env`/`.pem`/`.key` paths; ask for `git push`, `git reset --hard`, `git clean` and paths outside the project | `config/permissions/config.json` |
| Env scrub | Removes provider keys from every command the agent runs | `extensions/src/env-scrub.ts` |
| Audit | One JSONL per session in `~/.pide/state/audit` (0600), blocked calls included, plus the macOS unified log | `extensions/src/audit-log.ts` |
| Project trust | Project-local Pi code loads only after `pide trust` | `lib/trust.sh` |

### What is installed (all pinned)

| Component | Version |
|---|---|
| Pi (`@earendil-works/pi-coding-agent`) | 1.10.0 |
| sandbox-runtime (`@anthropic-ai/sandbox-runtime`) | 0.0.84 |
| AFT (`@cortexkit/aft-pi`): symbol-level edits, LSP diagnostics | 0.74.0 |
| Permission rules (`@gotgenes/pi-permission-system`) | 54.1.0 |
| Plan mode (`@narumitw/pi-plan-mode`) | 0.67.0 |
| Subagents (`pi-subagents`) | 0.90.0 |
| Todo (`@juicesharp/rpiv-todo`) | 2.16.0 |
| Memory (`@seangle/pi-remember`) | 0.6.1 |
| pyright / typescript-language-server / TypeScript | 1.1.414 / 6.1.0 / 6.0.3 |
| Node / Python / uv / ruff / ripgrep / fd | 24.24.0 / 3.13.13 / 0.14.0 / 0.17.8 / 16.0.0 / 10.5.2 |
| prettier / markdownlint-cli2 | 3.10.3 / 0.25.0 |

Supply chain: `toolchain/mise.lock` and `toolchain/package-lock.json` carry
checksums; packages install with `npm ci --ignore-scripts` (no install
scripts run); every locked npm package has a review entry in
`security/package-reviews.json`; CI runs `scripts/check-pins.sh`,
`scripts/check-reviews.sh` and `npm audit signatures`. Pi runs with
`PI_OFFLINE=1` and AFT with LSP auto-install off, so nothing is downloaded at
run time.

### Skills, memory and extensions

- **Skills:** `python-dev`, `typescript-dev`, `markdown-docs`, `code-review`,
  `safe-fs`, `planning`. Pi loads one when a task matches; force one with
  `/skill:<name>`. Add your own in `~/.pide/agent/skills/<name>/SKILL.md`.
- **Security pack** (vendored from
  [wshobson/agents](https://github.com/wshobson/agents), MIT, pinned to a
  reviewed commit in `security/vendored-content.json`):
  - skills: `binary-analysis-patterns`, `memory-forensics`,
    `anti-reversing-techniques`, `protocol-reverse-engineering`,
    `stride-analysis-patterns`, `attack-tree-construction`,
    `threat-mitigation-mapping`, `security-requirement-extraction`,
    `sast-configuration`, `connectivity-triage`, `incident-runbook-templates`,
    `postmortem-writing`, `mtls-configuration`;
  - subagents (pi-subagents): `malware-analyst`, `reverse-engineer`,
    `firmware-analyst`, `security-auditor`, `threat-modeling-expert`,
    `incident-responder`, `network-engineer`. They use your active model and
    may only read, search and run commands (no edit or write tools), inside
    the same sandbox. Ask for one by name: "use malware-analyst to triage
    sample.bin".
  - CI fails if a vendored file differs from the reviewed one
    (`scripts/check-vendored.sh`); updating goes through
    `scripts/vendor_security_pack.py` and a new review.
- **Memory:** project memory in `<project>/.agents/memory/` (next to the code,
  reviewable in git); global memory in `~/.pide/state/memory`.
- **Extensions:** `pide new-extension my-guard` scaffolds a working Pi
  extension (a tool and a `tool_call` guard) with tests, in
  `~/.pide/agent/extensions` (or `--dir <parent>`). The agent cannot write
  that directory, so only you add extensions.

### Tests

| Suite | What it proves |
|---|---|
| `tests/bats` (unit) | Launcher, policy rendering, configuration, installer dry run, uninstall, supply-chain checks |
| `tests/sandbox/escape.bats` | Real srt on macOS: denied reads and writes, also from grandchild processes; blocked network and private addresses; Keychain; key placeholder |
| `tests/sandbox/runtime.bats` | TUI under the sandbox, unified-log audit, host AFT daemon unreachable |
| `tests/smoke` | Pi sessions against a mock model with zero unexpected sandbox violations: tools, AFT edits with diagnostics, audit, plan mode, subagents and memory, key masking over HTTPS |
| CI install job | Fresh install in a scratch HOME → doctor → re-run with `0 changes` and identical files → uninstall leaves the home as it was |

Not covered by CI: the interactive TUI at full size, Keychain GUI prompts,
real models and Intel Macs ([docs/TESTING.md](docs/TESTING.md)).

### Known limits in detail

- **Git remotes:** `git clone`, `git init`, `push` and `pull` do not work
  inside `pide` (no write to `.git/config`, no network to git hosts). Run them
  in a normal terminal; `git add/commit/diff/log` work inside.
- **Settings do not persist from inside Pi:** `/model`, `/settings` and Pi's
  trust prompt cannot save (the agent config is read-only). Use
  `pide provider use` and `pide trust`.
- **Private-network models** are blocked by design (the sandbox denies private
  address ranges); the model host needs a public address (the RunPod proxy works).
- **Other Python versions:** uv cannot download interpreters inside the
  sandbox; projects use the toolchain Python 3.13.

### Documentation

- [Architecture](docs/ARCHITECTURE.md): layout, start-up, environment, layers
- [Security](docs/SECURITY.md): threat model, what is enforced where, known gaps
- [Extending](docs/EXTENDING.md): skills, extensions, packages, policy, profiles
- [Updating](docs/UPDATING.md): bumping tools and packages
- [Testing](docs/TESTING.md) · [Decisions](docs/DECISIONS.md) · [Progress](docs/PROGRESS.md)

License: [MIT](LICENSE).
