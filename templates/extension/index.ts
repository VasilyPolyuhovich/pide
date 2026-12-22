// Pi extension __NAME__. Pi loads this file at start-up (docs/extensions.md
// in the Pi package). Keep logic in lib.ts so it can be tested without Pi.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { greeting, isRisky } from "./lib.ts";

export default function (pi: ExtensionAPI) {
  // A tool the model can call.
  pi.registerTool({
    name: "__TOOL__",
    label: "__NAME__",
    description: "Example tool from the __NAME__ extension: greets someone by name.",
    parameters: Type.Object({ name: Type.String({ description: "Name to greet" }) }),
    async execute(_toolCallId, params) {
      return { content: [{ type: "text", text: greeting(params.name) }], details: {} };
    },
  });

  // A guard on tool calls: block, with a reason the model sees.
  pi.on("tool_call", async (event) => {
    if (event.toolName === "bash" && isRisky(String((event.input as { command?: unknown }).command ?? ""))) {
      return { block: true, reason: "__NAME__: command looks destructive" };
    }
  });
}
