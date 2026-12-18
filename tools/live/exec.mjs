// Run a Luau file against the published place: node tools/live/exec.mjs <file.luau> [--version N]
import fs from "node:fs";
import { requireConfig } from "../opencloud/config.mjs";
import { executeScript } from "../opencloud/exec.mjs";

const [file, ...rest] = process.argv.slice(2);
const vi = rest.indexOf("--version");
const version = vi >= 0 ? Number(rest[vi + 1]) : undefined;
const outcome = await executeScript({
	config: requireConfig(),
	script: fs.readFileSync(file, "utf8"),
	version,
	maxCreateRetries: 10,
});
for (const line of outcome.logs || []) console.log(typeof line === "string" ? line : JSON.stringify(line));
console.log("STATE", outcome.state, outcome.error ? JSON.stringify(outcome.error) : "");
if (outcome.result !== undefined) console.log("RESULT", JSON.stringify(outcome.result));
process.exit(outcome.ok ? 0 : 1);
