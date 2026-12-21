# Task: Reproducible Pi-based AI coding environment installer for macOS

## 0. How to work on this task (read first)

- **Plan before code.** Do not write implementation code until the plan from Phase 0 is approved by me.
- Follow official documentation and best practices for every tool. When a fact matters (package name, version, flag, config key), verify it from the official source (README, docs, npm, GitHub) instead of relying on memory. Cite the source in `docs/DECISIONS.md`.
- Ask me before any decision that is hard to reverse or where two options are equally reasonable.
- **Do not run the real installer on my machine** while developing. Use `--dry-run` locally; real installs only in CI (macOS runner) or in a disposable macOS VM (e.g. Tart on Apple Silicon).
- Small, focused commits with clear messages. All code, comments and documentation in English.

## 1. Goal

Create a Git repository that turns any Mac into a ready-to-use, hardened AI coding workstation built on the **Pi coding agent** (`@earendil-works/pi-coding-agent`). Workflow for the user:

```sh
git clone <repo> && cd <repo> && ./install.sh
```

After that, `pi` (or a wrapper command, name to be proposed) starts with the curated configuration, extensions, skills, guardrails and model providers already set up.

## 2. Target environment

- macOS on Apple Silicon (primary) and Intel (best effort). Minimum macOS version: propose and justify.
- Primary languages for agent work: **Python** and **TypeScript**.
- Models:
  - Self-hosted open-weight model served by **vLLM on RunPod** (OpenAI-compatible endpoint, API key or Tailscale-only access).
  - Optional cloud providers (Anthropic, OpenAI) via API key.
  - Secrets are **never** stored in the repo or plain-text config. Use macOS Keychain (`security` CLI) or an equivalent, injected at launch.

## 3. Functional requirements

| # | Requirement | What it means here |
|---|---|---|
| R1 | Python & TS development | Toolchains, LSP servers, linters, formatters, test runners available to the agent |
| R2 | Rich code tooling | Symbol-level / AST-aware read, search, navigation and editing instead of plain text line replacement; LSP diagnostics after edits |
| R3 | Guardrails | Approval prompts for risky actions, protected paths, configurable policies per project |
| R4 | Controlled system calls | OS-level sandbox for the agent and every process it spawns; filesystem and network allow/deny lists; audit log of executed commands |
| R5 | Markdown & filesystem work | Reliable work with `.md` docs (read, write, lint, structure) and safe filesystem operations inside the workspace |
| R6 | Efficient memory | Local-first, plain-file or SQLite persistent memory across sessions; project-scoped by default; no cloud sync by default; bounded context cost |
| R7 | Skills | Agent Skills (`SKILL.md`) support; repo ships a curated skills set; easy to add own skills |
| R8 | Agentic development | Subagents / parallel tasks, planning mode or equivalent, todo tracking, checkpoints / undo |
| R9 | Plugins & extensions | Install third-party Pi packages, adapt them, and develop own extensions (TypeScript) from a template inside this repo |

## 4. Phase 0 — Research & decision (deliverable: `docs/DECISIONS.md`, then STOP for approval)

### 4.1 Evaluate the base

Compare and recommend one:

1. **Upstream Pi + curated, version-pinned Pi packages** (preferred hypothesis: stays close to upstream, every component replaceable).
2. **oh-my-pi (`omp`, can1357/oh-my-pi)** — a "batteries-included" fork (hash-anchored edits, LSP, AST edits, subagents, memory, skills). Check: sandbox/approval story, compatibility with upstream Pi packages, maintenance cadence, open issues, license.
3. **Other Pi distributions you find** (e.g. Omegon) — check license (BSL vs MIT/Apache), maturity, install trust model.

Criteria: coverage of R1–R9, security model, maintenance activity, license, upgrade path, lock-in, complexity.

### 4.2 Evaluate components (if option 1)

For each requirement, shortlist 1–3 candidates, check source, license, last release, downloads, compatibility with the current Pi version, and overlaps/conflicts. Starting candidates (verify, do not trust blindly):

- **R2 code tooling:** `@cortexkit/aft-pi` (AFT: tree-sitter + LSP, replaces read/write/edit/grep), `@mrclrchtr/supi-code-intelligence`, `pi-lsp-extension`. Note: AFT replaces the built-in `edit`, so do **not** combine it with other edit replacements (`pi-better-edit`, `anchor-edit`).
- **R3/R4 sandbox & permissions:** `pi-sandbox`, `@nqbao/pi-sandbox`, `pi-better-sandbox`, `@xzzpig/pi-sandbox`, Pi's official `examples/extensions/sandbox` (uses `@anthropic-ai/sandbox-runtime`).
  - Important: in-process sandbox extensions only cover what they wrap; child processes spawned by other extensions may escape. Design **defense in depth**: an outer `sandbox-exec` (Seatbelt) profile that launches the whole Pi process, plus an in-agent permission/approval extension. Evaluate tools like `bkircher/seatbelt` for the outer layer.
