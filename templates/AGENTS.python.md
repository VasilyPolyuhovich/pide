# Agent instructions

Python project managed with uv. Follow the `python-dev` skill.

## Commands

- Install: `uv sync`
- Run: `uv run python -m <package>`
- Test: `uv run pytest -q`
- Lint and format: `ruff format . && ruff check --fix .`
- Docs lint: `markdownlint-cli2 "**/*.md"`

## Rules

- Every change keeps `ruff check`, pyright diagnostics and `pytest` clean.
- New behaviour comes with a test.
- Dependencies only through `uv add`; commit `uv.lock`.
- Do not commit secrets or `.env` files.

## Memory

Durable project facts (decisions, quirks, conventions) go to project memory
(`memory_write`), stored in `.agents/memory/` and committed with the code.
