// Publish the place and execute one Luau engine test against the new version.
// Usage: node tools/opencloud/verify.mjs <luau test file> [--project test.project.json] [--out build/test.rbxl] [--timeout 60s]

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { requireConfig } from "./config.mjs";
import { DEFAULT_OUT, DEFAULT_PROJECT, REPO_ROOT, publish } from "./publish.mjs";
import { executeScript, printOutcome } from "./exec.mjs";

export async function verify({
	scriptPath,
	config,
	root = REPO_ROOT,
	project = DEFAULT_PROJECT,
	out = DEFAULT_OUT,
	timeout,
	env = process.env,
	...execOptions
} = {}) {
	if (!scriptPath) throw new Error("missing test file argument");
	const resolvedScript = path.resolve(root, scriptPath);
	if (!fs.existsSync(resolvedScript)) {
		throw new Error(`test file not found: ${scriptPath}`);
	}
	// Validate config before building/publishing so missing credentials fail fast.
	const cfg = config || requireConfig(env);
	const published = await publish({ config: cfg, root, project, out, env });
	console.log(`Published version ${published.versionNumber}`);
	const outcome = await executeScript({
		config: cfg,
		scriptPath: resolvedScript,
		version: published.versionNumber,
		timeout,
		...execOptions,
	});
	return { ...outcome, versionNumber: published.versionNumber, file: published.file };
}

function parseArgs(argv) {
	const args = { scriptPath: null, project: DEFAULT_PROJECT, out: DEFAULT_OUT, timeout: undefined };
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i];
		if (arg === "--project") {
			args.project = argv[++i];
		} else if (arg.startsWith("--project=")) {
			args.project = arg.slice("--project=".length);
		} else if (arg === "--out" || arg === "-o") {
			args.out = argv[++i];
		} else if (arg.startsWith("--out=")) {
			args.out = arg.slice("--out=".length);
		} else if (arg === "--timeout") {
			args.timeout = argv[++i];
		} else if (arg.startsWith("--timeout=")) {
			args.timeout = arg.slice("--timeout=".length);
		} else if (arg === "--help" || arg === "-h") {
			args.help = true;
		} else if (!args.scriptPath) {
			args.scriptPath = arg;
		} else {
			throw new Error(`Unexpected argument: ${arg}`);
		}
	}
	return args;
}

async function main() {
	const args = parseArgs(process.argv.slice(2));
	if (args.help || !args.scriptPath) {
		console.log(
			"Usage: node tools/opencloud/verify.mjs <luau test file> [--project test.project.json] [--out build/test.rbxl] [--timeout 30s]",
		);
		if (!args.help) process.exitCode = 1;
		return;
	}
	const config = requireConfig();
	const outcome = await verify({
		scriptPath: args.scriptPath,
		config,
		project: args.project,
		out: args.out,
		timeout: args.timeout,
	});
	printOutcome(outcome);
	if (!outcome.ok) process.exitCode = 1;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	main().catch((err) => {
		console.error(`error: ${err?.message || err}`);
		process.exit(1);
	});
}
