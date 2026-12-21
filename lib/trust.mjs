// Read or change Pi's project trust store from outside the sandbox, with
// Pi's own ProjectTrustStore (same file format and lock as Pi itself).
//
//   node trust.mjs <pi-package-dir> get <dir>          -> true | false | none
//   node trust.mjs <pi-package-dir> set <dir> <true|false>
//
// The agent dir comes from PI_CODING_AGENT_DIR.
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const [piDir, command, dir, value] = process.argv.slice(2);
const agentDir = process.env.PI_CODING_AGENT_DIR;
if (!piDir || !dir || !agentDir || !["get", "set"].includes(command)) {
  console.error("usage: trust.mjs <pi-package-dir> get|set <dir> [true|false] (needs PI_CODING_AGENT_DIR)");
  process.exit(2);
}
const { ProjectTrustStore } = await import(pathToFileURL(join(piDir, "dist", "index.js")).href);
const store = new ProjectTrustStore(agentDir);
const cwd = resolve(dir);
if (command === "get") {
  const decision = store.get(cwd);
  console.log(decision === null ? "none" : String(decision));
} else {
  if (value !== "true" && value !== "false") {
    console.error("set needs true or false");
    process.exit(2);
  }
  store.set(cwd, value === "true");
}
