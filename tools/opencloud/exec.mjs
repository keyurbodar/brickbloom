// Execute a Luau script against a place with the Open Cloud Luau Execution API.
// Usage: node tools/opencloud/exec.mjs <script.luau> [--version N] [--timeout 30s]

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { requireConfig } from "./config.mjs";
import { ApiError, OpenCloudClient } from "./client.mjs";

export const DEFAULT_MAX_WAIT_MS = 5 * 60 * 1000;
export const DEFAULT_CREATE_LIMIT = 5;
export const DEFAULT_CREATE_WINDOW_MS = 60 * 1000;

const realSleep = (ms) => new Promise((resolve) => setTimeout(resolve, Math.max(0, ms)));

// Sliding-window limiter for task creation (Open Cloud allows 5 creates/minute).
export class CreateRateLimiter {
	constructor({
		limit = DEFAULT_CREATE_LIMIT,
		windowMs = DEFAULT_CREATE_WINDOW_MS,
		sleep = realSleep,
		now = () => Date.now(),
	} = {}) {
		this.limit = limit;
		this.windowMs = windowMs;
		this.sleep = sleep;
		this.now = now;
		this.times = [];
	}

	async acquire() {
		while (true) {
			const t = this.now();
			while (this.times.length > 0 && t - this.times[0] >= this.windowMs) {
				this.times.shift();
			}
			if (this.times.length < this.limit) {
				this.times.push(t);
				return;
			}
			const waitMs = this.times[0] + this.windowMs - t;
			await this.sleep(Math.max(1, waitMs));
		}
	}
}

function taskResourcePath(task, { version } = {}) {
	const raw = task?.path;
	if (!raw || typeof raw !== "string") {
		throw new Error(`Create task response did not include a task path: ${JSON.stringify(task)}`);
	}
	let resource = raw.replace(/^\/+/, "");
	if (!resource.startsWith("universes/")) {
		throw new Error(`Unexpected Luau execution task path: ${raw}`);
	}
	if (!resource.includes("/versions/")) {
		if (version === undefined || version === null) {
			throw new Error(
				`Task path ${raw} has no place version; pass --version to exec.mjs / verify.mjs`,
			);
		}
		resource = resource.replace(
			/^(universes\/[^/]+\/places\/[^/]+)/,
			`$1/versions/${encodeURIComponent(String(version))}`,
		);
	}
	if (!/luau-execution-sessions\/[^/]+\/tasks\/[^/]+/.test(resource)) {
		throw new Error(
			`Task path ${raw} does not include a luau execution session and task id; cannot poll it`,
		);
	}
	return `/cloud/v2/${resource}`;
}

async function requestWithRetry(api, method, requestPath, options, ctx) {
	let attempt = 0;
	const maxRetries = options.maxRetries ?? 3;
	const fallbackMs = options.retryFallbackMs ?? ctx.retryFallbackMs;
	while (true) {
		try {
			return await api.request(method, requestPath, options);
		} catch (err) {
			if (!(err instanceof ApiError) || (err.status !== 429 && err.status !== 503) || attempt >= maxRetries) {
				throw err;
			}
			const waitMs = err.retryAfterMs ?? fallbackMs * (attempt + 1);
			await ctx.sleep(waitMs);
			attempt++;
		}
	}
}

async function createTask(api, config, { script, version, timeout }, ctx) {
	const { universeId, placeId } = config;
	const requestPath =
		version !== undefined && version !== null
			? `/cloud/v2/universes/${universeId}/places/${placeId}/versions/${encodeURIComponent(String(version))}/luau-execution-session-tasks`
			: `/cloud/v2/universes/${universeId}/places/${placeId}/luau-execution-session-tasks`;
	const body = { script };
	if (timeout) body.timeout = timeout;

	let retries = 0;
	while (true) {
		await ctx.rateLimiter.acquire();
		try {
			return await api.request("POST", requestPath, {
				body,
				label: "Create Luau execution task",
			});
		} catch (err) {
			if (!(err instanceof ApiError) || err.status !== 429 || retries >= ctx.maxCreateRetries) {
				throw err;
			}
			const waitMs = err.retryAfterMs ?? ctx.rateLimitFallbackMs;
			await ctx.sleep(waitMs);
			retries++;
		}
	}
}

async function pollTask(api, taskBasePath, ctx) {
	const started = ctx.now();
	let attempt = 0;
	while (true) {
		const task = await requestWithRetry(
			api,
			"GET",
			`${taskBasePath}?view=FULL`,
			{ label: "Get Luau execution task", maxRetries: 3, retryFallbackMs: 5000 },
			ctx,
		);
		const state = task?.state;
		if (state === "COMPLETE" || state === "FAILED" || state === "CANCELLED") {
			return task;
		}
		const delay = Math.min(ctx.pollBaseMs * ctx.pollBackoff ** attempt, ctx.pollMaxMs);
		const elapsed = ctx.now() - started;
		if (elapsed + delay > ctx.maxWaitMs) {
			const err = new Error(
				`Timed out after ${ctx.maxWaitMs}ms waiting for Luau execution task (last state ${state ?? "UNKNOWN"})`,
			);
			err.code = "TIMEOUT";
			throw err;
		}
		await ctx.sleep(delay);
		attempt++;
	}
}

