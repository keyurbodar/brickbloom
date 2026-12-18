import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { parseEnvText, requireConfig } from "./config.mjs";
import { publishPlace, findRojo, DEFAULT_OUT } from "./publish.mjs";
import { CreateRateLimiter, executeScript } from "./exec.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, "../..");
const NODE = process.execPath;

function tmpDir(prefix = "opencloud-test-") {
	return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

function json(res, status, data, headers = {}) {
	res.writeHead(status, { "content-type": "application/json", ...headers });
	res.end(JSON.stringify(data));
}

async function startFakeServer(handler) {
	const requests = [];
	const server = http.createServer(async (req, res) => {
		const chunks = [];
		for await (const chunk of req) chunks.push(chunk);
		const entry = {
			method: req.method,
			url: req.url,
			headers: req.headers,
			body: Buffer.concat(chunks),
		};
		requests.push(entry);
		try {
			await handler(entry, res, requests);
		} catch (err) {
			if (!res.headersSent) json(res, 500, { error: String(err?.stack || err) });
			else res.end();
		}
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	const { port } = server.address();
	return {
		base: `http://127.0.0.1:${port}`,
		requests,
		close: () => new Promise((resolve) => server.close(resolve)),
	};
}

function runCli(script, args, env) {
	return new Promise((resolve) => {
		const child = spawn(NODE, [script, ...args], {
			cwd: ROOT,
			env,
			stdio: ["ignore", "pipe", "pipe"],
		});
		let stdout = "";
		let stderr = "";
		child.stdout.setEncoding("utf8").on("data", (d) => (stdout += d));
		child.stderr.setEncoding("utf8").on("data", (d) => (stderr += d));
		child.on("close", (code) => resolve({ code, stdout, stderr }));
	});
}

function baseConfig(base) {
	return {
		apiKey: "test-api-key",
		universeId: "111",
		placeId: "222",
		apiBase: base,
	};
}

function taskPath(version = 7) {
	return `universes/111/places/222/versions/${version}/luau-execution-sessions/sess-1/tasks/task-1`;
}

test("parseEnvText and requireConfig merge secrets underneath env", () => {
	const dir = tmpDir();
	const secrets = path.join(dir, "secrets.env");
	fs.writeFileSync(secrets, [
		"# comment",
		"ROBLOX_API_KEY=\"from-file\"",
		"ROBLOX_UNIVERSE_ID=999",
		"ROBLOX_PLACE_ID='888'",
		"",
	].join("\n"));
	assert.deepEqual(parseEnvText("export A=1\n# x\nB = \"two word\" # c\nC=raw # tail\n"), {
		A: "1",
		B: "two word",
		C: "raw",
	});
	const cfg = requireConfig({
		ROBLOX_SECRETS_FILE: secrets,
		ROBLOX_API_KEY: "from-env",
		ROBLOX_UNIVERSE_ID: "123",
		ROBLOX_PLACE_ID: "456",
		ROBLOX_API_BASE: "http://localhost:9/",
	});
	assert.equal(cfg.apiKey, "from-env");
	assert.equal(cfg.universeId, "123");
	assert.equal(cfg.placeId, "456");
	assert.equal(cfg.apiBase, "http://localhost:9");

	assert.throws(
		() => requireConfig({ ROBLOX_SECRETS_FILE: path.join(dir, "missing.env") }),
		/missing ROBLOX_API_KEY/,
	);
});

test("publishPlace uploads binary rbxl to Saved versions endpoint", async () => {
	const server = await startFakeServer((req, res) => {
		json(res, 200, { versionNumber: 42 });
	});
	try {
		const dir = tmpDir();
		const file = path.join(dir, "place.rbxl");
		const bytes = Buffer.from([0x3c, 0x72, 0x6f, 0x62, 0x6c, 0x6f, 0x78, 0x21, 0x00, 0xff]);
		fs.writeFileSync(file, bytes);
		const result = await publishPlace({ config: baseConfig(server.base), file });
		assert.equal(result.versionNumber, 42);
		assert.equal(result.bytes, bytes.length);
		assert.equal(server.requests.length, 1);
		const req = server.requests[0];
		assert.equal(req.method, "POST");
		assert.equal(req.url, "/universes/v1/111/places/222/versions?versionType=Saved");
		assert.equal(req.headers["x-api-key"], "test-api-key");
		assert.equal(req.headers["content-type"], "application/octet-stream");
		assert.deepEqual(req.body, bytes);
	} finally {
		await server.close();
	}
});

test("executeScript creates, polls with backoff, fetches paginated logs, and returns JSON result", async () => {
	let poll = 0;
	const server = await startFakeServer((req, res) => {
		const url = new URL(req.url, "http://fake");
		if (req.method === "POST" && url.pathname === "/cloud/v2/universes/111/places/222/versions/7/luau-execution-session-tasks") {
			return json(res, 200, { path: taskPath(7), state: "QUEUED" });
		}
		if (req.method === "GET" && url.pathname === `/cloud/v2/${taskPath(7)}`) {
			assert.equal(url.searchParams.get("view"), "FULL");
			poll++;
			if (poll === 1) return json(res, 200, { path: taskPath(7), state: "QUEUED" });
			if (poll === 2) return json(res, 200, { path: taskPath(7), state: "PROCESSING" });
			if (poll === 3) return json(res, 200, { path: taskPath(7), state: "PROCESSING" });
			return json(res, 200, {
				path: taskPath(7),
				state: "COMPLETE",
				output: { results: [{ ok: true, checks: { isStudio: false, frameAbsoluteSize: [200, 24] } }] },
			});
		}
		if (req.method === "GET" && url.pathname === `/cloud/v2/${taskPath(7)}/logs`) {
			if (!url.searchParams.get("pageToken")) {
				return json(res, 200, {
					luauExecutionSessionTaskLogs: [{ messages: ["hello", "line two"] }],
					nextPageToken: "page-2",
				});
			}
			assert.equal(url.searchParams.get("pageToken"), "page-2");
			return json(res, 200, {
				luauExecutionSessionTaskLogs: [{ messages: ["world"] }],
			});
		}
		json(res, 404, { error: `unexpected ${req.method} ${req.url}` });
	});
	try {
		let clock = 0;
		const sleeps = [];
		const sleep = async (ms) => {
			sleeps.push(ms);
			clock += ms;
		};
		const outcome = await executeScript({
			config: baseConfig(server.base),
			script: "print('hello')\nreturn { ok = true }",
			version: 7,
			timeout: "30s",
			sleep,
			now: () => clock,
			pollBaseMs: 100,
			pollBackoff: 2,
			pollMaxMs: 10_000,
			maxWaitMs: 60_000,
		});
		assert.equal(outcome.ok, true);
		assert.equal(outcome.state, "COMPLETE");
		assert.deepEqual(outcome.result, { ok: true, checks: { isStudio: false, frameAbsoluteSize: [200, 24] } });
		assert.deepEqual(outcome.logs, ["hello", "line two", "world"]);
		assert.deepEqual(sleeps, [100, 200, 400]);

		const create = server.requests.find((r) => r.method === "POST");
		assert.ok(create);
		assert.equal(create.headers["x-api-key"], "test-api-key");
		assert.match(String(create.headers["content-type"]), /application\/json/);
		assert.deepEqual(JSON.parse(create.body.toString("utf8")), {
			script: "print('hello')\nreturn { ok = true }",
			timeout: "30s",
		});
		assert.equal(server.requests.filter((r) => r.method === "GET" && r.url.includes(`${taskPath(7)}?`)).length, 4);
		assert.equal(server.requests.filter((r) => r.url.includes("/logs")).length, 2);
	} finally {
		await server.close();
	}
});

test("executeScript reports FAILED tasks and ok:false return values", async () => {
	const server = await startFakeServer((req, res) => {
		const url = new URL(req.url, "http://fake");
		if (req.method === "POST") {
			return json(res, 200, { path: taskPath(7), state: "QUEUED" });
		}
		if (url.pathname.endsWith("/logs")) {
			return json(res, 200, { luauExecutionSessionTaskLogs: [{ messages: ["before failure"] }] });
		}
		const wantFail = req.headers["x-api-key"] === "fail-key";
		if (wantFail) {
			return json(res, 200, {
				path: taskPath(7),
				state: "FAILED",
				error: { code: "SCRIPT_ERROR", message: "boom" },
			});
		}
		return json(res, 200, {
			path: taskPath(7),
			state: "COMPLETE",
			output: { results: [{ ok: false, checks: { isStudio: true } }] },
		});
	});
	try {
		const failed = await executeScript({
			config: { ...baseConfig(server.base), apiKey: "fail-key" },
			script: "error('boom')",
			version: 7,
			sleep: async () => {},
		});
		assert.equal(failed.ok, false);
		assert.equal(failed.state, "FAILED");
		assert.equal(failed.failedState, true);
		assert.equal(failed.error.code, "SCRIPT_ERROR");
		assert.equal(failed.error.message, "boom");
		assert.deepEqual(failed.logs, ["before failure"]);

		const notOk = await executeScript({
			config: baseConfig(server.base),
			script: "return { ok = false }",
			version: 7,
			sleep: async () => {},
		});
		assert.equal(notOk.ok, false);
		assert.equal(notOk.failedState, false);
		assert.equal(notOk.returnedOkFalse, true);
		assert.deepEqual(notOk.result, { ok: false, checks: { isStudio: true } });
	} finally {
		await server.close();
	}
});

test("executeScript retries a 429 create response honoring Retry-After", async () => {
	let creates = 0;
	const server = await startFakeServer((req, res) => {
		const url = new URL(req.url, "http://fake");
		if (req.method === "POST") {
			creates++;
			if (creates === 1) return json(res, 429, { message: "rate limited" }, { "retry-after": "2" });
			return json(res, 200, { path: taskPath(7), state: "QUEUED" });
		}
		if (url.pathname.endsWith("/logs")) {
			return json(res, 200, { luauExecutionSessionTaskLogs: [] });
		}
		return json(res, 200, {
			path: taskPath(7),
			state: "COMPLETE",
			output: { results: [{ ok: true }] },
		});
	});
	try {
		let clock = 0;
		const sleeps = [];
		const outcome = await executeScript({
			config: baseConfig(server.base),
			script: "return { ok = true }",
			version: 7,
			sleep: async (ms) => {
				sleeps.push(ms);
				clock += ms;
			},
			now: () => clock,
		});
		assert.equal(creates, 2);
		assert.deepEqual(sleeps, [2000]);
		assert.equal(outcome.ok, true);
	} finally {
		await server.close();
	}
});

test("CreateRateLimiter enforces 5 creates per minute", async () => {
	let clock = 0;
	const sleeps = [];
	const limiter = new CreateRateLimiter({
		limit: 5,
		windowMs: 60_000,
		now: () => clock,
		sleep: async (ms) => {
			sleeps.push(ms);
			clock += ms;
		},
	});
	for (let i = 0; i < 5; i++) await limiter.acquire();
	assert.deepEqual(sleeps, []);
	await limiter.acquire();
	assert.deepEqual(sleeps, [60_000]);
	// The original five timestamps expired, so four more fit immediately.
	for (let i = 0; i < 4; i++) await limiter.acquire();
	assert.deepEqual(sleeps, [60_000]);
	await limiter.acquire();
	assert.deepEqual(sleeps, [60_000, 60_000]);
});

test("executeScript times out when polling exceeds maxWaitMs", async () => {
	const server = await startFakeServer((req, res) => {
		const url = new URL(req.url, "http://fake");
		if (req.method === "POST") return json(res, 200, { path: taskPath(7), state: "QUEUED" });
		if (url.pathname.endsWith("/logs")) return json(res, 200, { luauExecutionSessionTaskLogs: [] });
		return json(res, 200, { path: taskPath(7), state: "QUEUED" });
	});
	try {
		let clock = 0;
		await assert.rejects(
			executeScript({
				config: baseConfig(server.base),
				script: "return {}",
				version: 7,
				sleep: async (ms) => {
					clock += ms;
				},
				now: () => clock,
				pollBaseMs: 100,
				pollBackoff: 2,
				pollMaxMs: 1000,
				maxWaitMs: 250,
			}),
			/Timed out after 250ms/,
		);
	} finally {
		await server.close();
	}
});

test("exec CLI prints logs/result and exits non-zero when script returns ok:false", async () => {
	const server = await startFakeServer((req, res) => {
		const url = new URL(req.url, "http://fake");
		if (req.method === "POST") return json(res, 200, { path: taskPath(7), state: "QUEUED" });
		if (url.pathname.endsWith("/logs")) {
			return json(res, 200, { luauExecutionSessionTaskLogs: [{ messages: ["script log line"] }] });
		}
		return json(res, 200, {
			path: taskPath(7),
			state: "COMPLETE",
			output: { results: [{ ok: false, checks: { isStudio: false } }] },
		});
	});
	try {
		const dir = tmpDir();
		const scriptFile = path.join(dir, "test.luau");
		fs.writeFileSync(scriptFile, "return { ok = false }\n");
		const home = path.join(dir, "home");
		fs.mkdirSync(home, { recursive: true });
		const result = await runCli(path.join(HERE, "exec.mjs"), [scriptFile, "--version", "7"], {
			HOME: home,
			ROBLOX_SECRETS_FILE: path.join(home, "none.env"),
			ROBLOX_API_KEY: "test-api-key",
			ROBLOX_UNIVERSE_ID: "111",
			ROBLOX_PLACE_ID: "222",
			ROBLOX_API_BASE: server.base,
		});
		assert.equal(result.code, 1);
		assert.match(result.stdout, /--- logs ---/);
		assert.match(result.stdout, /script log line/);
		assert.match(result.stdout, /--- result ---/);
		assert.match(result.stdout, /"ok": false/);
		assert.match(result.stderr, /ok = false/);
	} finally {
		await server.close();
	}
});

test("verify CLI fails cleanly with missing ROBLOX_API_KEY", async () => {
	const dir = tmpDir();
	const home = path.join(dir, "home");
	fs.mkdirSync(home, { recursive: true });
	const result = await runCli(path.join(HERE, "verify.mjs"), ["tests/engine/smoke.server.luau"], {
		HOME: home,
		ROBLOX_SECRETS_FILE: path.join(home, "none.env"),
		PATH: process.env.PATH || "",
	});
	assert.equal(result.code, 1);
	assert.match(result.stderr, /missing ROBLOX_API_KEY/);
});

test("verify CLI publishes a version and executes the script against it", async () => {
	let publishedBody = null;
	const server = await startFakeServer((req, res) => {
		const url = new URL(req.url, "http://fake");
		if (req.method === "POST" && url.pathname === "/universes/v1/111/places/222/versions") {
			assert.equal(url.searchParams.get("versionType"), "Saved");
			publishedBody = req.body;
			return json(res, 200, { versionNumber: 9 });
		}
		if (req.method === "POST" && url.pathname === "/cloud/v2/universes/111/places/222/versions/9/luau-execution-session-tasks") {
			return json(res, 200, { path: taskPath(9), state: "QUEUED" });
		}
		if (url.pathname === `/cloud/v2/${taskPath(9)}/logs`) {
			return json(res, 200, { luauExecutionSessionTaskLogs: [{ messages: ["smoke log"] }] });
		}
		if (url.pathname === `/cloud/v2/${taskPath(9)}`) {
			return json(res, 200, {
				path: taskPath(9),
				state: "COMPLETE",
				output: { results: [{ ok: true, checks: { isStudio: false } }] },
			});
		}
		json(res, 404, { error: `unexpected ${req.method} ${req.url}` });
	});
	try {
		const dir = tmpDir();
		const home = path.join(dir, "home");
		fs.mkdirSync(home, { recursive: true });
		const result = await runCli(
			path.join(HERE, "verify.mjs"),
			["tests/engine/smoke.server.luau", "--out", DEFAULT_OUT],
			{
				...process.env,
				HOME: process.env.HOME,
				ROBLOX_SECRETS_FILE: path.join(home, "none.env"),
				ROBLOX_API_KEY: "test-api-key",
				ROBLOX_UNIVERSE_ID: "111",
				ROBLOX_PLACE_ID: "222",
				ROBLOX_API_BASE: server.base,
				ROJO: findRojo(),
			},
		);
		assert.equal(result.code, 0, `stdout: ${result.stdout}\nstderr: ${result.stderr}`);
		assert.match(result.stdout, /Published version 9/);
		assert.match(result.stdout, /smoke log/);
		assert.match(result.stdout, /"ok": true/);
		assert.ok(publishedBody && publishedBody.length > 0, "expected non-empty rbxl upload");
		assert.equal(publishedBody.subarray(0, 4).toString("latin1").startsWith("<robl") || publishedBody.length > 32, true);
	} finally {
		await server.close();
	}
});
