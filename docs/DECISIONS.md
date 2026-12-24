# DECISIONS — Phase 0: Research & Decision

Status: **DECIDED (rev. 2, 2026-12-20).** The user delegated the open decisions to Claude ("evaluate the options and choose yourself; critique your own plans"). Rev. 1 proposals were re-checked against package source code and official docs; §8 lists what changed and why.
All versions and metrics were read from npm, GitHub and the projects' docs on 2026-12-20.

---

## 1. Summary

| Topic | Decision |
|---|---|
| Base | **Upstream Pi `@earendil-works/pi-coding-agent@1.10.0`** + curated Pi packages, every package and its whole dependency tree locked with integrity hashes |
| Launcher | `pide` (Pi Dev Environment) — the only supported way to start the agent; refuses to run without the sandbox |
| Agent config dir | Isolated: `PI_CODING_AGENT_DIR=~/.pide/agent`; the user's own `pi` and `~/.pi` stay untouched (and are unreadable from inside the sandbox) |
| Outer sandbox (R4) | `@anthropic-ai/sandbox-runtime` (`srt`) runs the **whole** Pi process tree: Seatbelt filesystem policy + deny-by-default network with exact-host allowlist |
| Secrets | macOS Keychain → `pide` (outside the sandbox) → `srt` **credential masking**: the sandbox only sees a sentinel; the proxy injects the real key on verified TLS to the model host |
| In-agent guardrails (R3) | `@gotgenes/pi-permission-system` (allow / ask / deny, bash parser, path rules, per-project policy, subagent prompt forwarding) |
| Guardrail integrity | Everything that configures the agent (agent dir, `.pi/`, `.agents/skills/`, AFT config) is **read-only inside the sandbox** |
| Audit | Own `audit-log` extension: JSONL per session + mirror to the macOS unified log (not erasable from inside the sandbox) |
| Code tooling (R2) | `@cortexkit/aft-pi` with a hardened user config (no LSP auto-install, no semantic model downloads, AFT `bash` disabled) |
| Memory (R6) | **`@seangle/pi-remember`** (plain Markdown, project memory in `<repo>/.agents/memory`, bounded snapshot, zero third-party deps) + native `AGENTS.md` |
| Agentic (R8) | `pi-subagents`, `@narumitw/pi-plan-mode`, `@juicesharp/rpiv-todo`; checkpoints = Pi `/tree` + fork, AFT `aft_safety` |
| Skills (R7) | Pi native Agent Skills + curated `skills/` in this repo |
| Markdown (R5) | built-in tools + AFT + `markdownlint-cli2` + `prettier` + `markdown-docs` skill |
| Toolchain (R1) | `mise` lockfile (Node 24 LTS, uv, ruff, ripgrep, fd, jq, ast-grep, shellcheck, bats — exact versions + checksums) + npm lockfile (Pi, packages, srt, LSP servers, linters) |
| Minimum macOS | **macOS 15 Sequoia**, Apple Silicon. Intel: best effort (Homebrew classifies Intel macOS as Tier 3) |
| Test environment | GitHub-hosted macOS runners with a scratch-HOME harness. Tart (FSL-1.1-ALv2) deferred by the user 2026-12-21; revisited before M6 for the interactive checklist |

---

## 2. Base evaluation

| Criterion | 1. Upstream Pi + locked packages | 2. oh-my-pi (`omp`) | 3. Omegon |
|---|---|---|---|
| Package / version | `@earendil-works/pi-coding-agent` 1.10.0 | `@oh-my-pi/pi-coding-agent` 19.8.6 | `omegon` (Rust core) / `omegon-pi` 0.15.0 |
| License | MIT | MIT | **BSL 1.1** (core; production use only from 2031-03-19) / ISC (`omegon-pi`) |
| Activity | 127.9k★, 326 open issues, 7 releases in the last 30 days, ~38M npm dl/month | 41.6k★, **2,107 open issues**, daily releases | `omegon` 48★; `omegon-pi` 3★, last push 2026-05 |
| Runtime | Node ≥ 22.19 | **Bun ≥ 1.4.4** | Rust binary |
| Install trust model | npm with lockfile integrity | `curl …/install \| sh` (SHA-256-checked binary), bun, brew tap | npm / binary |
| Sandbox / approval | No built-in sandbox by design (`docs/security.md`); project trust; rich extension hooks | Permission prompts for destructive tools; no documented OS sandbox | n/a |
| Compatibility with Pi packages | Native | Partial: own state dir `~/.omp`, own plugin command, diverged internals | Distribution of an old Pi |
| Upgrade path / lock-in | Each component replaceable and locked independently | Monolith upgrade | BSL + tiny community |

