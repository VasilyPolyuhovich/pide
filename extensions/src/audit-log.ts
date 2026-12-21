/**
 * audit-log: record every shell command the agent runs (bash tool) and every
 * `!` command the user runs, with its outcome (TASK 5.3, plan Task 5.2).
 *
 * One JSONL file per session in $PIDE_AUDIT_DIR (pide sets
 * ~/.pide/state/audit), mode 0600, rotated at 10 MiB; each record is also
 * sent to the unified log with `logger -t pide-audit`, which the agent cannot
 * rewrite. Environment values are never recorded.
 */
import { execFile } from "node:child_process";
import { appendFileSync, chmodSync, existsSync, mkdirSync, renameSync, statSync } from "node:fs";
import { join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const MAX_BYTES = 10 * 1024 * 1024;

type Pending = { command: string; started: number };

function textOf(content: unknown): string {
  if (!Array.isArray(content)) return "";
  return content
    .map((c) => (c && typeof c === "object" && "text" in c ? String((c as { text: unknown }).text) : ""))
    .join("\n");
}

export function write(dir: string, session: string, record: Record<string, unknown>): void {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const file = join(dir, `${session.replace(/[^A-Za-z0-9_.-]/g, "_")}.jsonl`);
  if (existsSync(file) && statSync(file).size > MAX_BYTES) renameSync(file, `${file}.1`);
  const line = JSON.stringify(record);
  appendFileSync(file, `${line}\n`, { mode: 0o600 });
  chmodSync(file, 0o600);
  execFile("/usr/bin/logger", ["-t", "pide-audit", line], () => {});
}

export default function (pi: ExtensionAPI) {
  const dir = process.env.PIDE_AUDIT_DIR;
  if (!dir) return;
  const pending = new Map<string, Pending>();
  const sessionOf = (ctx: { sessionManager?: { getSessionId?: () => string } }) =>
    ctx.sessionManager?.getSessionId?.() ?? "unknown";

  // tool_execution_start/end fire for every call, including ones a
  // tool_call handler (pi-permission-system) blocks; tool_result does not.
  pi.on("tool_execution_start", async (event) => {
    if (event.toolName !== "bash") return;
    const command = String((event.args as { command?: unknown } | undefined)?.command ?? "");
    pending.set(event.toolCallId, { command, started: Date.now() });
  });

  pi.on("tool_execution_end", async (event, ctx) => {
    if (event.toolName !== "bash") return;
    const p = pending.get(event.toolCallId);
    pending.delete(event.toolCallId);
    const text = textOf((event.result as { content?: unknown } | undefined)?.content);
    const ran = event.durationMs !== undefined;
    const exit = /exit(?:ed with)? code (\d+)/i.exec(text);
    write(dir, sessionOf(ctx), {
      ts: new Date().toISOString(),
      session: sessionOf(ctx),
      source: "agent",
      cwd: process.cwd(),
      command: p?.command ?? "",
      decision: ran ? "allowed" : "blocked",
      exitCode: ran ? (exit ? Number(exit[1]) : event.isError ? null : 0) : null,
      isError: Boolean(event.isError),
      durationMs: event.durationMs ?? null,
      ...(event.isError ? { error: text.slice(0, 300) } : {}),
    });
  });

  pi.on("user_bash", async (event, ctx) => {
    write(dir, sessionOf(ctx), {
      ts: new Date().toISOString(),
      session: sessionOf(ctx),
      source: "user",
      cwd: event.cwd,
      command: event.command,
    });
  });
}
