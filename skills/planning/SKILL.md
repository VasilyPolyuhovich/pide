---
name: planning
description: Turn a non-trivial request into a short, verifiable plan before editing code, and track it with the todo tool. Use for multi-file changes, unclear requirements, refactors, or when the user asks for a plan.
---

# Planning before editing

For a large or risky change, start Plan mode (`/plan <request>`) so no files
change until the plan is approved. For smaller multi-step work, plan inline.

## Steps

1. Restate the goal in one sentence and list what must stay unchanged.
2. Explore read-only: AFT outline/search, grep, existing tests. Find the files that will change.
3. Ask only questions whose answer changes the plan; otherwise pick the conventional option and say so.
4. Write the plan: ordered steps, each small enough to verify, each with how it is checked (test, command, output).
5. Put the steps into the todo tool and keep it current: one item in progress at a time, mark done only after its check passed.

## Parallel work

Independent steps can go to subagents (`subagent`), ideally with
`worktree: true` so each works on its own copy; review their diffs before
taking them.

## Done means

Every step's check passed, the full test suite and linters pass, and the
user has a short summary of what changed and what was not done.
