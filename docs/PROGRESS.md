# PROGRESS — pide

Status legend: ⬜ todo · 🟨 in progress · ✅ done · ⛔ blocked · ⏸ waiting
Update this file in the same commit as the work it tracks.

## Current state

- **Phase:** M0 complete → ready for M1
- **Decisions:** DECISIONS.md rev. 2, decided 2026-12-20 (delegated to Claude by the user)
- **Next action:** merge PR #8 (smoke runs, keys, doctor, own extensions); user tries the MVP against their endpoint; then smoke coverage for /plan, subagents, memory

## Milestones

| ID | Milestone | Status | Notes |
|---|---|---|---|
| P0 | Research, decisions, self-review | ✅ | rev. 2; 13 corrections (DECISIONS §8) |
| M0 | Bootstrap + CI test harness | ✅ | PR #2; harness green on macOS 15.8.3 and 26.7.3. Tart deferred (revisit before M6) |
| M1 | Walking skeleton: sandbox, keys, integrity | 🟨 | Spikes S1, S7, S10; one PR (#6) |
| M2 | Installer core | ⬜ | |
| M3 | Toolchain, Pi, packages | ⬜ | Spikes S3, S4, S9 |
| M4 | Guardrails | ⬜ | Spikes S5, S6 |
| M5 | Own extensions + audit | ⬜ | |
| M6 | Skills, memory, agentic, markdown | ⬜ | |
| M7 | Doctor, uninstall, idempotency | ⬜ | |
| M8 | Smoke tests + full CI | ⬜ | Spike S8 |
| M9 | Docs + final acceptance | ⬜ | |
| M10 | Improvements after acceptance | ⬜ | Credential masking (S2) |

## Spikes

| ID | Question | Status | Result / source |
|---|---|---|---|
| — | Homebrew macOS support | ✅ | Tier 1 = latest + 2 previous (27/26/15); Intel = Tier 3 (Support-Tiers.md, 2026-11-19) |
| — | CI runner labels | ✅ | `macos-15`, `macos-26` arm64; `macos-15-intel`, `macos-26-intel` x64 |
| — | srt settings schema, nested sandbox | ✅ | `--settings`; macOS refuses a second profile → in-process sandboxes cannot nest (srt README) |
| — | Permission system + out-of-process subagents | ✅ | `pi-subagents` sets `PI_SUBAGENT_PARENT_SESSION`; permission-system forwards asks (docs) |
| — | TS 7 vs typescript-language-server | ✅ | TS 7 has no `tsserver.js`; AFT uses native `tsc --lsp` (AFT config.md) |
| — | Memory package paths | ✅ | pi-remember: `REMEMBER_GLOBAL_DIR` needed (hard-coded `~/.pi/agent/memory`) |
| S1 | Interactive TUI under srt | ⬜ | |
| S2 | Credential masking + SSE streams | ⏸ | Deferred to M10 (user, 2026-12-21) |
| S3 | AFT hardened, no downloads, diagnostics | ⬜ | |
| S4 | Local-path packages from shared lock tree | ⬜ | |
| S5 | Permission path rules vs AFT args | ⬜ | |
| S6 | Plan mode with AFT-hoisted tools | ⬜ | |
| S7 | Unified-log audit from inside srt | ⬜ | |
| S8 | Mock LLM in `ci` profile | ⬜ | |
| S9 | `mise install --locked` arm64 + x64 | ⬜ | |
| S10 | Host AFT daemon unreachable from sandbox | ⬜ | |

## Requirements → verification

| Req | Component | Doctor check | Test | Status |
|---|---|---|---|---|
| R1 | mise.lock + package-lock + uv | versions vs lockfiles, LSP runnable | 3.1, CI | ⬜ |
| R2 | AFT (hardened) | binary version, no auto-install | 3.5, 8.2 | ⬜ |
| R3 | pi-permission-system | policy loaded | 4.1, 4.3 | ⬜ |
| R4 | srt + masking + audit-log | live probe, masking active | 1.4, 1.5, 4.2, 5.2 | ⬜ |
| R5 | markdownlint / prettier / skill | tools runnable | 6.1 | ⬜ |
| R6 | pi-remember + AGENTS.md | memory dirs | 6.3, 8.3 | ⬜ |
| R7 | skills/ | skills discovered | 6.1 | ⬜ |
| R8 | subagents / plan / todo / checkpoints | packages loaded | 4.3, 6.4 | ⬜ |
| R9 | extensions/ + scaffold | own extensions loaded | 5.1–5.3 | ⬜ |

## Acceptance criteria (TASK §6)

- [ ] 1. Fresh Mac (CI runner): clone + `./install.sh` works; only manual step = API keys
- [ ] 2. Re-run changes nothing; `--uninstall` restores previous state
- [ ] 3. R1–R9 mapped to pinned components, verified by `doctor`
- [ ] 4. Agent cannot read `~/.ssh` or write outside workspace, incl. spawned processes (tests)
- [ ] 5. Symbol-level navigation/edit for Python & TS with LSP diagnostics after edits
- [ ] 6. Docs: architecture, security, updating pins, extending
- [ ] 7. CI green

## Log

| Date | Entry |
|---|---|
| 2026-12-20 | Phase 0 rev. 1: research, DECISIONS/PLAN/PROGRESS drafted |
| 2026-12-20 | rev. 2: user delegated decisions; static review of 8 package tarballs + srt/AFT/permission docs; 13 corrections (memory → pi-remember, credential masking, lockfile for the whole tree, guardrail integrity, hardened AFT, walking skeleton first) |
| 2026-12-21 | Public repo `VasilyPolyuhovich/pide` created; Tart deferred by the user — real installs only on GitHub macOS runners via a scratch-HOME harness (Task 0.2); manual TUI/agent checklist deferred, revisit before M6 |
| 2026-12-21 | M0 done: develop/feature-PR git flow, CI harness green on both runners (PR #2) |
| 2026-12-21 | M1 Task 1.1 done (PR #3): toolchain lockfiles, pinned mise bootstrap, versions verified in CI. Task 1.2: base sandbox policy + renderer, 14 unit tests |
| 2026-12-21 | Task 1.2 merged (#4) incl. two security-review fixes (host auto-exec files). Task 1.3: `bin/pide` launcher, 13 unit tests |
| 2026-12-21 | Task 1.3 merged (#5). Task 1.4: 24 escape tests green on macos-15/26. User decisions: S2 masking deferred to M10; one PR per milestone |
| 2026-12-21 | Fast track to a testable MVP (user: too slow). `install.sh` (dry-run, uninstall, prompts), full locked toolchain (Python, uv, ruff, rg, fd, LSPs, Pi packages), permission + AFT configs, keys only for configured providers, README quick start |
| 2026-12-21 | PR #6 merged: MVP (`install.sh`, sandboxed `pide`, 24 escape tests, TUI under pty with `allowPty`, TIOCSTI denied) green on macos-15/26 |
| 2026-12-21 | Plan review (user asked): Phase 0 checked denies, not what packages need. Write map added; fixed trust (`pide trust`), plan-mode drafts, permission logs, subagent worktrees, `~/.npmrc`, uv downloads, `pide` in `~`; Task 4.0 zero-violation run pulled forward |
| 2026-12-21 | Task 4.0 smoke runs (mock LLM through the srt proxy): found Pi could not start a session (lock files), Python bytecode writes, AFT diagnostics off and tool list wrong; all fixed. `pide keys`, `pide doctor`, `pide-extensions` (audit-log, env-scrub) added |
