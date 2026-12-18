#!/usr/bin/env node
// Capture real Roblox engine geometry for the OpenUI examples.
//
// For each (example, theme, device) job this embeds the example source text into
// tools/live/geometry.luau (as a long-bracket string), runs a batch of jobs through
// Open Cloud Luau Execution on the published place, and writes the serialized
// engine GUI tree to build/live-geometry/<theme>/<device>/<example>.json.
//
// Usage:
//   node tools/live/geometry.mjs [--only <example-substring>]
//     [--theme fantasy|scifi|cartoon|clean] [--device desktop|phone]
//     [--version N] [--batch N] [--out <dir>]
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { requireConfig } from "../opencloud/config.mjs";
import { executeScript } from "../opencloud/exec.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, "../..");
const TEMPLATE_PATH = path.join(HERE, "geometry.luau");
const EXAMPLES_DIR = path.join(REPO_ROOT, "library/examples");
const DEFAULT_OUT = path.join(REPO_ROOT, "build/live-geometry");
const ALL_THEMES = ["fantasy", "scifi", "cartoon", "clean"];
const DEVICES = {
	desktop: { viewport: [1280, 720], contentWidth: 420, touch: false },
	phone: { viewport: [844, 390], contentWidth: 360, touch: true },
};
const MARKER = "\t-- @@JOBS@@";
const MAX_SCRIPT_BYTES = 1024 * 1024;
const CHUNK_RE = /^GEOM1\|([^|]+)\|(\d+)\|(\d+)\|(.*)$/s;

// Force identity encoding: larger task responses can otherwise trip Node's
// undici zstd decoder before we get to page through logs.
function identityFetch(url, opts = {}) {
	return fetch(url, {
		...opts,
		headers: { ...(opts.headers || {}), "accept-encoding": "identity" },
	});
}

function collectChunkedResults(logs, batch) {
	const records = new Map();
	for (const raw of logs || []) {
		const line = typeof raw === "string" ? raw : String(raw);
		const m = CHUNK_RE.exec(line);
		if (!m) continue;
		const id = m[1];
		const seq = Number(m[2]);
		const total = Number(m[3]);
		let rec = records.get(id);
		if (!rec) {
			rec = { total, parts: new Map() };
			records.set(id, rec);
		}
		rec.total = total;
		rec.parts.set(seq, m[4]);
	}
	const byId = new Map();
	for (const job of batch) {
		const rec = records.get(job.id);
		if (!rec) throw new Error(`no output chunks for ${job.id}`);
		let json = "";
		for (let i = 1; i <= rec.total; i++) {
			if (!rec.parts.has(i)) {
				throw new Error(`missing output chunk ${i}/${rec.total} for ${job.id}`);
			}
			json += rec.parts.get(i);
		}
		let parsed;
		try {
			parsed = JSON.parse(json);
		} catch (err) {
			throw new Error(`invalid JSON for ${job.id}: ${err.message}`);
		}
		byId.set(job.id, parsed);
	}
	return batch.map((job) => byId.get(job.id));
}

function usage() {
	return (
		"Usage: node tools/live/geometry.mjs [--only <example-substring>] " +
		"[--theme fantasy|scifi|cartoon|clean] [--device desktop|phone] " +
		"[--version N] [--batch N] [--out <dir>]"
	);
}

function parseArgs(argv) {
	const args = {
		only: null,
		theme: null,
		device: null,
		version: undefined,
		batch: 15,
		out: DEFAULT_OUT,
		help: false,
	};
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		const eq = a.indexOf("=");
		const flag = eq >= 0 ? a.slice(0, eq) : a;
		const inline = eq >= 0 ? a.slice(eq + 1) : null;
		const value = () => {
			if (inline !== null) return inline;
			if (i + 1 >= argv.length) throw new Error(`Missing value for ${flag}`);
			return argv[++i];
		};
		if (a === "-h" || a === "--help") {
			args.help = true;
		} else if (flag === "--only") {
			args.only = value();
		} else if (flag === "--skip") {
			args.skip = value();
		} else if (flag === "--theme") {
			args.theme = value();
		} else if (flag === "--device") {
			args.device = value();
		} else if (flag === "--version") {
			const raw = value();
			if (!/^\d+$/.test(raw)) throw new Error(`--version must be numeric (got ${JSON.stringify(raw)})`);
			args.version = Number(raw);
		} else if (flag === "--batch") {
			const raw = Number(value());
			if (!Number.isInteger(raw) || raw < 1) throw new Error("--batch must be a positive integer");
			args.batch = raw;
		} else if (flag === "--out") {
			args.out = path.resolve(process.cwd(), value());
		} else {
			throw new Error(`Unknown argument: ${a}`);
		}
	}
	if (args.theme !== null && !ALL_THEMES.includes(args.theme)) {
		throw new Error(`--theme must be one of ${ALL_THEMES.join(", ")}`);
	}
	if (args.device !== null && !Object.hasOwn(DEVICES, args.device)) {
		throw new Error(`--device must be one of ${Object.keys(DEVICES).join(", ")}`);
	}
	return args;
}

