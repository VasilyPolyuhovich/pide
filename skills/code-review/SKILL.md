---
name: code-review
description: Review a diff or a set of files for correctness bugs, security problems and missing tests, and report findings ranked by severity. Use when asked to review code, a branch, a pull request or uncommitted changes.
---

# Code review

## Get the change

- Uncommitted: `git diff` and `git diff --staged`.
- Branch: `git diff <base>...HEAD` (base is usually `main` or `develop`).
- Read the surrounding code with AFT outline and zoom before judging a hunk.

## What to look for, in order

1. Correctness: wrong conditions, off-by-one, unhandled errors, null/undefined paths, races, resource leaks.
2. Security: input reaching shells, SQL, paths or HTML unescaped; secrets in code or logs; weakened permissions.
3. Behaviour changes without tests; tests that cannot fail.
4. API and data compatibility: renamed fields, changed defaults, migrations.
5. Only then readability and naming.

## Report

For each finding: file and line, what is wrong, a concrete input or state
that triggers it, and the smallest fix. Rank from most severe. Say plainly
when nothing serious was found; do not pad the list with style nits.
Do not change code during a review unless asked.
