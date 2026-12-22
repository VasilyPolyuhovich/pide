# __NAME__

Pi extension created by `pide new-extension`.

- `index.ts` wires the extension into Pi (a tool and a `tool_call` guard).
- `lib.ts` holds the logic; `lib.test.ts` tests it.

Test: `~/.pide/toolchain/bin/node --test` in this directory.
Pi loads it at the next `pide` start (or `/reload`). Remove the directory
to unload it.
