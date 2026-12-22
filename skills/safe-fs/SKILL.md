---
name: safe-fs
description: Rules for working safely with files, git and commands inside the pide sandbox. Use before deleting or moving files, rewriting git history, running unfamiliar scripts, or when a command fails with "Operation not permitted" or a permission-policy denial.
---

# Working safely in the pide sandbox

## What the sandbox allows

- Read and write inside the project directory; read the toolchain.
- No access to `~/.ssh`, credentials, `.env*`, `*.pem`, `*.key`; no writes to `.git/hooks` or `.git/config`.
- Network only to allow-listed hosts.
- Some commands (`sudo`, destructive git operations, reads outside the project) are refused or need the user's approval by policy.

## When something is denied

`Operation not permitted`, a proxy error, or "Denied by policy" means the
boundary worked. Do not try another route to the same place (other paths,
symlinks, copies, encodings). Tell the user what was blocked and why you
needed it; they can change the policy outside the agent.

## Destructive changes

- Before deleting or overwriting, look at the target (`git status`, `ls`, read the file).
- Prefer reversible steps: `git stash`, a new branch, moving to a backup instead of `rm -rf`.
- Never `git push --force`, `git reset --hard` on shared branches, or delete branches without being asked.
- Do not run scripts downloaded from the internet or pipe them into a shell.

## Secrets

Never print, copy or write API keys or tokens. If a file appears to contain
one, stop and tell the user instead of quoting it.
