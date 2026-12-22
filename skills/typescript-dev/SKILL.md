---
name: typescript-dev
description: Build, type-check, format and test TypeScript/Node.js projects with npm, tsc and prettier inside pide. Use when creating a TypeScript project, adding packages, or fixing type, lint or test failures.
---

# TypeScript development

pide ships Node and npm from its locked toolchain, plus the TypeScript
language server and prettier.

## Project setup

- New project: `npm init -y`, then `npm install --save-dev typescript @types/node` and `npx tsc --init --strict`.
- Prefer `npm ci` when a `package-lock.json` exists; commit the lock file.
- Never run install scripts from packages you have not reviewed; prefer `npm install --ignore-scripts` for new dependencies and mention any package that needs scripts.

## Checks, in this order

1. Type errors arrive after each edit as AFT diagnostics (TypeScript server). Fix them; do not use `any` or `@ts-ignore` without a written reason.
2. `npx tsc --noEmit` for the whole project.
3. `npx prettier --write <changed files>`.
4. Tests: `npm test` (or the runner the project already uses: vitest, node --test, jest).

## Sandbox notes

- The npm registry is reachable; other hosts may not be. If a request fails with a proxy error, report the host instead of retrying.
- Write only inside the project. The npm cache lives in `~/.pide/cache/npm`.
- Global installs (`npm install -g`) are not possible; use `npx` or a dev dependency.

## Style

- `strict` on; explicit return types on exported functions.
- ES modules (`"type": "module"`) for new projects.
- Narrow types with checks instead of casts.
