# Updating

Nothing updates itself: Pi runs with `PI_OFFLINE=1` and packages are local
paths. Every update is a change in this repo, reviewed and tested in CI, then
installed with `./install.sh`.

## Update an installed machine

```bash
cd pide && git pull
./install.sh --dry-run     # what will change
./install.sh               # idempotent; keeps keys, trust and state
pide doctor
```

## Bump a tool (Node, Python, uv, ruff, ripgrep, fd)

1. Change the version in `toolchain/mise.toml`.
2. In `toolchain/`: `~/.pide/toolchain/bin/mise lock --bump <tool>` (writes the version and checksums to `mise.lock`).
3. `scripts/check-pins.sh`.

## Bump an npm package (Pi, srt, Pi packages, language servers)

1. Read the changelog and the diff between the versions (install scripts,
   new network access, new files written outside the project).
2. Change the exact version in `toolchain/package.json`, then
   `cd toolchain && npm install --package-lock-only --ignore-scripts`.
3. Update its entry in `security/package-reviews.json`: version, the new
   `integrity` from `package-lock.json`, reviewer, date, notes.
4. `scripts/check-pins.sh && scripts/check-reviews.sh`.
5. Open a PR. CI runs the escape tests and the smoke scenarios with the
   mock model; a new sandbox denial or a changed tool shape fails them.

For Pi itself, also check `docs/` in the new version for changes to
settings, trust, lock files or environment variables (see the write map in
[DECISIONS.md](DECISIONS.md)).

## Cadence

Pi ships about weekly. Bump once a month (or for a security fix), one PR per
bump, so a regression points at one change.

## Downgrade

Check out the previous tag or commit and run `./install.sh` again.
