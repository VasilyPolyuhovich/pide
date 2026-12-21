# Testing

## Rule

The real installer never runs on a developer Mac. Locally only `--dry-run`
and unit tests run. Real installs run only on GitHub-hosted macOS runners
(`macos-15`, `macos-26`). A disposable VM (Tart) is deferred; the decision is
revisited before M6 (see `IMPLEMENTATION_PLAN.md`, Task 0.2).

## CI harness (`tests/ci/`)

A GitHub runner is not a clean Mac: Homebrew, Node and Python are
preinstalled. The harness narrows the gap:

| Script | Purpose |
|---|---|
| `run.sh <cmd>` | Runs a command with a scratch `HOME` (`$RUNNER_TEMP/home`), `PATH=/usr/bin:/bin:/usr/sbin:/sbin` and an emptied environment. Refuses to run unless `CI=true` and `RUNNER_TEMP` are set |
| `clean-path.sh` | The environment definition, sourced by `run.sh` |
| `snapshot.sh <file>` | Read-only listing of `HOME` contents, Homebrew formulas and `pide.*` Keychain service names; two snapshots are compared with `diff` to prove uninstall leaves nothing behind |
| `harness.bats` | Tests for the scripts above; safe to run locally |

Run the harness tests locally:

```sh
bats tests/ci/harness.bats
```

## What CI proves and what it cannot

| Proven in CI | Not provable in CI |
|---|---|
| Install from scratch HOME, idempotency, uninstall diff | Install on a Mac without Homebrew/Node preinstalled in system paths |
| Sandbox escape and masking tests | Keychain GUI prompts |
| Pi start under a pty inside the sandbox | Interactive TUI behaviour |

## Deferred manual checklist

Run in a disposable environment once one is approved (revisit before M6):

- [ ] TUI: resize, fullscreen, `/tree`, exit
- [ ] `/plan`, todo overlay
- [ ] Two parallel subagents (worktrees under `~/.pide/worktrees`); a subagent `ask` forwarded to the parent UI
- [ ] `/tree` fork, AFT checkpoint restore
- [ ] `pide keys` Keychain prompts