- **R6 memory:** plain-file / SQLite local-first options from the Pi package catalog (e.g. `@seangle/pi-remember`); compare with native project context (`AGENTS.md`). Reject anything that requires a cloud service by default.
- **R7/R8 skills & agentic:** Pi native skills support; subagent packages; `pi-code` (reads `.claude/` config, adds todo, checkpoints, memory, subagents) — check overlap with other choices.
- **R5 markdown:** built-in tools + a docs skill + markdown linting (e.g. `markdownlint-cli2`) and formatting (e.g. `prettier`).

Output of Phase 0: a component matrix (requirement → chosen component → version → license → why → alternatives rejected), risks, and the proposed repo layout. **Stop and wait for my approval.**

## 5. Phase 1 — Implementation (after approval)

### 5.1 Installer properties

- `install.sh` is **idempotent**, re-runnable, and supports `--dry-run`, `--yes` (non-interactive), `--profile <name>`, `--uninstall`.
- Bash with `set -euo pipefail`; passes `shellcheck`.
- Checks prerequisites (Xcode CLT, Homebrew) and explains what it installs before doing it.
- System dependencies via a `Brewfile` (e.g. node or a version manager, ripgrep, fd, ast-grep, git, uv, jq — finalize in Phase 0).
- Language tooling pinned: Python (uv-managed), Node/TS, pyright, typescript-language-server, ruff, eslint, prettier.
- **All versions pinned** (Pi, every Pi package, npm deps, tools). Single source of truth: a lock/manifest file in the repo. No unpinned `curl | sh`; verify checksums where available.
- Backs up any existing `~/.pi` config before changing it; `--uninstall` restores it.
- Never writes secrets to disk in plain text; prompts to store keys in Keychain.
- Ends with `doctor` checks and a clear summary.

### 5.2 Suggested repo layout (adjust in Phase 0)

```
.
├── install.sh
├── uninstall.sh            # or install.sh --uninstall
├── bin/                    # wrapper launcher (sandboxed pi), doctor
├── Brewfile
├── versions.lock           # pinned versions + checksums
├── config/
│   ├── pi/settings.json    # global Pi settings template, pinned packages
│   ├── pi/models.*         # provider definitions (no secrets)
│   ├── sandbox/            # Seatbelt profile(s) + in-agent sandbox policy
│   └── profiles/           # e.g. default, strict, offline
├── skills/                 # curated SKILL.md skills
├── extensions/             # own Pi extensions (TypeScript) as a Pi package
│   └── template/           # scaffold for new extensions
├── templates/
│   ├── AGENTS.python.md
│   └── AGENTS.typescript.md
├── tests/                  # bats tests for installer, smoke tests
├── docs/
│   ├── DECISIONS.md
│   ├── ARCHITECTURE.md
│   ├── SECURITY.md         # threat model, sandbox design, package review policy
│   └── EXTENDING.md        # how to add/adapt skills, extensions, packages
└── .github/workflows/ci.yml
```

### 5.3 Security requirements

- Threat model in `docs/SECURITY.md`: prompt injection from repo content, malicious packages, secret exfiltration, destructive commands, network exfiltration.
- Default policy: workspace writable; `~/.ssh`, Keychain files, cloud credentials, `.env*`, `*.pem`, `*.key` not readable/writable by the agent; `.git/hooks` not writable; network restricted to an allowlist (model endpoint, package registries) with a profile to relax it.
- Third-party packages: reviewed, pinned, recorded with commit/version and reviewer note. Project-level packages load only for trusted projects.
- Audit log of executed shell commands per session in a local file.

### 5.4 Own extensions

- `extensions/` is a valid Pi package (manifest in `package.json`, `pi-package` keyword, host packages as `peerDependencies` per Pi docs).
- Include at least one useful example extension (e.g. command policy / audit log) and a scaffold script to create a new one.
- Document how to fork-and-adapt an existing third-party extension into this repo.

### 5.5 Testing & CI

- `shellcheck` and `bats` tests for the installer.
- GitHub Actions on a macOS runner: `--dry-run`, full install, `doctor`, `pi --version`, verify extensions/skills load, uninstall.
- Smoke test: a scripted non-interactive Pi run against a mock or cheap model that edits a sample Python and TS project and passes lint + tests.

## 6. Acceptance criteria

1. Fresh Mac (or VM): `git clone` + `./install.sh` produces a working environment with no manual steps except entering API keys.
2. Re-running `install.sh` changes nothing; `--uninstall` restores the previous state.
3. Every requirement R1–R9 maps to a documented, pinned component, verified by `doctor`.
4. Agent cannot read `~/.ssh` or write outside the workspace, including from spawned processes (proved by tests).
5. Agent can navigate and edit Python and TS code at symbol level and receives LSP diagnostics after edits.
6. Docs explain architecture, security model, updating pinned versions, and extending.
7. CI is green.

## 7. Out of scope (for now)

Linux/Windows support, Swift/Kotlin tooling, MCP servers, GUI/desktop clients, cloud memory services.
