---
name: markdown-docs
description: Write and fix Markdown documentation (README, guides, ADRs) and check it with markdownlint-cli2 and prettier. Use when creating or editing .md files or when asked to document code.
---

# Markdown documentation

## Writing

- One `#` title per file; headings increase one level at a time.
- Short paragraphs; lists for steps and options; tables only for real comparisons.
- Code blocks always name a language (`bash`, `python`, `text`).
- Commands the reader runs go in code blocks, exactly as typed.
- Link to files with relative paths; check that they exist.
- Write for the reader who arrives cold: what it is, how to use it, where to go next.

## Checking

1. `markdownlint-cli2 "**/*.md"` (uses the project `.markdownlint-cli2.jsonc` when present).
2. `prettier --check "**/*.md"`; `--write` to fix formatting.
3. Fix lint errors rather than disabling rules; if a rule really does not fit the project, change it in the config file with a comment saying why.

## Structure for a README

Title and one-line summary, install, quick start, usage, configuration,
development (build, test, lint), license.
