# Extending pide

All of these are done by you, outside the agent: the sandbox cannot write
`~/.pide/agent` or `~/.pide/share`.

## Skills

Put a skill directory with a `SKILL.md` in `~/.pide/agent/skills/`:

```text
~/.pide/agent/skills/my-skill/SKILL.md
```

```markdown
---
name: my-skill
description: What it does and when to use it (the model routes on this).
---

# My skill

Instructions...
```

Name rules: lowercase letters, digits, single hyphens, at most 64
characters, same as the directory. Pi loads it at the next start; use
`/skill:my-skill` to force it. Project skills (`.agents/skills/`) load only in
trusted projects (`pide trust`).

To add a skill to pide itself, put it in `skills/` in this repo;
`tests/bats/skills.bats` checks the frontmatter.

## Extensions

```bash
pide new-extension my-guard
```

creates `~/.pide/agent/extensions/my-guard/` with a tool, a `tool_call`
guard, logic in `lib.ts` and tests in `lib.test.ts`
(`~/.pide/toolchain/bin/node --test`). Pi API: `docs/extensions.md` in the
Pi package (`~/.pide/toolchain/node_modules/@earendil-works/pi-coding-agent/docs`).

pide's own extensions live in `extensions/src/` and load last.

To adapt a third-party extension, copy its source into `extensions/src/`
(keep its license header and note the origin and commit), review it like a
package, add it to `pi.extensions` in `extensions/package.json`, and remove
the original package if it was installed.

## Pi packages

A package must be pinned, locked and reviewed:

1. Add it with an exact version to `toolchain/package.json` and update the
   lock: `cd toolchain && npm install --package-lock-only --ignore-scripts`.
2. Read its code (install scripts, network access, files it writes; see the
   write map in [DECISIONS.md](DECISIONS.md)) and add an entry to
   `security/package-reviews.json` with the lock file's integrity.
3. Add it to `NPM_PACKAGES` in `install.sh`.
4. If it writes outside the project, give it a place in `~/.pide/state` or
   `~/.pide/cache` (environment variable or symlink in `lib/launch.sh`) and
   allow that path in `config/sandbox/base.json`.
5. Run `scripts/check-pins.sh`, `scripts/check-reviews.sh`, the unit tests,
   and let CI run the smoke scenarios: any new sandbox denial fails them.

## Permission policy

`config/permissions/config.json` (installed to
`~/.pide/agent/extensions/pi-permission-system/config.json`). Edit the repo
file and re-run `./install.sh`, or edit the installed copy outside the agent.

## Profiles

`config/profiles/<name>.json` may set `network` (`default`, `model`, `none`)
and add `extraDenyRead` / `extraDenyWrite`; nothing else, so a profile can
only tighten the base policy. Use with `pide --profile <name>`.