**Decision: option 1.** It keeps the upstream security model and docs, uses one runtime (Node), and every component is replaceable. oh-my-pi brings Bun, its own config tree, a very high issue count and a large audit surface. Omegon is out because of its license (BSL) and maturity.

---

## 3. Component matrix

★ = GitHub stars, dl = npm downloads in the last month. "Reviewed" = tarball statically reviewed on 2026-12-20 (install scripts, dependencies, hard-coded paths, network and process use); findings in §5.

| Req | Component | Version | License | Why | Rejected alternatives |
|---|---|---|---|---|---|
| Base | `@earendil-works/pi-coding-agent` | 1.10.0 | MIT | Upstream; `PI_CODING_AGENT_DIR`, `PI_OFFLINE`, project trust, package filters | §2 |
| R1 | `mise` → Node **24.24.0** | via `mise.lock` | MIT | Exact versions + checksums (`mise install --locked`). Node ≥ 24.5 is required by `srt` (`NODE_USE_ENV_PROXY`) and matches Pi's official Dockerfile (`node:24`) | brew `node@24` (cannot pin patch); Node 26 LTS (possible later, one-line change) |
| R1 | `mise` → `uv`, `ruff`, `ripgrep`, `fd`, `jq`, `ast-grep`, `shellcheck`, `bats` | via `mise.lock` | MIT/Apache | Same lockfile, exact versions, checksums | Brewfile for these (Homebrew cannot pin versions) |
| R1 | `uv` → Python **3.13** (exact patch in `toolchain/.python-version`) | — | MIT/Apache | python-build-standalone, hash-checked | pyenv |
| R1 | npm lockfile: `pyright@1.1.414`, `typescript-language-server@6.1.0`, `typescript@6.0.3`, `eslint@10.17.0`, `prettier@3.10.3`, `markdownlint-cli2@0.25.0` | `package-lock.json` | MIT/Apache | Whole tree with integrity hashes; `npm ci --ignore-scripts` | — |
| R1 | TypeScript 7 projects | project-local | Apache-2.0 | TS 7 ships no `tsserver.js`, so `typescript-language-server` cannot serve it; AFT starts the native `tsc --lsp --stdio` from the project's own TS 7 install. `typescript@6.0.3` in our tooling is only the fallback for projects without TypeScript | — |
| R2 | `@cortexkit/aft-pi` + `@cortexkit/aft-darwin-{arm64,x64}` | 0.74.0 | MIT | Hoists `read/write/edit/grep`: tree-sitter, symbol-level edits, `ast_grep_*`, post-edit LSP diagnostics, per-file undo + named checkpoints, TS 7 native LSP. Reviewed: no install scripts | `@mrclrchtr/supi-code-intelligence` 21.1.0 (**fallback**: good navigation/refactors, does not download servers, but no edits, no automatic post-edit diagnostics, ~3.75k tokens/request); `pi-lsp-extension` (stale); `pi-better-edit` (conflicts with AFT `edit`) |
| R3 | `@gotgenes/pi-permission-system` | 54.1.0 | MIT | allow/ask/deny per tool, bash parser that fails closed, symlink-aware path rules, external-path guard, project policy only after trust, **out-of-process subagent asks forwarded** (`PI_SUBAGENT_PARENT_SESSION`, which `pi-subagents` sets). Reviewed: no install scripts, respects `PI_CODING_AGENT_DIR` | Own gate from Pi examples (no bash parser); `auto-permission-system` (less adoption); `pi-better-sandbox` (non-standard MITNC license) |
| R4 | `@anthropic-ai/sandbox-runtime` (`srt`) | 0.0.84 | Apache-2.0 | Whole process tree in Seatbelt; deny-by-default network with domain/port allowlist and resolved-address check; **credential masking**; mandatory write-deny for `.git/hooks`, `.git/config`, shell rc files; violation log. 7.6k★, 3.6M dl | Hand-written SBPL (no domain filtering, no masking); `bkircher/seatbelt` (0★, no releases); in-process sandbox packages (cannot nest under an outer Seatbelt profile — confirmed by srt docs) |
| R4 | Own `audit-log` extension | 0.1.0 (repo) | MIT | Every executed command, decision, exit code; JSONL + unified log | Permission-system review log alone (logs decisions, not every executed command) |
| R5 | built-in tools + AFT + `markdownlint-cli2` + `prettier` + `skills/markdown-docs` | see R1 | MIT | Lint, format, structure guidance | `remark-lint` (extra config surface) |
| R6 | `@seangle/pi-remember` (+ `@seangle/remember-core`, `remember-migrators`) | 0.6.1 / 0.4.1 / 0.2.3 | Apache-2.0 | Plain Markdown; project memory in `<repo>/.agents/memory`, so changes show in `git diff`; global memory in an explicit dir; byte-stable snapshot (prompt-cache friendly) with per-section limits (3,000 chars by default). Reviewed: ~470 KB total, **zero third-party dependencies**, no network, no child processes | `pi-hermes-memory` 0.14.1 (rev. 1 choice, reversed — §8 C5); `pi-memory` (extra semantic-search deps); `pi-code` memory (bundle) |
| R7 | Pi native skills + `skills/` | — | MIT | `/skill:name`, progressive disclosure | — |
| R8 | `pi-subagents` | 0.90.0 | MIT | 4.4k★, 780k dl; parallel and background children, workflows, worktrees (dir set via `PI_SUBAGENTS_WORKTREE_DIR`). Reviewed: no install scripts | `@agwab/pi-subagent`; Pi `examples/extensions/subagent` |
| R8 | `@narumitw/pi-plan-mode` | 0.67.0 | MIT | Read-only `/plan`; **allowlist-based** (non-listed tools are blocked = fail-closed); bash limited to parsed read-only commands | Pi `examples/extensions/plan-mode` |
| R8 | `@juicesharp/rpiv-todo` | 2.16.0 | MIT | Live overlay, survives `/reload`; no paths, URLs or processes in code | `@capdiem/pi-todo`, Pi `todo.ts` example |
| R8 | Checkpoints: Pi `/tree`, fork; AFT `aft_safety` | — | — | No extra package | `pi-rewind` (overlaps AFT) |
| R9 | Own Pi package `extensions/` + template + `pide new-extension` | — | MIT | `"private": true`, `pi-package` keyword, host packages as `peerDependencies: "*"` | — |