function longBracket(text) {
	let eq = "";
	while (text.includes("]" + eq + "]")) eq += "=";
	return `[${eq}[${text}]${eq}]`;
}

function jobLiteral(job) {
	return [
		"\t{",
		`\t\tid = ${JSON.stringify(job.id)},`,
		`\t\texample = ${JSON.stringify(job.example)},`,
		`\t\ttheme = ${JSON.stringify(job.theme)},`,
		`\t\tdevice = ${JSON.stringify(job.device)},`,
		`\t\tviewport = { ${job.viewport[0]}, ${job.viewport[1]} },`,
		`\t\ttouch = ${job.touch ? "true" : "false"},`,
		`\t\tcontentWidth = ${job.contentWidth},`,
		`\t\tsource = ${longBracket(job.source)},`,
		"\t},",
	].join("\n");
}

function buildScript(template, jobs) {
	if (!template.includes(MARKER)) {
		throw new Error(`geometry.luau template is missing marker ${JSON.stringify(MARKER)}`);
	}
	return template.replace(MARKER, jobs.map(jobLiteral).join("\n"));
}

function listExamples() {
	return fs
		.readdirSync(EXAMPLES_DIR)
		.filter((name) => name.endsWith(".oui"))
		.sort()
		.map((file) => ({
			file,
			name: file.slice(0, -4),
			source: fs.readFileSync(path.join(EXAMPLES_DIR, file), "utf8"),
		}));
}

function buildJobs(args) {
	const examples = listExamples().filter(
		(example) =>
			(args.only === null || example.name.includes(args.only)) &&
			(!args.skip || !example.name.includes(args.skip)),
	);
	const themes = args.theme ? [args.theme] : ALL_THEMES;
	const devices = args.device ? [args.device] : Object.keys(DEVICES);
	const jobs = [];
	for (const theme of themes) {
		for (const deviceName of devices) {
			const dev = DEVICES[deviceName];
			for (const example of examples) {
				jobs.push({
					id: `${theme}/${deviceName}/${example.name}`,
					example: example.name,
					theme,
					device: deviceName,
					viewport: dev.viewport,
					contentWidth: dev.contentWidth,
					touch: dev.touch,
					source: example.source,
				});
			}
		}
	}
	return jobs;
}

function sleep(ms) {
	return new Promise((resolve) => setTimeout(resolve, Math.max(0, ms)));
}

function saveResult(result, outRoot) {
	const dir = path.join(outRoot, result.theme, result.device);
	fs.mkdirSync(dir, { recursive: true });
	const file = path.join(dir, `${result.example}.json`);
	fs.writeFileSync(file, JSON.stringify(result) + "\n");
	return file;
}

function failureMessage(outcome) {
	const parts = [];
	if (outcome.error && (outcome.error.message || outcome.error.code)) {
		parts.push(`${outcome.error.code ? `${outcome.error.code}: ` : ""}${outcome.error.message || ""}`);
	}
	if (outcome.state) parts.push(`state=${outcome.state}`);
	if (outcome.logs && outcome.logs.length > 0) {
		parts.push(`logs=${JSON.stringify(outcome.logs.slice(-4).map((l) => String(l).slice(0, 300)))}`);
	}
	return parts.join(" ") || "unknown task failure";
}

