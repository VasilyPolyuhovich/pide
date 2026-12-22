# Security

## What pide protects against

A coding agent that follows instructions from the code it reads (prompt
injection), a buggy or malicious Pi package, and plain mistakes. The goal is
that such an agent cannot:

- read secrets outside the project: `~/.ssh`, Keychain files, cloud
  credentials, other projects, the rest of `$HOME`;
- read `.env*`, `*.pem`, `*.key` inside the project;
- change its own configuration, policy, packages or trust decisions;
- plant code that runs later outside the sandbox: `.git/hooks`,
  `.git/config`, shell rc files, `~/Library/LaunchAgents`, `~/.local/bin`
  (and with `--profile strict`, CI and editor configs);
- send data to hosts other than the model endpoint and the package
  registries (only the model host under `strict`);
- reach the local network or loopback services through an allowed name.

## How

- **srt sandbox (outer, enforced by the kernel).** Pi and every process it
  starts run under Seatbelt with an allowlist for writes and a denylist for
  reads; network goes through srt's proxy with a domain allowlist and a
  resolved-address check. See `config/sandbox/base.json`.
- **Permission policy (inner).** Refuses or asks for risky tool calls and
  explains why to the model. It is a guide, not the boundary: anything it
  misses is still stopped by srt.
- **Trust outside the sandbox.** `pide trust`, `pide keys`, `pide init`,
  `pide new-extension` run without the sandbox and never start Pi; the agent
  cannot run them for itself because `~/.pide/agent` is not writable.
- **Keys.** Stored in the macOS Keychain (`pide keys set <provider>`), read at
  start outside the sandbox, masked: inside the sandbox the variable holds a
  sentinel, and srt's proxy substitutes the real key only on TLS-verified
  requests to the model host. Also removed from every agent command
  (`env-scrub`). Never written to disk by pide.
- **Supply chain.** Exact versions, lock files with integrity, installs with
  scripts disabled, a review record per package
  (`security/package-reviews.json`) checked in CI, `npm audit signatures` in
  CI, no `curl | sh`.
- **Audit.** Every agent command, allowed or blocked, with exit code, in
  `~/.pide/state/audit/<session>.jsonl` and the unified log
  (`log show --predicate 'eventMessage CONTAINS "pide-audit"'`). Sandbox
  denials are in the unified log too (`eventMessage ENDSWITH "_SBX"`).

## Known limits

- **Key masking depends on srt's TLS termination** (experimental in srt).
  Pi and every process in the sandbox hold only a sentinel; the real key is
  added by srt's proxy, outside the sandbox, on requests to the model host.
  `pide config set mask-keys off` turns this off (then the key is readable inside the
  sandbox, though still removed from agent commands by `env-scrub`).
- **The model endpoint is an exfiltration channel** by nature: whatever the
  agent reads can be sent in a prompt. Keep secrets out of the project.
- **Workspace files are writable.** The agent can change any normal file in
  the project; review changes before committing or running them.
- **Model hosts on private networks are blocked** (srt's resolved-address
  check), so a model on `localhost` or the LAN cannot be used as is.
- **Project files are instructions.** `AGENTS.md`, `.agents/memory/` and
  any file the agent reads can carry prompt injection, and memory written in
  one session is read in the next. Review changes to them like code.
- **The audit log is writable by the agent's user inside the sandbox**
  (`~/.pide/state/audit`), so a compromised session could edit its own
  JSONL. The unified-log copy (`pide-audit`) cannot be edited from the
  sandbox; trust that one.
- **Shared caches** (`~/.pide/cache/npm`, `uv`) are writable by every
  session; a poisoned cache entry could reach another project. Lock files
  with integrity hashes limit this for npm.
- **macOS only**, tested on macOS 15 and 26 (GitHub runners).

## Reporting

Open an issue at <https://github.com/VasilyPolyuhovich/pide/issues>, or for
something sensitive, contact the maintainer privately through GitHub first.
