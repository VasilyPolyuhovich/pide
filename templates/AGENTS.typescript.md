# Agent instructions

TypeScript project on Node with npm. Follow the `typescript-dev` skill.

## Commands

- Install: `npm ci`
- Type-check: `npx tsc --noEmit`
- Test: `npm test`
- Format: `npx prettier --write .`
- Docs lint: `markdownlint-cli2 "**/*.md"`

## Rules

- `strict` TypeScript; no `any` or `@ts-ignore` without a written reason.
- Every change keeps type-check and tests green.
- New dependencies are reviewed; prefer `--ignore-scripts`; commit `package-lock.json`.
- Do not commit secrets or `.env` files.

## Memory

Durable project facts (decisions, quirks, conventions) go to project memory
(`memory_write`), stored in `.agents/memory/` and committed with the code.