async function main() {
	let args;
	try {
		args = parseArgs(process.argv.slice(2));
	} catch (err) {
		console.error(err.message);
		console.error(usage());
		process.exit(1);
	}
	if (args.help) {
		console.log(usage());
		return;
	}

	const jobs = buildJobs(args);
	if (jobs.length === 0) {
		console.error("No examples matched the filters.");
		process.exit(1);
	}
	const template = fs.readFileSync(TEMPLATE_PATH, "utf8");
	const config = requireConfig();
	const started = Date.now();
	const stats = { tasks: 0, results: 0, errors: [], diag: null };
	console.log(
		`[geometry] ${jobs.length} job(s), batch=${args.batch}, out=${path.relative(process.cwd(), args.out) || "."}` +
			(args.version !== undefined ? `, version=${args.version}` : ""),
	);

	async function runOneTask(batch) {
		const script = buildScript(template, batch);
		const bytes = Buffer.byteLength(script, "utf8");
		if (bytes > MAX_SCRIPT_BYTES) {
			const err = new Error(`script is ${bytes} bytes (> ${MAX_SCRIPT_BYTES})`);
			err.scriptTooLarge = true;
			throw err;
		}
		stats.tasks += 1;
		const taskNo = stats.tasks;
		const t0 = Date.now();
		console.log(`[geometry] task ${taskNo}: ${batch.length} job(s), script ${(bytes / 1024).toFixed(1)} KiB`);
		const outcome = await executeScript({
			config,
			script,
			version: args.version,
			fetchImpl: identityFetch,
			maxCreateRetries: 10,
			rateLimitFallbackMs: 15000,
		});
		const secs = ((Date.now() - t0) / 1000).toFixed(1);
		if (!outcome.ok) {
			throw new Error(`task ${taskNo} failed after ${secs}s: ${failureMessage(outcome)}`);
		}
		const meta = outcome.result;
		if (!meta || typeof meta !== "object" || meta.ok !== true) {
			throw new Error(`task ${taskNo} returned no usable metadata after ${secs}s: ${JSON.stringify(meta).slice(0, 300)}`);
		}
		if (meta.diag && stats.diag === null) {
			stats.diag = meta.diag;
			console.log(`[geometry] diag: ${JSON.stringify(meta.diag)}`);
		}
		const ordered = collectChunkedResults(outcome.logs, batch);
		console.log(
			`[geometry] task ${taskNo} done in ${secs}s (${ordered.length} result(s), ${(outcome.logs || []).length} log line(s))`,
		);
		return ordered;
	}

	async function processBatch(batch) {
		try {
			const results = await runOneTask(batch);
			for (const result of results) {
				saveResult(result, args.out);
				stats.results += 1;
				if (result.error) {
					stats.errors.push({ id: result.id, error: result.error });
					console.error(`[geometry] engine error ${result.id}: ${result.error}`);
				}
			}
		} catch (err) {
			if ((err.scriptTooLarge || batch.length > 1) && batch.length > 1) {
				const mid = Math.ceil(batch.length / 2);
				console.error(
					`[geometry] splitting batch of ${batch.length} after failure: ${String(err.message || err).slice(0, 300)}`,
				);
				await processBatch(batch.slice(0, mid));
				await processBatch(batch.slice(mid));
				return;
			}
			if (batch.length === 1) {
				const job = batch[0];
				const result = {
					id: job.id,
					example: job.example,
					theme: job.theme,
					device: job.device,
					error: String(err.message || err),
				};
				saveResult(result, args.out);
				stats.results += 1;
				stats.errors.push({ id: result.id, error: result.error });
				console.error(`[geometry] failed ${job.id}: ${result.error}`);
			}
		}
	}

	for (let i = 0; i < jobs.length; i += args.batch) {
		const batch = jobs.slice(i, i + args.batch);
		await processBatch(batch);
	}

	const minutes = ((Date.now() - started) / 60000).toFixed(2);
	console.log(
		`[geometry] wrote ${stats.results}/${jobs.length} JSON file(s) in ${stats.tasks} task(s), ${minutes} min`,
	);
	if (stats.errors.length > 0) {
		console.error(`[geometry] ${stats.errors.length} engine error(s):`);
		for (const item of stats.errors) console.error(`  ${item.id}: ${item.error}`);
	}
}

main().catch((err) => {
	console.error(`[geometry] fatal: ${err?.stack || err?.message || err}`);
	process.exit(1);
});
