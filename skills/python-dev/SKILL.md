---
name: python-dev
description: Set up, run, test, lint and type-check Python projects with uv, ruff and pyright inside pide. Use when creating a Python project, adding dependencies, running tests, or fixing lint and type errors.
---

# Python development with uv, ruff and pyright

pide ships uv, ruff and Python from its locked toolchain; use them instead of
pip, virtualenv or a system Python.

## Project setup

- New project: `uv init --app <name>` (or `--lib`). Commit `pyproject.toml` and `uv.lock`.
- Add a dependency: `uv add <pkg>`; dev-only: `uv add --dev pytest`.
- Run anything through the project environment: `uv run python -m <module>`, `uv run pytest`.
- Do not run `pip install` or edit `.venv` by hand; `uv sync` restores it from the lock.

## Checks, in this order

1. `ruff format .` then `ruff check --fix .` and fix what remains.
2. Type errors arrive after each edit as AFT diagnostics (pyright). Fix them before moving on; do not silence them with `# type: ignore` unless the reason is written next to it.
3. `uv run pytest -q`; for one test `uv run pytest -q path/test_x.py::test_name`.

## Sandbox notes

- The network is limited to an allowlist: PyPI works, arbitrary hosts do not. If `uv add` fails with a proxy error, the host is not allowed; tell the user instead of retrying.
- uv may not download other Python versions (`UV_PYTHON_DOWNLOADS=never`). Use the toolchain Python version, or ask the user to install another one outside the agent.
- Write only inside the project. Caches go to `~/.pide/cache` automatically.

## Style

- Type hints on public functions; `from __future__ import annotations` is not needed on 3.12+.
- Small functions, explicit errors, no bare `except:`.
- Tests next to behaviour: one test per behaviour, named after it.