export async function fetchTaskLogs(api, taskBasePath, ctx) {
	const lines = [];
	let pageToken;
	let pages = 0;
	do {
		const params = new URLSearchParams();
		if (pageToken) params.set("pageToken", pageToken);
		const query = params.toString();
		const data = await requestWithRetry(
			api,
			"GET",
			`${taskBasePath}/logs${query ? `?${query}` : ""}`,
			{ label: "List Luau execution task logs", maxRetries: 3, retryFallbackMs: 2000 },
			ctx,
		);
		const entries = data?.luauExecutionSessionTaskLogs ?? [];
		for (const entry of entries) {
			if (Array.isArray(entry?.messages)) {
				for (const message of entry.messages) lines.push(String(message));
			} else if (Array.isArray(entry?.structuredMessages)) {
				for (const message of entry.structuredMessages) {
					if (typeof message === "string") lines.push(message);
					else lines.push(String(message?.message ?? message?.text ?? JSON.stringify(message)));
				}
			}
		}
		pageToken = data?.nextPageToken || undefined;
		pages++;
		if (pages > 1000) throw new Error("Too many log pages returned by Luau execution logs API");
	} while (pageToken);
	return lines;
}

export async function executeScript({
	config,
	script: scriptText,
	scriptPath,
	version,
	timeout,
	fetchImpl,
	client,
	sleep = realSleep,
	now = () => Date.now(),
	pollBaseMs = 1000,
	pollBackoff = 1.5,
	pollMaxMs = 5000,
	maxWaitMs = DEFAULT_MAX_WAIT_MS,
	createLimit = DEFAULT_CREATE_LIMIT,
	createWindowMs = DEFAULT_CREATE_WINDOW_MS,
	rateLimitFallbackMs = 60_000,
	maxCreateRetries = 3,
	retryFallbackMs = 5000,
} = {}) {
	const cfg = config || requireConfig();
	let script = scriptText;
	if (script === undefined) {
		if (!scriptPath) throw new Error("executeScript requires script text or scriptPath");
		script = fs.readFileSync(scriptPath, "utf8");
	}
	if (typeof script !== "string" || script.trim().length === 0) {
		throw new Error("Luau script is empty");
	}

	const api = client || new OpenCloudClient({ apiBase: cfg.apiBase, apiKey: cfg.apiKey, fetchImpl });
	const ctx = {
		sleep,
		now,
		pollBaseMs,
		pollBackoff,
		pollMaxMs,
		maxWaitMs,
		rateLimitFallbackMs,
		maxCreateRetries,
		retryFallbackMs,
		rateLimiter: new CreateRateLimiter({ limit: createLimit, windowMs: createWindowMs, sleep, now }),
	};

	const created = await createTask(api, cfg, { script, version, timeout }, ctx);
	const taskBasePath = taskResourcePath(created, { version });
	const task = await pollTask(api, taskBasePath, ctx);
	const logs = await fetchTaskLogs(api, taskBasePath, ctx);

	const results = Array.isArray(task?.output?.results) ? task.output.results : undefined;
	let result;
	if (results) {
		result = results.length === 0 ? undefined : results.length === 1 ? results[0] : results;
	}
	const state = task?.state;
	const failedState = state === "FAILED" || state === "CANCELLED";
	const returnedOkFalse =
		!failedState &&
		results !== undefined &&
		results.length > 0 &&
		results[0] !== null &&
		typeof results[0] === "object" &&
		results[0].ok === false;
	const ok = state === "COMPLETE" && !returnedOkFalse;

	return {
		ok,
		state,
		task,
		taskPath: taskBasePath,
		results,
		result,
		logs,
		error: task?.error ?? null,
		returnedOkFalse,
		failedState,
	};
}

export function printOutcome(outcome, { stdout = console.log, stderr = console.error } = {}) {
	stdout("--- logs ---");
	if (!outcome.logs || outcome.logs.length === 0) {
		stdout("(no logs)");
	} else {
		for (const line of outcome.logs) stdout(line);
	}
	stdout("--- result ---");
	stdout(JSON.stringify(outcome.result === undefined ? null : outcome.result, null, 2));
	if (outcome.failedState) {
		const code = outcome.error?.code ? ` (${outcome.error.code})` : "";
		const message = outcome.error?.message ? `: ${outcome.error.message}` : "";
		stderr(`Luau execution ${outcome.state}${code}${message}`);
	} else if (outcome.returnedOkFalse) {
		stderr("Luau script returned ok = false");
	}
}

function parseArgs(argv) {
	const args = { scriptPath: null, version: undefined, timeout: undefined };
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i];
		if (arg === "--version" || arg === "-v") {
			args.version = argv[++i];
		} else if (arg.startsWith("--version=")) {
			args.version = arg.slice("--version=".length);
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
	if (args.version !== undefined) {
		if (!/^\d+$/.test(String(args.version))) {
			throw new Error(`--version must be a numeric place version (got ${JSON.stringify(args.version)})`);
		}
		args.version = Number(args.version);
	}
	return args;
}

async function main() {
	const args = parseArgs(process.argv.slice(2));
	if (args.help || !args.scriptPath) {
		console.log("Usage: node tools/opencloud/exec.mjs <script.luau> [--version N] [--timeout 30s]");
		if (!args.help) process.exitCode = 1;
		return;
	}
	const config = requireConfig();
	const version = args.version ?? (process.env.ROBLOX_PLACE_VERSION ? Number(process.env.ROBLOX_PLACE_VERSION) : undefined);
	if (version !== undefined && !Number.isInteger(version)) {
		throw new Error(`ROBLOX_PLACE_VERSION must be a numeric place version (got ${JSON.stringify(process.env.ROBLOX_PLACE_VERSION)})`);
	}
	const outcome = await executeScript({
		config,
		scriptPath: args.scriptPath,
		version,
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