Rejected bundles: **`pi-code`** 1.10.3 overlaps todo, checkpoints, memory, subagents, hooks, MCP and web search. **Built-in `builtin:mcp`** is disabled because MCP is out of scope.

---

## 4. Security architecture (defense in depth)

```text
pide (bash, outside the sandbox, short-lived)
 ├─ reads keys from Keychain (security find-generic-password -s pide.<provider>)
 ├─ builds srt settings: base + profile (+ trusted project overrides, tighten-only)
 └─ srt --settings <generated> -- pi …            ← OUTER boundary (OS-enforced)
      │  credentials.envVars: PIDE_*_API_KEY → mask (sentinel inside)
      │  network: deny-by-default, exact hosts, tlsTerminate only for model hosts
      └─ pi (Node) and every child process
           ├─ pi-permission-system    ← INNER policy (ask/deny before tool calls)
           ├─ audit-log               ← JSONL + unified log
           ├─ AFT (Rust binary, LSP servers), subagents, linters, npm/uv …
           └─ bash tool → children    (all inherit the outer sandbox)
```

### 4.1 Filesystem policy (default profile)

| Access | Paths |
|---|---|
| Read denied | `~/.ssh`, `~/Library/Keychains`, `~/.aws`, `~/.config/gcloud`, `~/.azure`, `~/.kube`, `~/.docker`, `~/.netrc`, `~/.npmrc`, `~/.pypirc`, `~/.git-credentials`, `~/.config/gh`, `~/.pi` (user's own Pi), `**/.env*`, `**/*.pem`, `**/*.key` |
| Write allowed | workspace (cwd), `$TMPDIR`, `~/.pide/state/{sessions,memory,audit,aft}`, `~/.pide/cache/{npm,uv,aft}` (caches separate from the user's host caches), `~/.pide/worktrees` |
| Write denied (inside allowed paths) | `**/.pi/**`, `**/.agents/skills/**`, `**/.cortexkit/**`, `**/.vscode/**`; files that run code on the host without the user running project code: `hooks/` and `config` anywhere under `.git/` (submodules in `.git/modules`, worktree `config.worktree`; `.git/hooks` and `.git/config` are also srt mandatory denies, kept explicit in case srt's list changes), `core.hooksPath` dirs `.husky/` and `.githooks/`, direnv `.envrc`, `.pre-commit-config.*`, every lefthook config name (`lefthook.*`, `lefthook-local.*`, dot-prefixed and `.config/` variants); other srt mandatory denies (`.gitconfig`, `.gitmodules`, shell rc files, `.mcp.json`). Loopback, link-local and metadata addresses are in srt's built-in denied set, so `deniedResolvedAddresses` lists only private ranges |
| Limit | This is a denylist of files that run without the user running project code. It cannot be complete: the workspace must stay writable (TASK §3), so anything the user later runs (Makefile, `package.json` scripts, tests) is agent-written code. Review the diff before running project code or committing |
| Read-only | `~/.pide/agent` (settings, models, extensions config; not in `allowWrite`, except `trust.json.lock`, which Pi creates even to read trust decisions), `~/.pide/toolchain` (mise, Node, Pi, packages, srt itself), `~/.config/cortexkit/aft.jsonc` |

Rule: **anything that changes the agent's own configuration or instructions for future sessions is not writable from inside the sandbox.** Persistent policy changes go through `pide policy …`, which runs outside the sandbox.

### 4.2 Network policy

- Deny by default. Allowed: the **exact** model host(s) from the active profile (never `*.proxy.runpod.net`, which would include an attacker's pod), `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`; `api.anthropic.com` / `api.openai.com` only when a key is stored.
- `deniedResolvedAddresses`: RFC 1918, CGNAT `100.64.0.0/10` (except the configured Tailscale endpoint), ULA `fc00::/7`.
- `PI_OFFLINE=1`: no version checks or model-catalog refresh against `pi.dev`.
- Profiles (`pide --profile <name>` or `PIDE_PROFILE`): `default` (registries + model host); `strict` (model host only; `.github`, `.gitlab-ci.yml`, `.circleci`, `.vscode`, `.idea`, `.envrc`, `.tool-versions`, `mise.toml` not writable, since they run code outside the sandbox later). Revised 2026-12-22: no `offline` profile, because Pi itself runs inside srt, so "no network" would also cut off the model and nothing would work; no `relaxed` profile, because an open network defeats the exfiltration guard and nobody asked for it.

### 4.3 Secrets

Decision 2026-12-21 (user): credential masking (spike S2) is deferred to the end of the plan as an improvement. Until then:

- Stored as Keychain generic passwords `pide.<provider>`; `pide keys` adds, rotates and removes them.
- `pide` reads them at launch (outside the sandbox) and exports `PIDE_<PROVIDER>_API_KEY` into the environment of `srt` and Pi; never into argv or a file.
- `models.json` uses `"apiKey": "$PIDE_<PROVIDER>_API_KEY"`.
- **One configuration file (2026-12-22, user: the setup was confusing).** `~/.pide/pide.json` holds the providers (url, Pi `api`, models), the active provider and model, the profile, `maskKeys` and `extraHosts`. `lib/config.sh` checks it and, at every start outside the sandbox, generates Pi's `models.json` and `defaultProvider`/`defaultModel`, the network allowlist (every provider's host, so Pi's `/model` can switch) and the masking spec (each key injected only at its own provider's host; plain-http providers are not masked and `doctor` warns). This replaces `agent/model-hosts` and `agent/providers`, which older installs migrate once. `anthropic` and `openai` are Pi built-in providers: only `baseUrl` and `apiKey` are set, Pi keeps its model list (models-configuration.md, "A built-in provider ID changes that provider"). Commands: `pide config`, `pide provider add|use|rm`; `PIDE_PROFILE`/`PIDE_MASK_KEYS` remain as one-run overrides.
- Residual risk, documented: any command inside the sandbox can read the key from its environment. It can only send it to allow-listed hosts (exact model host, package registries). `pide-extensions/env-scrub` (done 2026-12-21) overrides the bash tool with a spawn hook (Pi `createBashTool` + `spawnHook`) that removes `PIDE_*_API_KEY` from every command the agent runs; the smoke run checks that a fake key never reaches a tool result. That narrows, not closes, the gap: Pi's own process still holds the key.
- **M10, done 2026-12-22:** `lib/sandbox.sh` renders srt `credentials.envVars` (`PIDE_RUNPOD/ANTHROPIC/OPENAI_API_KEY`, `mode: "mask"`, `injectHosts` = model hosts without port, since srt's domain patterns take no port) and `network.tlsTerminate` with `excludeDomains` = the registries, so only model traffic is terminated and npm/PyPI keep end-to-end TLS. Inside the sandbox, Pi and every child see a per-session sentinel (`fake_value_...`); srt's proxy puts the real key back only on verified-TLS requests to the model host (`allowPlaintextInject` stays false). Verified locally against an HTTPS mock with a test CA (real key arrived, sentinel inside, a 70+ s wait for the first byte not cut) and in CI (smoke `mask` scenario, escape tests). Found on the way: the TLS-terminating proxy forwards request bodies chunked and expects HTTP/1.1 responses (the mock was fixed; vLLM already does both). Fallback: `PIDE_MASK_KEYS=0` renders plain environment injection.

---

## 5. Package review findings (static, 2026-12-20)

| Package | Install scripts | Notable |
|---|---|---|
| `@cortexkit/aft-pi` 0.74.0 | none | Dependency ranges `zod ^4.4.3`, `diff ^8`, `comment-json ^5` → handled by the lockfile. **Runtime downloads by default**: LSP servers (`lsp.auto_install: true`), ONNX models for semantic search (0.15–2.3 GB), binary from GitHub when the npm platform package is missing. Has its own daemon mode and own command sandbox (`head: off` by default). 140 releases since 2026-04-20 |
| `@gotgenes/pi-permission-system` 54.1.0 | none | `PI_CODING_AGENT_DIR` respected; project config needs trust; "save rule from prompt" writes `config.local.json` → must stay disabled (agent dir is read-only) |
| `pi-subagents` 0.90.0 | none | 13 MB bundle; sets `PI_SUBAGENT_PARENT_SESSION`/`PI_SUBAGENT_CHILD`; can drive other agent CLIs as backends (still inside the sandbox) |
| `@narumitw/pi-plan-mode` 0.67.0 | none | Allowlist of read-only tools |
| `@juicesharp/rpiv-todo` 2.16.0 | none | No file paths, URLs or processes |
| `@seangle/pi-remember` 0.6.1 | none (only `prepack`) | Global dir hard-coded to `~/.pi/agent/memory` unless `REMEMBER_GLOBAL_DIR` is set → `pide` sets it |
| `pi-hermes-memory` 0.14.1 (rejected) | none | Background review loop (default on) spawns `pi -p` children for extra LLM calls; writes `SKILL.md` files that later sessions load |

The structured record lives in `security/package-reviews.json` (created in M2); CI fails if a locked top-level package has no review entry with a matching version.

---

## 6. Repo layout

```text
.
├── install.sh                  # --dry-run --yes --profile <p> --uninstall
├── Brewfile                    # bootstrap only: mise (git comes with Xcode CLT)
├── bin/pide                    # launcher + subcommands: doctor, keys, policy, init, new-extension, versions
├── lib/                        # bash 3.2 modules: log, os, manifest, keychain, sandbox, steps/*
├── toolchain/
│   ├── mise.toml + mise.lock   # Node, uv, ruff, rg, fd, jq, ast-grep, shellcheck, bats
│   ├── .python-version
│   └── package.json + package-lock.json   # Pi, Pi packages, srt, LSPs, linters
├── config/
│   ├── pi/settings.json.tmpl   # packages as local paths into toolchain/node_modules, -builtin:mcp
│   ├── pi/models.json.tmpl     # runpod-vllm, anthropic, openai (sentinels only)
│   ├── aft/aft.jsonc           # hardened AFT user config
│   ├── permissions/config.json # pi-permission-system default policy
│   ├── sandbox/base.json       # srt base policy
│   └── profiles/{default,strict,offline,relaxed,ci}.json
├── security/package-reviews.json
├── skills/                     # python-dev, typescript-dev, markdown-docs, code-review, safe-fs, planning
├── extensions/                 # our Pi package (audit-log) + template/
├── templates/{AGENTS.python.md, AGENTS.typescript.md}
├── tests/{bats/, sandbox/, smoke/{mock-llm/, fixtures/}}
├── docs/{DECISIONS, ARCHITECTURE, SECURITY, EXTENDING, UPDATING, TESTING, IMPLEMENTATION_PLAN, PROGRESS}.md
└── .github/workflows/ci.yml
```

Deviation from the TASK's suggested layout: no hand-written `versions.lock`. The single source of truth is the `toolchain/` directory: one lockfile per ecosystem (`mise.lock`, `package-lock.json`, `.python-version`), each with checksums. `pide versions` prints the combined table; `doctor` verifies the installed state against it. A separate `versions.lock` would duplicate every version and drift.

---

## 7. Platform

- **macOS 15 minimum.** Homebrew Tier 1 = the latest macOS and the two before it (today 27, 26, 15). macOS 15 drops to Tier 3 when macOS 28 ships, and the minimum moves with it.
- **Intel best effort.** Homebrew lists Intel macOS problems as Tier 3. mise, npm and AFT ship x64 builds; CI runs an optional, non-blocking `macos-15-intel` job.
- **CI runners:** `macos-15` and `macos-26` (arm64) are blocking; `macos-15-intel` is optional.

---

## 8. Self-review of rev. 1 and corrections

| # | Problem in rev. 1 | Severity | Correction |
|---|---|---|---|
| C1 | **The agent could switch off its own guardrails.** Project `.pi/` (permission policy, packages), `.agents/skills/` and AFT project config sit in the writable workspace; in a trusted project, a policy written by the agent loads in the next session | Critical | Write-deny `**/.pi/**`, `**/.agents/skills/**`, `**/.cortexkit/**`; agent dir and AFT user config read-only; persistent rules only via `pide policy` outside the sandbox; escape tests cover each path |
| C2 | **Secrets were readable by any command** (env var inside the sandbox) | High | srt credential masking (§4.3); env scrub only as fallback |
| C3 | **Transitive dependencies were not pinned** (`pi install npm:x@1.2.3` pins only the top level) | High | One `package-lock.json` for Pi + packages + tools, `npm ci --ignore-scripts`, `npm audit signatures`; packages referenced as local paths; Pi never runs npm at runtime |
| C4 | **AFT runtime downloads were missed** (LSP auto-install, ONNX models, GitHub binary) | High | Hardened `aft.jsonc` (`lsp.auto_install: false`, semantic off, `disabled_tools: ["bash"]`), GitHub not in the allowlist, doctor checks the effective config |
| C5 | **Wrong memory package for a hardened setup.** hermes makes background LLM calls through `pi -p` children and writes skills that later sessions load (self-modifying instructions), stored out of sight of code review. Rev. 1 also said pi-remember was "days old" — it was created 2026-10-22 (10 releases) | Medium | Switch to `pi-remember`: small, no dependencies, no network, project memory visible in `git diff`, bounded snapshot. Risk: single maintainer → exact pin, our own review, Apache-2.0 allows vendoring into `extensions/` if abandoned |
| C6 | **Version pinning was over-engineered and leaky** (hand-written `versions.lock` + render scripts duplicated versions; Brewfile cannot pin) | Medium | Lockfile per ecosystem in `toolchain/`; Brewfile reduced to `mise` |
| C7 | **Audit log could be edited by the agent** (same sandbox) | Medium | Mirror every record to the macOS unified log (`logger -t pide-audit`); documented as a limit |
| C8 | **Riskiest assumptions were validated last** (sandbox in M4, CI in M8) | Medium | Walking skeleton (Pi + srt + launcher + escape tests on CI runners) right after the spikes; CI lint from M1, macOS CI from the skeleton on |
| C9 | **Network allowlist could be too broad** (wildcard RunPod domain, loopback/LAN) | Medium | Exact hosts, `deniedResolvedAddresses`, `PI_OFFLINE=1` |
| C10 | **Shared package caches** (`~/.npm`, `~/.cache/uv`) writable from the sandbox → cache poisoning of later host installs | Medium | Separate caches under `~/.pide/cache/*` (`npm_config_cache`, `UV_CACHE_DIR`, `AFT_CACHE_DIR`, `AFT_STORAGE_DIR`) |
| C11 | Uninstall could not restore precisely (no record of what was changed) | Low | `~/.pide/install-manifest.json` records new brew formulas, the marked shell-rc block, Keychain items |
| C12 | `secret-env-scrub` extension was redundant | Low | Dropped (masking replaces it); kept only as the fallback design |
| C13 | No context-cost guard for "bounded context" (R6) | Low | CI measures the baseline request size via the mock LLM and fails above a budget |

---

## 9. Remaining spikes (need a running system; done in M0/M1)

| ID | Question | Pass criterion | Fallback |
|---|---|---|---|
| S1 | Interactive Pi TUI under `srt` (TTY, resize, fullscreen) | Usable session, no violations from normal use | `allowPty`; else `tuiMode: regular` |
| S2 | Credential masking + `tlsTerminate` for Pi → vLLM, including long SSE streams. **Deferred to M10** (user, 2026-12-21) | Streamed answer; sentinel only, visible in `env` | Env var + spawn-hook scrub (§4.3), the current design |
| S3 | AFT with hardened config under `srt`: npm binary, no downloads, diagnostics from pinned pyright / TS LS / TS 7 native | Post-edit diagnostics in a fixture, zero network violations | supi-code-intelligence |
| S4 | Pi loads packages as local paths from the shared lockfile tree (single `pi-coding-agent` copy, no duplicate-host warnings) | Clean `pi list`, all resources load | Pi-managed `npm:` installs + lockfile snapshot verified by doctor |
| S5 | permission-system path rules see AFT argument shapes (`edits[]`, multi-file) | Denied path blocked at the inner layer | Outer layer still blocks; document the gap |
| S6 | plan-mode with AFT-hoisted `read` / `grep` | Reads allowed, AFT writes blocked | Exclude hoisted names via the plan-mode config |
| S7 | `logger` from inside `srt` reaches the unified log | `log show --predicate 'process == "logger"'` lists the records | JSONL only, documented |
| S8 | Mock OpenAI-compatible server reachable in the `ci` profile (`127.0.0.1:<port>` allowlisted) | Scripted run completes | Run the mock outside and allow its port |
| S9 | `mise install --locked` for every tool on arm64 and x64 | Locked install on both | Brewfile for the tool that fails, with a version floor in doctor |
| S10 | An AFT daemon started outside the sandbox is not reachable from inside (unix sockets denied) | Connection refused, AFT runs standalone | `AFT_STORAGE_DIR` isolation + document |

---

### Findings from CI (2026-12-21)

| Spike | Finding | Decision |
|---|---|---|
| S1 | Pi TUI crashed with `setRawMode EPERM` inside srt | `allowPty: true` in the base policy. Risk checked: a sandboxed process cannot `TIOCSTI` into its terminal (runtime test), so it cannot type into the user's shell after `pide` exits. Residual: read/write/ioctl on the user's `/dev/ttys*` |
| S1 | Pi takes `~/.pide/agent/trust.json.lock` even to read trust decisions | Only that path (and package state, see write map) is writable in the agent dir; every policy file there is write-denied explicitly |
| — | Pi resolves trust as: `-a`/`-na` → stored decision (nearest ancestor) → `defaultProjectTrust`; `ProjectTrustStore` is exported | `defaultProjectTrust: never`; `pide trust`/`untrust` write the store with Pi's own class, outside the sandbox; checked locally and in CI with `pi list` |
| S7 | `logger -t pide-audit` from inside the sandbox reaches the unified log | Audit mirror works as designed |
| S10 | A unix socket served outside the sandbox cannot be reached from inside | AFT runs its own process per session inside the sandbox |

### Feature findings from the smoke runs (2026-12-22)

| Feature | Finding | Effect |
|---|---|---|
| pi-plan-mode | AFT replaces Pi's native `write`/`edit`, so Plan mode cannot admit a managed Markdown draft (it needs native tools, `docs/command-workflows.md`); it uses the read-only workflow and `plan_mode_complete` | Plans are stored in the session; `~/.pide/agent/pi-plan-mode/drafts` stays unused but writable |
| pi-plan-mode | In print mode `/plan <prompt>` does not reach the model; `PI_PLAN_MODE=1` starts the session in Plan mode (README "Starting in Plan mode") | The smoke run uses the variable |
| pi-plan-mode | The automatic tool policy blocks `bash` in Plan mode | Planning explores with read/grep/AFT tools only |
| pi-remember | Local memory is written to `<project>/.agents/memory/MEMORY.md` (inside the workspace) | No extra sandbox path; it is project content, reviewed like any other file |
| pi-subagents | Worktree isolation needs a clean git tree; worktrees go to `~/.pide/worktrees`, diffs to `~/.pide/state/sessions/subagent-artifacts`; missions are kept in `<agentDir>/missions` (no setting); `git worktree add` tries to edit `.git/config` (always denied; the worktree is still created) | Missions: symlink to `~/.pide/state/missions` (like the permission logs); children run inside the same sandbox |

### Write map (2026-12-21, from package source)

Phase 0 listed what the sandbox denies, not what each component needs. This
table is the missing half. Every new package gets a row before it is added.

| Component | Writes | Network | pide handling |
|---|---|---|---|
| Pi | sessions; `<file>.lock` dirs (proper-lockfile) for `settings.json`, `auth.json`, `models-store.json`, even to read, and the files must exist; `models-store.json` (availability cache) on every start; `trust.json` + `trust.json.lock`; `settings.json` on `/model`, `/settings`, changelog version | model host (`PI_OFFLINE=1`: nothing else) | sessions → `PI_CODING_AGENT_SESSION_DIR`; lock dirs writable; `auth.json` pre-created as read-only `{}` (keys come from the environment); `models-store.json` is a symlink into `~/.pide/state/pi`; found by the Task 4.0 smoke run (Pi said "No models available"); settings and `trust.json` stay read-only (saves fail quietly; trust via `pide trust`, outside) |
| pi-permission-system | `<agentDir>/extensions/pi-permission-system/logs/`; `config.local.json` from the settings modal | none | `logs` is a symlink (made by `pide`) to `~/.pide/state/permission-logs`, writable; the whole `extensions/` tree stays write-denied, so the link cannot be replaced; `config.local.json` denied |
| pi-plan-mode | drafts in `<agentDir>/pi-plan-mode/drafts/<id>/` (dir must be 0700, no symlink); settings `<agentDir>/pi-plan-mode.json` | none | drafts dir writable; settings denied |
| pi-subagents | run state under `os.tmpdir()`; worktrees in `<repo parent>/worktrees` unless `PI_SUBAGENTS_WORKTREE_DIR` | none | `PI_SUBAGENTS_WORKTREE_DIR=~/.pide/worktrees` (writable) |
| pi-remember | project `.agents/memory`, global `REMEMBER_GLOBAL_DIR` | none | `~/.pide/state/memory` |
| AFT | `AFT_STORAGE_DIR`, `AFT_CACHE_DIR`; language servers resolved from project `node_modules/.bin`, AFT's cache or `PATH` | none (hardened config) | `~/.pide/state/aft`, `~/.pide/cache/aft`; LSPs from the toolchain on `PATH`. Smoke run (local, 2026-12-21) found two config gaps: diagnostics are async unless `lsp.diagnostics_on_edit: true` (now on, edits return pyright/TS errors inline), and an explicit `disabled_tools` replaces AFT's default (`aft_move`, `aft_delete` were enabled; AFT's own `bash_*` companions stayed) — both now listed |
| npm | cache; reads `~/.npmrc` (read-denied: may hold tokens) | registries | `npm_config_cache`, `npm_config_userconfig=~/.pide/config/npmrc` (empty) |
| uv | cache; downloads Python from GitHub (blocked) | PyPI | `UV_CACHE_DIR`; `UV_PYTHON_DOWNLOADS=never` |
| Python | `__pycache__` next to sources, including the read-only toolchain stdlib | — | `PYTHONPYCACHEPREFIX=~/.pide/cache/python` (found by the smoke run) |
| git | `.git/config` on `init`/`clone`/`remote` (srt mandatory deny) | git hosts (not allowed) | remote operations outside `pide` (README) |

Other gaps found in the same review and fixed: the workspace grant `.` covered
the whole home directory when `pide` started in `~` (LaunchAgents, `~/.local/bin/pide`),
so `pide` refuses `~`, its ancestors, `~/.pide`, `~/Library`, `~/.local`,
`~/.config`, and `~/Library/LaunchAgents` and `~/.local/bin` are write-denied.
Not fixed in the MVP: model hosts on private networks are blocked by
`deniedResolvedAddresses` (the planned Tailscale exception does not exist yet).
To catch this class of gap automatically, the plan pulls forward a CI run that
exercises every package with a mock LLM and fails on any srt violation (Task 4.0).

### Security pack (2026-12-24, user: security lab work)

- **Decision:** vendor 13 skills and 7 subagents from `wshobson/agents` (MIT, 44k stars) at a pinned commit instead of installing Claude Code plugins.
  - Skills follow the Agent Skills spec, which Pi implements (Pi `docs/skills.md`), so they are copied byte for byte.
  - Claude Code agents become pi-subagents agents (pi-subagents `docs/agents.md`): same system prompt; frontmatter keeps name and description, drops `model` (agents use pide's active model), and adds a strict `tools: read, grep, find, ls, bash` allowlist.
  - Claude Code commands are not vendored: they orchestrate Claude Code's Task tool, which Pi does not have.
- **Supply chain:** `security/vendored-content.json` records the commit, license, review note and SHA-256 of every source and output file; `scripts/check-vendored.sh` (CI) fails on a changed or unlisted file.
- **Review:** an automated scan of every file found no hidden or control characters, no HTML comments, no text aimed at the agent, and no download-and-run. The shell commands in them are analyst examples (memory acquisition, curl timing). The prose was not read line by line; the next update should diff against this commit.
- **Wiring:** `agents/` joins the shared files; `settings.json` gets `subagents.agentScanDirs`; skills load recursively from `~/.pide/share/skills`. The `security` smoke scenario checks that the skills are listed and that `malware-analyst` runs with its prompt and tools.

## 10. Sources

- Pi docs (github.com/earendil-works/pi, `packages/coding-agent/docs`): `packages.md`, `security.md`, `configuration.md`, `settings.md`, `skills.md`, `models-configuration.md`, `containerization.md`, `extensions.md`, `environment-variables.md` (`PI_OFFLINE`, `PI_CODING_AGENT_DIR`), `cli.md`; examples `permission-gate.ts`, `protected-paths.ts`, `plan-mode/`, `subagent/`, `todo.ts`, `bash-spawn-hook.ts`.
- anthropics/sandbox-runtime README (v0.0.84): filesystem/network semantics, credential masking, TLS termination, mandatory deny paths, nested-profile behavior, security limitations.
- cortexkit/aft `docs/config.md`, `docs/tools.md`: hoisted tools, LSP auto-install, TS 7 native LSP, storage/cache env vars, command sandbox.
- gotgenes/pi-packages `pi-permission-system` docs: `configuration.md`, `subagent-integration.md`.
- Package tarballs from the npm registry (static review only, nothing executed).
- Homebrew `docs/Support-Tiers.md` (reviewed 2026-11-19); actions/runner-images README; cirruslabs/tart LICENSE (FSL-1.1-ALv2); mise `docs/dev-tools/mise-lock.md`.
- npm registry metadata, api.npmjs.org downloads, GitHub REST API for stars, issues, licenses and releases.
