/**
 * env-scrub: remove pide's provider API keys from the environment of every
 * command the agent runs with the bash tool (DECISIONS 4.3, plan M5).
 *
 * pide exports PIDE_<PROVIDER>_API_KEY so Pi can call the model. Pi itself
 * needs it; the commands the model asks for do not. This narrows, not closes,
 * the gap: a command can still look for the value elsewhere (DECISIONS 4.3
 * residual risk; full fix is srt credential masking, M10).
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { createBashTool } from "@earendil-works/pi-coding-agent";

export const SECRET_ENV = /^PIDE_[A-Z0-9_]*_API_KEY$/;

export function scrubEnv(env: NodeJS.ProcessEnv | Record<string, string | undefined>): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, value] of Object.entries(env)) {
    if (value !== undefined && !SECRET_ENV.test(key)) out[key] = value;
  }
  return out;
}

export default function (pi: ExtensionAPI) {
  const bash = createBashTool(process.cwd(), {
    spawnHook: ({ command, cwd, env }) => ({ command, cwd, env: scrubEnv(env) }),
  });
  pi.registerTool({
    ...bash,
    execute: async (id, params, signal, onUpdate) => bash.execute(id, params, signal, onUpdate),
  });
}
