// Build a place with Rojo and publish it via the Open Cloud Place Publishing API.
// Usage: node tools/opencloud/publish.mjs [project.json] [--out build/test.rbxl]

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { requireConfig } from "./config.mjs";
import { OpenCloudClient } from "./client.mjs";

export const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
export const DEFAULT_PROJECT = "test.project.json";
export const DEFAULT_OUT = "build/test.rbxl";

export function findRojo(env = process.env) {
	if (env.ROJO) return env.ROJO;
	const rokit = path.join(os.homedir(), ".rokit", "bin", "rojo");
	if (fs.existsSync(rokit)) return rokit;
	return "rojo";
}

export function buildPlace({
	root = REPO_ROOT,
	project = DEFAULT_PROJECT,
	out = DEFAULT_OUT,
	env = process.env,
}) {
	const rojo = findRojo(env);
	const outPath = path.resolve(root, out);
	fs.mkdirSync(path.dirname(outPath), { recursive: true });
	const result = spawnSync(rojo, ["build", project, "-o", out], {
		cwd: root,
		env,
		encoding: "utf8",
	});
	if (result.error) {
		throw new Error(`failed to run rojo (${rojo}): ${result.error.message}`);
	}
	if (result.status !== 0) {
		const detail = [result.stdout, result.stderr].filter(Boolean).join("\n").trim();
		throw new Error(`rojo build failed with exit code ${result.status}${detail ? `:\n${detail}` : ""}`);
	}
	if (!fs.existsSync(outPath)) {
		throw new Error(`rojo build succeeded but ${out} was not created`);
	}
	return outPath;
}

export async function publishPlace({ config, file, fetchImpl, client }) {
	const bytes = fs.readFileSync(file);
	const api = client || new OpenCloudClient({ apiBase: config.apiBase, apiKey: config.apiKey, fetchImpl });
	const { universeId, placeId } = config;
	const response = await api.request(
		"POST",
		`/universes/v1/${universeId}/places/${placeId}/versions?versionType=Saved`,
		{
			headers: { "content-type": "application/octet-stream" },
			body: bytes,
			label: "Publish place",
		},
	);
	if (!response || typeof response.versionNumber !== "number") {
		throw new Error(`Unexpected publish response: ${JSON.stringify(response)}`);
	}
	return { versionNumber: response.versionNumber, response, bytes: bytes.length };
}

export async function publish({
	config,
	root = REPO_ROOT,
	project = DEFAULT_PROJECT,
	out = DEFAULT_OUT,
	env = process.env,
	fetchImpl,
	client,
} = {}) {
	const cfg = config || requireConfig(env);
	const file = buildPlace({ root, project, out, env });
	const result = await publishPlace({ config: cfg, file, fetchImpl, client });
	return { ...result, file };
}

function parseArgs(argv) {
	let project = DEFAULT_PROJECT;
	let out = DEFAULT_OUT;
	const positional = [];
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i];
		if (arg === "--out" || arg === "-o") {
			out = argv[++i];
		} else if (arg.startsWith("--out=")) {
			out = arg.slice("--out=".length);
		} else if (arg === "--project") {
			project = argv[++i];
		} else if (arg.startsWith("--project=")) {
			project = arg.slice("--project=".length);
		} else if (arg === "--help" || arg === "-h") {
			project = null;
		} else {
			positional.push(arg);
		}
	}
	if (project !== null && positional[0]) project = positional[0];
	return { project, out };
}

async function main() {
	const { project, out } = parseArgs(process.argv.slice(2));
	if (project === null) {
		console.log("Usage: node tools/opencloud/publish.mjs [project.json] [--out build/test.rbxl]");
		return;
	}
	const config = requireConfig();
	const result = await publish({ config, project, out });
	console.log(`Built ${path.relative(REPO_ROOT, result.file) || result.file} (${result.bytes} bytes)`);
	console.log(`Published version ${result.versionNumber}`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	main().catch((err) => {
		console.error(`error: ${err?.message || err}`);
		process.exit(1);
	});
}
