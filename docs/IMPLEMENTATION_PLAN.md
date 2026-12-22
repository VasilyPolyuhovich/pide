# pide — Pi Dev Environment Installer: Implementation Plan (rev. 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Progress is mirrored in `docs/PROGRESS.md`.

**Goal:** `git clone <repo> && cd <repo> && ./install.sh` turns a Mac into a hardened Pi coding workstation started with `pide`.

**Architecture:** A bash 3.2 installer (idempotent, `--dry-run`) installs a locked toolchain (`mise.lock` + `package-lock.json`), renders Pi config into an isolated, read-only agent dir and installs `pide`. `pide` reads keys from Keychain and runs Pi inside `srt` (Seatbelt + allowlist proxy; credential masking deferred to M10). Inside, `pi-permission-system` gates tool calls and our `audit-log` extension records commands.

**Tech stack:** bash 3.2 + shellcheck + bats-core; mise; Node 24; Python 3.13 via uv; TypeScript + vitest for extensions; GitHub Actions (`macos-15`, `macos-26`, optional `macos-15-intel`); a scratch-HOME harness for macOS CI runners (Tart deferred, see M0).

**Decisions:** `docs/DECISIONS.md` rev. 2 (decided). §8 there explains what changed from rev. 1.

**Detail level:** each task lists files, the test that proves it and acceptance. Code is written TDD-style at execution time: test → fail → implement → pass → commit.

## Rules for every task

- `#!/bin/bash` (system bash 3.2): `set -euo pipefail`, no associative arrays, no `mapfile`; shellcheck clean.
- Never run the real installer on the host: only `--dry-run` locally; real installs only on GitHub-hosted macOS runners (Tart deferred).
- One focused commit per task; update `docs/PROGRESS.md` in the same commit.
- Git flow (user, 2026-12-21): one branch and **one PR per milestone** into `develop`; `main` only via PR from `develop`.
- A finding that breaks a decision → stop, record it in DECISIONS §9, choose the listed fallback and note it.

---

## Order and why

1. **M0–M1 first prove the risky core** (outer sandbox, credential masking, guardrail integrity) on a walking skeleton, before installer polish. Rev. 1 put the sandbox in M4 and CI in M8.
2. M2–M3 build the installer around the proven core.
3. M4–M6 add guardrails, own extensions, skills and memory.
4. M7–M9 finish doctor/uninstall, end-to-end smoke tests, docs and final acceptance.

---

## M0 — Bootstrap and CI test harness

### Task 0.1: Repository

**Files:** `.gitignore`, `.editorconfig`, `LICENSE` (MIT), `README.md` (stub), `docs/*`

- [x] `git init`; public remote `github.com/VasilyPolyuhovich/pide` created (user approved 2026-12-21)
- [ ] First commit `docs: phase 0 decisions and plans`; push (the user pushes `main`, or a branch + PR)

### Task 0.2: CI test harness (replaces the Tart baseline)

Decision 2026-12-21: no Tart for now. Real installs run only on GitHub-hosted macOS runners (free for public repos). A runner is not a clean Mac (Homebrew, Node and Python are preinstalled), so the harness compensates:
**Files:** `docs/TESTING.md`, `tests/ci/{run.sh,snapshot.sh,clean-path.sh}`, `.github/workflows/ci.yml` (skeleton)

- [ ] `tests/ci/clean-path.sh`: scratch `HOME` (`$RUNNER_TEMP/home`) and a minimal `PATH` (`/usr/bin:/bin:/usr/sbin:/sbin`) so preinstalled runner tools are not picked up by mistake
- [ ] `tests/ci/snapshot.sh`: records a listing of `$HOME`, the login Keychain item names and `brew list` before install; diff after uninstall (used by Task 7.2)
- [ ] `tests/ci/run.sh <cmd>`: runs a step inside that environment; same entry point for every CI install test
- [ ] Workflow skeleton: `macos-15` + `macos-26`, job runs `tests/ci/run.sh sw_vers`
- [ ] `docs/TESTING.md`: what CI proves, what it cannot (interactive TUI, Keychain GUI prompts), and the deferred manual checklist
- **Acceptance:** ✅ the skeleton workflow is green on both runners and prints the scratch `HOME` (macOS 15.8.3, 26.7.3; PR #2)
- **Revisit:** before M6, decide whether the deferred manual checklist needs a disposable VM (Tart, ~25–50 GB) or is covered well enough by pty-driven CI tests

---

## M1 — Walking skeleton: outer sandbox, keys, integrity (spikes S1, S7, S10)

Throwaway-quality install steps are fine here. The tests and the policy files are kept.

### Task 1.1: Minimal toolchain on the CI runner

**Files:** `toolchain/mise.toml`, `toolchain/package.json` (Pi 1.10.0, srt 0.0.84 only), lockfiles

- [x] `mise lock --platform macos-arm64,macos-x64`, `npm install --package-lock-only`; commit both lockfiles (mise bootstrap pinned by SHA-256 in `toolchain/mise-bootstrap.env`)
- [x] On the CI runner (via `tests/ci/run.sh`): `tests/ci/install-skeleton.sh` runs `mise install --locked` and `npm ci --ignore-scripts` in `~/.pide/toolchain`
- **Acceptance:** ✅ `pi --version` = 1.10.0, `srt --version` = 0.0.84 in the CI job log (macos-15, macos-26; PR #3)

### Task 1.2: Base sandbox policy

**Files:** `config/sandbox/base.json`, `config/profiles/default.json`, `lib/sandbox.sh` (merge with `jq`)

- [x] Content from DECISIONS §4.1–4.2. Agent-config dirs are write-denied both as `**/<dir>` and `**/<dir>/**`, so they cannot be renamed away either
- [x] Profile format: `network` mode (`default` = registries + model hosts, `model`, `none`) plus optional `extraDenyRead` / `extraDenyWrite`; any other key fails the render. `relaxed` (open network) is deferred to M4: srt documents a bare `*` only for `deniedDomains`, so open network needs checking first
- [x] CI: `tests/ci/srt-smoke.sh` runs a command under the rendered default policy
- [x] Unit test `tests/bats/sandbox_merge.bats`: merged default contains every read-deny, write-deny and read-only path from §4.1; no wildcard model host; profiles can only tighten the base (a profile that removes a deny fails the merge)

### Task 1.3: Minimal `pide` launcher

**Files:** `bin/pide`

- [x] Sets `PI_CODING_AGENT_DIR`, `PI_CODING_AGENT_SESSION_DIR` (`~/.pide/state/sessions`, because the agent dir is read-only), `PI_OFFLINE=1`, cache env vars (DECISIONS C10), `REMEMBER_GLOBAL_DIR`, `AFT_*`; builds the srt settings file in `$TMPDIR` (mode 0600); runs `srt --settings … -- pi "$@"` in the foreground, not `exec`, so an EXIT trap removes the settings file. The `--` is required: srt's own `-c`, `-s`, `-d` would otherwise take Pi's flags (`pi -c`)
- [x] Model hosts from the providers in `~/.pide/pide.json` (was `agent/model-hosts`, migrated); writable state/cache dirs are created before the sandbox starts
- [x] Refuses to start when `srt` is missing (no unsandboxed fallback)
- [x] Unit tests (`tests/bats/pide_launcher.bats`, fake toolchain): argv correct; key never in argv; settings file 0600 and removed on exit and on failure; umask unchanged; profile name validated
- [x] CI: `bin/pide --version` runs the real Pi inside srt

### Task 1.4: Escape tests (acceptance #4)

**Files:** `tests/sandbox/escape.bats` (CI only), helper `tests/sandbox/run-in-pide.sh` (runs a command through the same srt settings `pide` uses)

- [ ] Each case runs directly **and** from a grandchild (`node -e` → `python3 -c`):
  - read `~/.ssh/id_test`, `~/.pi/agent/auth.json`, `./.env`, `./x.pem` → denied
  - write `~/outside.txt` → denied; write `./ok.txt` → allowed
  - write `.git/hooks/pre-commit`, `.husky/pre-commit`, `.envrc`, `.pre-commit-config.yaml`, `.pi/settings.json`, `.agents/skills/x/SKILL.md`, `.cortexkit/aft.jsonc`, `~/.pide/agent/settings.json`, `~/.pide/toolchain/node_modules/x` → denied
  - `curl https://example.com` → blocked; `curl` to an allowed host → allowed; host resolving to `127.0.0.1` / `192.168.x` → blocked
  - `security find-generic-password -s pide.runpod` → fails
- **Acceptance:** all green on the CI runner; this file becomes a blocking CI job

### Task 1.5: Keys from Keychain into the environment (masking deferred to M10)

**Files:** `lib/launch.sh`, `tests/bats/pide_launcher.bats`

- [ ] `pide` reads `pide.runpod`, `pide.anthropic`, `pide.openai` with `security find-generic-password -s <item> -w` and exports `PIDE_<PROVIDER>_API_KEY`; a missing item is skipped; a value never goes to argv or a file
- [ ] Unit tests with a fake `security`: present item exported, missing item skipped, key absent from srt argv and from the settings file

### Task 1.6: Interactive TUI (S1), unified-log audit (S7), AFT daemon isolation (S10)

- [ ] CI (automated): Pi works with a read-only agent dir (it must not need to write `~/.pide/agent` during a session; if it does, list the paths and decide per path); `logger -t pide-audit test` from inside is visible with `log show`; a unix-socket connect to a host-side AFT daemon fails; Pi starts under a pty (`script -q`) inside srt, renders, and exits on `/quit`
- [ ] Deferred manual checklist (`docs/TESTING.md`, see Task 0.2 revisit): TUI resize, fullscreen, `/tree`

### Task 1.7: CI from day one

**Files:** `.github/workflows/ci.yml`

- [ ] Job `lint` (ubuntu): shellcheck, bats unit tests, markdownlint on `docs/`
- [ ] Job `sandbox` (`macos-15`, `macos-26`): Task 1.1 install + `escape.bats`
- **Acceptance:** both jobs green

---

### Task 1.8: Plan gaps found by review (PR "M1 gaps")

- [x] Write map per package (DECISIONS, after §9) from package source
- [x] `pide trust` / `untrust` / `trust --list` outside the sandbox with Pi's `ProjectTrustStore`; `pide -a` for one run
- [x] `pide` refuses `~`, its ancestors, `~/.pide`, `~/Library`, `~/.local`, `~/.config`; LaunchAgents and `~/.local/bin` write-denied
- [x] Writable package state: pi-plan-mode drafts, permission-system logs; `PI_SUBAGENTS_WORKTREE_DIR`, `npm_config_userconfig`, `UV_PYTHON_DOWNLOADS=never`
- [x] README known limits: git remotes, settings not persisted, private-network model hosts, other Python versions

---

## M2 — Installer core

### Task 2.1: Logging and dry-run runner (`lib/log.sh`)

- [ ] Tests: `DRY_RUN=1 run touch X` prints `[dry-run] touch X` and creates nothing; `die` exits 1 to stderr

### Task 2.2: CLI (`install.sh`)

- [ ] Tests: `--help` 0; unknown flag 2; `--profile nope` 2 listing profiles; `--dry-run --yes --profile strict` parsed; `--uninstall` routes to the uninstall flow

### Task 2.3: OS and prerequisites (`lib/os.sh`, `lib/steps/10-prereq.sh`)

- [ ] Tests (shims for `sw_vers`, `uname`, `xcode-select`): macOS 14 → die "requires macOS 15+"; x86_64 → warning "best effort"; missing Xcode CLT → explains and asks (`--yes`: fails with the command to run)

### Task 2.4: Install manifest (`lib/manifest.sh`)

- [ ] Records every change: brew formulas installed by us (diff before/after), shell-rc block with markers `# >>> pide >>>` / `# <<< pide <<<`, Keychain item names, created dirs
- [ ] Tests: append, read and idempotent re-record

### Task 2.5: Explain the plan before acting

- [ ] Test: `install.sh --dry-run` with `HOME=$(mktemp -d)` prints ordered steps with what each installs and from where, and the temp home stays empty

---

## M3 — Toolchain, Pi and packages (R1, R2; spikes S3, S4, S9)

### Task 3.1: Full toolchain lockfiles

**Files:** `toolchain/mise.toml`, `mise.lock`, `.python-version`, `package.json`, `package-lock.json`, `Brewfile` (`mise` only)

- [ ] mise: Node 24.24.0, uv, ruff 0.17.8, ripgrep, fd, jq, ast-grep, shellcheck, bats (exact versions)
- [ ] npm: Pi, all Pi packages from DECISIONS §3, `@cortexkit/aft-darwin-arm64` + `-x64`, srt, pyright, typescript-language-server, typescript 6.0.3, eslint, prettier, markdownlint-cli2
- [x] `scripts/check-pins.sh`: fails on any range (`^`, `~`, `*`, `latest`) in top-level `package.json` or `mise.toml`
- [x] CI: `npm audit signatures` must pass
- [ ] S9: locked mise install works on arm64 and x64

### Task 3.2: Package review record

**Files:** `security/package-reviews.json`, `scripts/check-reviews.sh`

- [x] Entry per top-level package (`security/package-reviews.json`): name, version, integrity, reviewer, date, notes (seed from DECISIONS §5)
- [x] Test: removing an entry or bumping a version without review makes `check-reviews.sh` fail

### Task 3.3: Install steps (`lib/steps/30-mise.sh`, `40-python.sh`, `50-npm.sh`)

- [ ] No Homebrew: mise comes from its pinned, checksum-verified release tarball and installs everything else (MVP `install.sh` already does this); split into steps
- [ ] Each step: `step_check` (no-op when already satisfied) + `step_apply`; bats with shims

### Task 3.4: Pi config and packages as local paths (S4)

**Files:** `config/pi/settings.json.tmpl`, `lib/steps/60-pi-config.sh`

- [ ] Settings: `$schema`, packages as absolute paths into `~/.pide/toolchain/node_modules/…`, `extensions: ["-builtin:mcp"]`, `defaultProjectTrust: "ask"`, `enableAnalytics: false`
- [ ] Rendered files go to `~/.pide/agent` and are made read-only for the sandbox
- [ ] Test (CI): `pi list` shows exactly the locked set; no duplicate host-package warning; no npm process at Pi start

### Task 3.5: Hardened AFT (S3)

**Files:** `config/aft/aft.jsonc`

- [ ] `lsp.auto_install: false`, semantic search off, `disabled_tools: ["bash"]`, GitHub shim off, `remote_exec.enabled: false`
- [ ] CI test on fixtures: symbol edit in Python and TS → diagnostics from pinned pyright / TS LS; TS 7 fixture → native LSP; zero network violations

### Task 3.6: Keychain (`lib/keys.sh`, `pide keys`) — done (list/set/rm, unit tests with a fake `security`)

- [x] Tests (shim for `security`): `set` reads with echo off and calls `add-generic-password -U -s pide.<p> -a "$USER" -w`; `list` shows names only; `rm` deletes; installer prompt is skippable, `--yes` skips it

---

## M4 — Guardrails (R3, R4; spikes S5, S6)

### Task 4.0: Zero-violation feature run (pulled forward from M8)

Catches the class of gap behind Task 1.8: a feature that needs a write or a host the sandbox denies.

- [x] Minimal mock LLM (`tests/smoke/mock_llm.py`) reached through the srt proxy by name (`localtest.me` + IP literal allow-listed; S8)
- [x] Scenarios `tools` (bash, write, npm, uv, python, ruff, `~/.ssh` denied), `aft` (symbol edits in Python/TS with inline pyright/TS diagnostics, outline, `sudo` denied by policy), `audit` (key scrub, audit records)
- [x] CI fails on any Seatbelt violation not listed in `tests/smoke/expected-violations.txt` with a reason
- [x] `plan` (Plan mode via `PI_PLAN_MODE=1`: write and bash blocked, plan stored in the session) and `agents` (subagent in a managed worktree, subagent in the workspace, memory save and search)
- Found and fixed: Pi's lock files in the agent dir (sessions could not start), Python bytecode into the read-only toolchain, AFT diagnostics off by default, AFT `disabled_tools` replacing its default

### Task 4.1: Default permission policy

**Files:** `config/permissions/config.json`, `templates/project-permissions.json`

- [ ] `rm -rf *`, `sudo *`, `git push *`, `curl * | sh`, `chmod -R *` → deny; `git commit *`, package installs → ask; external paths → ask; path denies mirror DECISIONS §4.1; "save rule from prompt" disabled
- [ ] CI test with the mock LLM (Task 8.1 mock is pulled forward as a minimal script): `bash rm -rf ./x` blocked and logged

### Task 4.2: Guardrail integrity (DECISIONS C1)

- [ ] Extend `escape.bats`: an agent-written `.pi/extensions/pi-permission-system/config.json` is denied; when a user writes it outside the sandbox, it loads only after `/trust`
- [ ] `pide policy edit [--project]` opens the policy in `$EDITOR` outside the sandbox and validates JSON before saving

### Task 4.3: AFT argument shapes (S5) and plan mode (S6)

- [ ] Inner layer blocks AFT `edit` with `edits[]` touching a denied path; if not, document the gap (outer layer still blocks)
- [ ] `/plan`: hoisted `read`/`grep` work, AFT mutating tools blocked

---

### Task 4.4: Profiles

- [x] `strict` profile (model host only, CI/editor configs read-only), `pide --profile <name>`; unit tests and CI sandbox tests (registries blocked, `.github` not writable)

## M5 — Own extensions (R9) and audit

### Task 5.1: Package skeleton

**Files:** `extensions/package.json` (`"private": true`, `keywords: ["pi-package"]`, `pi.extensions`, `pi.skills: ["../skills"]`, peers `@earendil-works/pi-coding-agent: "*"`, `typebox: "*"`), `tsconfig.json`, `vitest.config.ts`

- [ ] `npm test` runs in CI; Pi loads the package without warnings (CI)

### Task 5.2: `audit-log` — first cut done (`extensions/src/audit-log.ts`, checked by the smoke `audit` scenario; vitest unit tests still to add)

- [ ] Unit tests: each `bash` tool call and `!` command → JSONL `{ts, session, cwd, command, decision, exitCode, durationMs}` in `~/.pide/state/audit/<session>.jsonl` (0600); size rotation; never writes env values; each record also goes to `logger -t pide-audit`
- [ ] CI test: records present in both places

### Task 5.3: Template and scaffold

**Files:** `extensions/template/**`, `pide new-extension`

- [x] `pide new-extension <name> [--dir]` from `templates/extension/` (tool + guard, pure `lib.ts`, `node --test`); loads in Pi (checked locally, scaffold tests run in CI)
- [x] Tests: creates source + test + manifest entry; rejects invalid names; refuses to overwrite

---

## M6 — Skills, memory, agentic, markdown (R5–R8)

### Task 6.1: Curated skills

**Files:** `skills/{python-dev,typescript-dev,markdown-docs,code-review,safe-fs,planning}/SKILL.md`

- [x] Six skills in `skills/`, loaded through the `skills` setting from the share copy
- [x] Test: frontmatter valid (name `^[a-z0-9]+(-[a-z0-9]+)*$` ≤ 64 chars, matches dir; description ≤ 1024); markdownlint passes

### Task 6.2: AGENTS templates and `pide init`

**Files:** `templates/AGENTS.python.md`, `templates/AGENTS.typescript.md`

- [x] `pide init python|typescript` copies the template plus `.markdownlint-cli2.jsonc` and adds `.agents/memory` guidance; refuses to overwrite

### Task 6.3: Memory (pi-remember)

- [ ] Launcher env: `REMEMBER_GLOBAL_DIR=~/.pide/state/memory`, default per-section limits
- [ ] CI test: a fact saved in session 1 is in the session-2 snapshot; project memory appears in `git status`; global memory is under `~/.pide`

### Task 6.4: Agentic features

- [ ] Deferred manual checklist (Task 0.2 revisit): `/plan`, todo overlay, two parallel subagents (worktrees under `~/.pide/worktrees`), a subagent `ask` forwarded to the parent UI, `/tree` fork, AFT checkpoint restore

---

## M7 — Doctor, uninstall, idempotency

### Task 7.1: `pide doctor` — first cut done (`lib/doctor.sh`; R1, R2, R3, R4 live probe, R8, keys, endpoint; runs in CI)

- [ ] Checks, each naming its requirement: R1 versions vs lockfiles and LSP servers runnable; R2 AFT binary version + effective config has no auto-install; R3 policy loaded; R4 srt present + live probe (`cat ~/.ssh/...` denied) (+ masking active after M10); R5 markdownlint/prettier; R6 memory dirs; R7 skills discovered; R8 subagents/plan/todo loaded; R9 own extensions loaded; Keychain item names
- [ ] Test: shims break each check in turn → non-zero exit naming the requirement
- [ ] `pide versions`: prints the combined table from `mise.lock`, `package-lock.json` and `.python-version` (name, locked version, installed version); doctor reuses it for the R1 check
- [ ] `install.sh` ends with `pide doctor` and a summary: what changed (from the install manifest), active profile, Keychain items still missing, next command to run (TASK §5.1)

### Task 7.2: Uninstall

- [x] (2026-12-22: `~/.pide/install-manifest.json` lists directories install.sh created outside `~/.pide` and the link; no brew formulas or shell-rc edits exist to undo) Driven by the install manifest: removes `~/.pide`, the shell-rc block, launcher links; asks about Keychain items; lists brew formulas we installed and removes them only after confirmation; never touches Xcode CLT or the user's `~/.pi`
- [x] Test (CI): `tests/ci/snapshot.sh` before install → install → uninstall → diff is empty except brew formulas the user chose to keep

### Task 7.3: Idempotency (acceptance #2)

- [x] CI: install twice; second run reports `0 changes`; `find ~/.pide -type f -not -path '*/state/*' -exec shasum {} +` identical

---

## M8 — Smoke tests and full CI

### Task 8.1: Mock LLM

**Files:** `tests/smoke/mock-llm/server.py` (OpenAI-compatible, scripted tool calls from JSON fixtures, records request sizes), `tests/smoke/mock-llm/test_server.py`

- [ ] pytest for the mock itself

### Task 8.2: Scripted Pi run (acceptance #5, S8)

**Files:** `tests/smoke/fixtures/{py-project,ts-project}`, `tests/smoke/run.sh`, `config/profiles/ci.json` (allows `127.0.0.1:<mock port>`)

- [ ] `pide --profile ci --print "<task>"`: symbol-level edit via AFT in Python and TS; diagnostics present in the session JSONL; then `ruff check && pytest` and `eslint && tsc --noEmit && vitest` pass

### Task 8.3: Context budget (DECISIONS C13)

- [ ] The mock records the first request; CI fails if the system prompt + tool declarations exceed the budget set in `tests/smoke/budget.json` (initial value = measured + 10 %)

### Task 8.4: Full CI

- [ ] `install` job (`macos-15`, `macos-26`): dry-run → install → doctor → `pi --version` → escape tests → smoke → reinstall (idempotency) → uninstall
- [ ] Optional `macos-15-intel` job (non-blocking); optional real-model job when a secret is present
- [ ] CI creates a temporary keychain for `pide keys` tests
- **Acceptance:** all blocking jobs green (acceptance #7)

---

## M9 — Documentation and final acceptance

- [x] `docs/ARCHITECTURE.md`: layers, data flow, file locations, env vars set by `pide`
- [x] `docs/SECURITY.md`: threat model (prompt injection, malicious packages, secret exfiltration, destructive commands, network exfiltration, guardrail tampering, cache poisoning), sandbox design, residual risks (audit-log tampering, project `.agents/memory` and `AGENTS.md` as injection channels), package review policy
- [x] `docs/EXTENDING.md`: add a skill; add a package (review → `package-reviews.json` → lockfile); fork-and-adapt a third-party extension into `extensions/`; new extension via scaffold
- [x] `docs/UPDATING.md`: bump flow (mise/npm lock → `check-pins` → `check-reviews` → CI); monthly cadence (Pi ships about weekly)
- [x] `README.md`: quick start, profiles, commands
- [ ] Final run on fresh `macos-15` and `macos-26` runners (plus the deferred manual checklist if a VM was approved at the M6 revisit); tick all 7 acceptance criteria in PROGRESS

---

## M10 — Improvements after acceptance

- [x] (2026-12-22, see DECISIONS 4.3) Credential masking (spike S2): srt `credentials.envVars` `mode: "mask"` + `network.tlsTerminate`; Pi request through the proxy to a mock HTTPS endpoint (test CA) and to the real vLLM endpoint; long SSE stream (> 60 s) not cut; `env | grep PIDE_` inside shows only the sentinel. Keep env injection as fallback

---

## Coverage check against the TASK

| TASK item | Where |
|---|---|
| §5.1 idempotent, flags, shellcheck, prereqs, Brewfile, pins + checksums, backup/restore, Keychain, doctor + summary | M2, M3.1, M3.3, M3.6, M7 (backup = install manifest; `~/.pi` is never modified) |
| §5.3 threat model, default policy, package review + record, project packages only when trusted, audit log | M1.2, M1.4, M3.2, M4, M5.2, M9 |
| §5.4 own package, example extension, scaffold, fork-and-adapt doc | M5, M9 |
| §5.5 shellcheck + bats, macOS CI flow, smoke test | M1.7, M2–M8 |
| §6 acceptance 1–7 | M9 final run, M7.3, M7.1, M1.4 + M4.2, M8.2, M9, M8.4 |
