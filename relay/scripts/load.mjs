#!/usr/bin/env node
// Local relay load test.
//
// Starts the mock LLM in scripts/mock-llm.mjs and `wrangler dev --local`
// on free ports, then runs:
//   1. Throughput: 50 servers x 4 players = 200 answers started over ~9s,
//      generous quotas, polling every 150ms like Server.luau.
//   2. Fallback: same load with 20% mock LLM 429 responses.
//   3. Default quotas: 4 players x 8 requests on one server (expect 6 ok and
//      2 x 429 per player), plus a server-quota check with 11 players x 6
//      requests on one server (expect 60 ok and 6 x 429).
//
// Polling mirrors src/OpenUI/transport/Server.luau: GET /poll?after=<seq>
// every 150ms, 1s backoff on 429/5xx/network errors, chunks accepted only when
// seq advances, assembled text checked byte-for-byte against the mock program.
//
// Usage: node scripts/load.mjs [--runs=1,2,3]
// Optional: RELAY_LOAD_STATE_ROOT=/dev/shm/relay-load-state keeps wrangler's
// SQLite state on a RAM disk instead of the host ext4 journal (see report).
// All logs/state/results are written under relay/build/load/ (gitignored).

import { spawn, spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { PROGRAM, PROGRAM_CHUNKS } from "./mock-llm.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const RELAY_DIR = path.resolve(__dirname, "..");
const LOAD_DIR = path.join(RELAY_DIR, "build", "load");
const LOG_DIR = path.join(LOAD_DIR, "logs");
const STATE_DIR = path.join(LOAD_DIR, "state");
function defaultStateRoot() {
  if (process.env.RELAY_LOAD_STATE_ROOT) return process.env.RELAY_LOAD_STATE_ROOT;
  // Wrangler's local SQLite autocommit/fsync throughput on ext4 is ~300
  // inserts/s, which dominates latency at this load. /dev/shm removes that
  // host-journal artifact; falls back to build/load/state if unavailable.
  try {
    fs.accessSync("/dev/shm", fs.constants.W_OK);
    return "/dev/shm/relay-load-state";
  } catch {
    return STATE_DIR;
  }
}
const STATE_ROOT = defaultStateRoot();
const WRANGLER_BIN = path.join(RELAY_DIR, "node_modules", "wrangler", "bin", "wrangler.js");
const MOCK_SCRIPT = path.join(__dirname, "mock-llm.mjs");
const EMPTY_ENV = path.join(LOAD_DIR, "empty.env");

const SECRET = `load-secret-${randomUUID()}`;
const AUTH_HEADERS = { Authorization: `Bearer ${SECRET}` };
const FIRST_MODEL = "hy4-flash";
const QUESTION =
  "Create a small welcome card titled 'Hello Roblox' with a heading, one short sentence, and a primary button.";

const POLL_INTERVAL_MS = 150;
const BACKOFF_INTERVAL_MS = 1000;
const ANSWER_TIMEOUT_MS = 120_000;
const REQUEST_TIMEOUT_MS = 20_000;

const activeChildren = new Map();
const pickedPorts = new Set();

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function percentile(values, p) {
  if (!values || values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = (sorted.length - 1) * p;
  const lo = Math.floor(idx);
  const hi = Math.ceil(idx);
  if (lo === hi) return sorted[lo];
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - lo);
}

function sum(values) {
  let total = 0;
  for (const value of values) total += value;
  return total;
}

function round1(value) {
  return value == null ? null : Math.round(value * 10) / 10;
}

function tailLog(logPath, maxLines = 50) {
  try {
    const lines = fs.readFileSync(logPath, "utf8").split("\n");
    return lines.slice(-maxLines).join("\n");
  } catch {
    return "";
  }
}

// ---------------------------------------------------------------------------
// Process + port management
// ---------------------------------------------------------------------------

function listeningPortsFromSs() {
  const result = spawnSync("ss", ["-ltnH"], { encoding: "utf8" });
  const ports = new Set();
  if (result.status !== 0) return ports;
  for (const line of result.stdout.split("\n")) {
    const fields = line.trim().split(/\s+/);
    if (fields.length < 4) continue;
    const local = fields[3];
    const match = local.match(/:(\d+)$/);
    if (match) ports.add(Number(match[1]));
  }
  return ports;
}

async function canBindLocalhost(port) {
  return await new Promise((resolve) => {
    const server = net.createServer();
    server.once("error", () => resolve(false));
    server.listen(port, "127.0.0.1", () => {
      server.close(() => resolve(true));
    });
  });
}

async function pickFreePort() {
  const ssPorts = listeningPortsFromSs();
  for (let attempt = 0; attempt < 100; attempt++) {
    const port = await new Promise((resolve, reject) => {
      const server = net.createServer();
      server.once("error", reject);
      server.listen(0, "127.0.0.1", () => {
        const address = server.address();
        const chosen = typeof address === "object" && address ? address.port : 0;
        server.close(() => resolve(chosen));
      });
    });
    if (!port || pickedPorts.has(port) || ssPorts.has(port)) continue;
    if (!(await canBindLocalhost(port))) continue;
    pickedPorts.add(port);
    return port;
  }
  throw new Error("could not find a free local port");
}

async function spawnTracked(label, command, args, extraEnv = {}) {
  fs.mkdirSync(LOG_DIR, { recursive: true });
  const logPath = path.join(LOG_DIR, `${label}.log`);
  const fd = fs.openSync(logPath, "w");
  const nodeDir = path.dirname(process.execPath);
  const env = {
    ...process.env,
    ...extraEnv,
    PATH: `${nodeDir}:/home/ubuntu/.local/node/bin:${process.env.PATH || ""}`,
  };
  const child = spawn(command, args, {
    cwd: RELAY_DIR,
    env,
    detached: true,
    stdio: ["ignore", fd, fd],
  });
  fs.closeSync(fd);

  const entry = { child, label, logPath, command, args };
  activeChildren.set(child.pid, entry);

  await new Promise((resolve, reject) => {
    child.once("spawn", resolve);
    child.once("error", (error) => {
      activeChildren.delete(child.pid);
      reject(error);
    });
  });
  child.once("exit", () => {
    if (activeChildren.get(child.pid) === entry) activeChildren.delete(child.pid);
  });
  return entry;
}

async function stopProcess(entry, timeoutMs = 5000) {
  if (!entry) return;
  const { child } = entry;
  if (child.exitCode !== null || child.signalCode !== null) {
    activeChildren.delete(child.pid);
    return;
  }
  const pid = child.pid;
  const exited = new Promise((resolve) => child.once("exit", resolve));
  try {
    process.kill(-pid, "SIGTERM");
  } catch {
    try {
      child.kill("SIGTERM");
    } catch {
      // already gone
    }
  }
  const timedOut = await Promise.race([
    exited.then(() => false),
    sleep(timeoutMs).then(() => true),
  ]);
  if (timedOut && child.exitCode === null && child.signalCode === null) {
    try {
      process.kill(-pid, "SIGKILL");
    } catch {
      try {
        child.kill("SIGKILL");
      } catch {
        // already gone
      }
    }
    await Promise.race([exited, sleep(1000)]);
  }
  activeChildren.delete(pid);
}

async function cleanupAllChildren() {
  const entries = [...activeChildren.values()];
  await Promise.allSettled(entries.map((entry) => stopProcess(entry)));
}

let exiting = false;
async function shutdownAndExit(code, reason) {
  if (exiting) return;
  exiting = true;
  if (reason) console.error(reason);
  await cleanupAllChildren();
  process.exit(code);
}

process.on("SIGINT", () => {
  void shutdownAndExit(130, "\n[load] interrupted, stopping started processes...");
});
process.on("SIGTERM", () => {
  void shutdownAndExit(143, "\n[load] terminated, stopping started processes...");
});
process.on("uncaughtException", (error) => {
  void shutdownAndExit(1, `[load] uncaught exception: ${error?.stack || error}`);
});
process.on("unhandledRejection", (error) => {
  void shutdownAndExit(1, `[load] unhandled rejection: ${error?.stack || error}`);
});
process.on("exit", () => {
  for (const entry of activeChildren.values()) {
    try {
      process.kill(-entry.child.pid, "SIGKILL");
    } catch {
      // ignore
    }
  }
});

async function waitForHttp(url, entry, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs;
  let lastError;
  while (Date.now() < deadline) {
    if (entry.child.exitCode !== null || entry.child.signalCode !== null) {
      throw new Error(
        `${label} exited early (code=${entry.child.exitCode}, signal=${entry.child.signalCode})\n${tailLog(entry.logPath)}`,
      );
    }
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(1500) });
      if (response.ok) {
        await response.body?.cancel().catch(() => {});
        return;
      }
      lastError = new Error(`HTTP ${response.status}`);
      await response.body?.cancel().catch(() => {});
    } catch (error) {
      lastError = error;
    }
    await sleep(150);
  }
  throw new Error(
    `${label} did not become ready at ${url}: ${lastError}\n${tailLog(entry.logPath)}`,
  );
}

async function startMock(runLabel, failRate) {
  fs.mkdirSync(LOG_DIR, { recursive: true });
  const port = await pickFreePort();
  const entry = await spawnTracked(`mock-${runLabel}`, process.execPath, [
    MOCK_SCRIPT,
    `--port=${port}`,
    `--fail-rate=${failRate}`,
  ]);
  try {
    await waitForHttp(`http://127.0.0.1:${port}/healthz`, entry, 10_000, "mock");
  } catch (error) {
    await stopProcess(entry);
    throw error;
  }
  const stats = await getMockStats({ port });
  return { ...entry, port, failRate, initialStats: stats };
}

async function getMockStats(mock) {
  const response = await fetch(`http://127.0.0.1:${mock.port}/stats`, {
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`mock stats HTTP ${response.status}`);
  return await response.json();
}

async function startWrangler(runLabel, mockPort, { highQuotas }) {
  fs.mkdirSync(LOG_DIR, { recursive: true });
  fs.mkdirSync(STATE_ROOT, { recursive: true });
  if (!fs.existsSync(EMPTY_ENV)) {
    fs.writeFileSync(EMPTY_ENV, "# intentionally empty: keep wrangler from loading .dev.vars\n");
  }
  const port = await pickFreePort();
  const inspectorPort = await pickFreePort();
  const persistDir = path.join(STATE_ROOT, runLabel);
  fs.rmSync(persistDir, { recursive: true, force: true });
  fs.mkdirSync(persistDir, { recursive: true });

  const args = [
    WRANGLER_BIN,
    "dev",
    "--local",
    "--ip",
    "127.0.0.1",
    "--port",
    String(port),
    "--inspector-port",
    String(inspectorPort),
    "--persist-to",
    persistDir,
    "--env-file",
    EMPTY_ENV,
    "--show-interactive-dev-session=false",
    "--var",
    `RELAY_SECRET:${SECRET}`,
    "--var",
    "LLM_API_KEY:load-fake-key",
    "--var",
    `LLM_BASE_URL:http://127.0.0.1:${mockPort}/v1`,
  ];
  if (highQuotas) {
    args.push("--var", "PLAYER_PER_MIN:100000", "--var", "SERVER_PER_MIN:100000");
  }

  const entry = await spawnTracked(`wrangler-${runLabel}`, process.execPath, args, {
    CI: "1",
  });
  const url = `http://127.0.0.1:${port}`;
  try {
    await waitForHttp(`${url}/healthz`, entry, 60_000, "wrangler");
  } catch (error) {
    await stopProcess(entry);
    throw error;
  }
  return { ...entry, port, url, inspectorPort, persistDir };
}

// ---------------------------------------------------------------------------
// Client that matches Server.luau's polling contract
// ---------------------------------------------------------------------------

function makeContext() {
  return {
    statusCounts: {},
    pollLatencies: [],
    violations: [],
    answers: [],
  };
}

function recordStatus(ctx, key) {
  ctx.statusCounts[key] = (ctx.statusCounts[key] || 0) + 1;
}

function recordViolation(ctx, violation) {
  if (ctx.violations.length < 200) ctx.violations.push(violation);
}

async function pollAnswer(ctx, relayUrl, { answerId, t0, meta }) {
  let after = 0;
  let expectedSeq = 1;
  let text = "";
  let chunksReceived = 0;
  let firstChunkMs = null;
  let doneMs = null;
  let polls = 0;
  let finished = false;
  let error = null;
  let model = null;
  let lastStatus = null;
  const localViolations = [];
  const timeoutAt = t0 + ANSWER_TIMEOUT_MS;

  while (!finished) {
    const now = performance.now();
    if (now > timeoutAt) {
      error = `poll timeout after ${ANSWER_TIMEOUT_MS}ms`;
      doneMs = now - t0;
      break;
    }

    polls += 1;
    const requestStart = performance.now();
    let response;
    let bodyText;
    try {
      response = await fetch(
        `${relayUrl}/v1/answers/${encodeURIComponent(answerId)}/poll?after=${after}`,
        {
          headers: AUTH_HEADERS,
          signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
        },
      );
      bodyText = await response.text();
    } catch (err) {
      const receivedAt = performance.now();
      ctx.pollLatencies.push(receivedAt - requestStart);
      recordStatus(ctx, "POLL network");
      lastStatus = "network";
      recordViolation(ctx, {
        type: "poll_network_error",
        answerId,
        ...meta,
        after,
        message: err instanceof Error ? err.message : String(err),
      });
      await sleep(BACKOFF_INTERVAL_MS);
      continue;
    }

    const receivedAt = performance.now();
    ctx.pollLatencies.push(receivedAt - requestStart);
    lastStatus = response.status;
    recordStatus(ctx, `POLL ${response.status}`);

    if (response.status === 200) {
      let body;
      try {
        body = JSON.parse(bodyText);
      } catch (err) {
        error = `invalid poll JSON: ${err instanceof Error ? err.message : String(err)}`;
        doneMs = receivedAt - t0;
        break;
      }
      if (!body || typeof body !== "object" || Array.isArray(body)) {
        error = "poll JSON was not an object";
        doneMs = receivedAt - t0;
        break;
      }

      if (typeof body.model === "string" && body.model) model = body.model;
      if (body.chunks !== undefined && !Array.isArray(body.chunks)) {
        localViolations.push({
          type: "chunks_not_array",
          answerId,
          ...meta,
          bodyExcerpt: bodyText.slice(0, 300),
        });
      }
      const chunks = Array.isArray(body.chunks) ? body.chunks : [];
      for (const chunk of chunks) {
        if (!chunk || typeof chunk !== "object") {
          localViolations.push({
            type: "chunk_not_object",
            answerId,
            ...meta,
            chunk: JSON.stringify(chunk).slice(0, 200),
          });
          continue;
        }
        const seq = chunk.seq;
        if (!Number.isInteger(seq)) {
          localViolations.push({
            type: "seq_not_integer",
            answerId,
            ...meta,
            after,
            seq: String(seq),
          });
        } else {
          if (seq <= after) {
            localViolations.push({
              type: "seq_not_greater_than_requested_after",
              answerId,
              ...meta,
              after,
              seq,
            });
          }
          if (seq !== expectedSeq) {
            localViolations.push({
              type: "seq_gap_or_duplicate",
              answerId,
              ...meta,
              after,
              expectedSeq,
              gotSeq: seq,
            });
          }
          if (seq >= expectedSeq) expectedSeq = seq + 1;
          if (seq > after) after = seq;
        }
        if (typeof chunk.text !== "string") {
          localViolations.push({
            type: "chunk_text_not_string",
            answerId,
            ...meta,
            after,
            seq: String(chunk.seq),
          });
        } else if (chunk.text.length > 0) {
          if (firstChunkMs === null) firstChunkMs = receivedAt - t0;
          text += chunk.text;
          chunksReceived += 1;
        }
      }

      // Same order as Server.luau: an error string terminates the job even if
      // `done` is also true; otherwise done=true completes it.
      if (typeof body.error === "string" && body.error !== "") {
        error = body.error;
        finished = true;
        doneMs = receivedAt - t0;
        break;
      }
      if (body.done === true) {
        finished = true;
        doneMs = receivedAt - t0;
        break;
      }
      await sleep(POLL_INTERVAL_MS);
    } else if (response.status === 429 || response.status >= 500) {
      await sleep(BACKOFF_INTERVAL_MS);
    } else {
      error = `poll HTTP ${response.status} ${bodyText.slice(0, 200)}`;
      doneMs = receivedAt - t0;
      break;
    }
  }

  for (const violation of localViolations) recordViolation(ctx, violation);

  const match = error === null && finished && text === PROGRAM;
  if (
    match &&
    (chunksReceived !== PROGRAM_CHUNKS.length || after !== PROGRAM_CHUNKS.length)
  ) {
    recordViolation(ctx, {
      type: "chunk_count_mismatch",
      answerId,
      ...meta,
      expectedChunks: PROGRAM_CHUNKS.length,
      gotChunks: chunksReceived,
      finalAfter: after,
    });
  }

  return {
    done: finished,
    error,
    text,
    model,
    lastStatus,
    chunks: chunksReceived,
    polls,
    firstChunkMs: round1(firstChunkMs),
    doneMs: round1(doneMs),
    finalAfter: after,
    expectedSeq,
    chunkCountOk:
      chunksReceived === PROGRAM_CHUNKS.length && after === PROGRAM_CHUNKS.length,
    match,
  };
}

async function runAnswer(ctx, relayUrl, { serverId, playerId, question = QUESTION }) {
  const t0 = performance.now();
  let response;
  let bodyText;
  try {
    response = await fetch(`${relayUrl}/v1/answers`, {
      method: "POST",
      headers: { ...AUTH_HEADERS, "Content-Type": "application/json" },
      body: JSON.stringify({
        messages: [{ role: "user", content: question }],
        playerId,
        serverId,
      }),
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });
    bodyText = await response.text();
  } catch (err) {
    recordStatus(ctx, "POST network");
    const result = {
      serverId,
      playerId,
      answerId: null,
      startedAtMs: t0,
      postedAtMs: null,
      postStatus: "network",
      postBody: null,
      retryAfterHeader: null,
      done: false,
      error: `POST network error: ${err instanceof Error ? err.message : String(err)}`,
      text: "",
      model: null,
      chunks: 0,
      polls: 0,
      firstChunkMs: null,
      doneMs: round1(performance.now() - t0),
      match: false,
    };
    ctx.answers.push(result);
    return result;
  }

  const postedAt = performance.now();
  recordStatus(ctx, `POST ${response.status}`);

  if (response.status !== 200) {
    const result = {
      serverId,
      playerId,
      answerId: null,
      startedAtMs: t0,
      postedAtMs: postedAt,
      postLatencyMs: round1(postedAt - t0),
      postStatus: response.status,
      postBody: bodyText.slice(0, 500),
      retryAfterHeader: response.headers.get("retry-after"),
      done: false,
      error: `POST HTTP ${response.status} ${bodyText.slice(0, 300)}`,
      text: "",
      model: null,
      chunks: 0,
      polls: 0,
      firstChunkMs: null,
      doneMs: round1(postedAt - t0),
      match: false,
    };
    ctx.answers.push(result);
    return result;
  }

  let id;
  try {
    id = JSON.parse(bodyText).id;
  } catch (err) {
    id = null;
  }
  if (typeof id !== "string" || id === "") {
    const result = {
      serverId,
      playerId,
      answerId: null,
      startedAtMs: t0,
      postedAtMs: postedAt,
      postLatencyMs: round1(postedAt - t0),
      postStatus: 200,
      postBody: bodyText.slice(0, 500),
      retryAfterHeader: null,
      done: false,
      error: `POST returned no id: ${bodyText.slice(0, 200)}`,
      text: "",
      model: null,
      chunks: 0,
      polls: 0,
      firstChunkMs: null,
      doneMs: round1(postedAt - t0),
      match: false,
    };
    ctx.answers.push(result);
    recordViolation(ctx, { type: "missing_answer_id", serverId, playerId });
    return result;
  }

  const polled = await pollAnswer(ctx, relayUrl, {
    answerId: id,
    t0,
    meta: { serverId, playerId, answerId: id },
  });
  const result = {
    serverId,
    playerId,
    answerId: id,
    startedAtMs: t0,
    postedAtMs: postedAt,
    postLatencyMs: round1(postedAt - t0),
    postStatus: 200,
    postBody: null,
    retryAfterHeader: null,
    ...polled,
  };
  ctx.answers.push(result);
  return result;
}

// ---------------------------------------------------------------------------
// Scenarios
// ---------------------------------------------------------------------------

async function runThroughputScenario(runLabel, relayUrl, { servers, playersPerServer, windowMs }) {
  const ctx = makeContext();
  const loadStart = performance.now();
  const wholeServers = [];

  for (let serverIndex = 0; serverIndex < servers; serverIndex++) {
    const delay =
      servers > 1 ? (serverIndex * windowMs) / (servers - 1) : 0;
    wholeServers.push(
      new Promise((resolve) => {
        setTimeout(() => {
          const batch = [];
          for (let playerIndex = 0; playerIndex < playersPerServer; playerIndex++) {
            batch.push(
              runAnswer(ctx, relayUrl, {
                serverId: `${runLabel}-server-${serverIndex}`,
                playerId: `${runLabel}-server-${serverIndex}-player-${playerIndex}`,
              }),
            );
          }
          Promise.allSettled(batch).then(resolve);
        }, delay);
      }),
    );
  }

  await Promise.all(wholeServers);
  const loadWallMs = performance.now() - loadStart;
  const startedTimes = ctx.answers.map((answer) => answer.startedAtMs).sort((a, b) => a - b);
  const startedWindowMs =
    startedTimes.length > 1 ? startedTimes[startedTimes.length - 1] - startedTimes[0] : 0;
  await sleep(100);
  return { ctx, loadWallMs: round1(loadWallMs), startedWindowMs: round1(startedWindowMs) };
}

async function runPerPlayerQuotaScenario(runLabel, relayUrl) {
  const ctx = makeContext();
  const serverId = `${runLabel}-quota-player-server`;
  const playerCount = 4;
  const requestsPerPlayer = 8;
  const jobs = [];
  for (let player = 0; player < playerCount; player++) {
    for (let attempt = 0; attempt < requestsPerPlayer; attempt++) {
      jobs.push(
        runAnswer(ctx, relayUrl, {
          serverId,
          playerId: `${runLabel}-quota-player-${player}`,
        }),
      );
    }
  }
  await Promise.all(jobs);

  const perPlayer = [];
  for (let player = 0; player < playerCount; player++) {
    const playerId = `${runLabel}-quota-player-${player}`;
    const playerAnswers = ctx.answers.filter((answer) => answer.playerId === playerId);
    const accepted = playerAnswers.filter((answer) => answer.postStatus === 200);
    const rejected = playerAnswers.filter((answer) => answer.postStatus === 429);
    const other = playerAnswers.filter(
      (answer) => answer.postStatus !== 200 && answer.postStatus !== 429,
    );
    const rejectedChecks = rejected.map((answer) => {
      let body = null;
      try {
        body = JSON.parse(answer.postBody || "");
      } catch {
        body = null;
      }
      const checks = {
        status429: answer.postStatus === 429,
        errorBody: body?.error === "rate_limited",
        retryAfterMsPositive:
          typeof body?.retryAfterMs === "number" && body.retryAfterMs > 0,
        retryAfterHeader: Number(answer.retryAfterHeader) >= 1,
        noAnswerId: answer.answerId === null && body?.id === undefined,
      };
      const ok = Object.values(checks).every(Boolean);
      if (!ok) {
        recordViolation(ctx, {
          type: "bad_quota_429_response",
          playerId,
          answerId: answer.answerId,
          postStatus: answer.postStatus,
          postBody: answer.postBody,
          retryAfterHeader: answer.retryAfterHeader,
          checks,
        });
      }
      return { ...checks, retryAfterMs: body?.retryAfterMs, retryAfterHeader: answer.retryAfterHeader };
    });
    const ok = accepted.length === 6 && rejected.length === 2 && other.length === 0 &&
      rejectedChecks.every((check) =>
        check.status429 && check.errorBody && check.retryAfterMsPositive &&
        check.retryAfterHeader && check.noAnswerId,
      );
    if (!ok) {
      recordViolation(ctx, {
        type: "per_player_quota_mismatch",
        playerId,
        expected: { accepted: 6, rejected: 2 },
        actual: {
          accepted: accepted.length,
          rejected: rejected.length,
          other: other.map((answer) => answer.postStatus),
        },
      });
    }
    perPlayer.push({
      playerId,
      total: playerAnswers.length,
      accepted: accepted.length,
      rejected429: rejected.length,
      otherStatuses: other.map((answer) => answer.postStatus),
      retryChecks: rejectedChecks,
      ok,
    });
  }

  const acceptedAnswers = ctx.answers.filter((answer) => answer.postStatus === 200);
  const rejectedAnswers = ctx.answers.filter((answer) => answer.postStatus === 429);
  return {
    ctx,
    totalAttempts: ctx.answers.length,
    acceptedAnswers,
    rejectedAnswers,
    perPlayer,
    expectedRejected: playerCount * (requestsPerPlayer - 6),
  };
}

async function runPerServerQuotaScenario(runLabel, relayUrl) {
  const ctx = makeContext();
  const serverId = `${runLabel}-quota-server-limit`;
  const playerCount = 11;
  const requestsPerPlayer = 6;
  const jobs = [];
  for (let player = 0; player < playerCount; player++) {
    for (let attempt = 0; attempt < requestsPerPlayer; attempt++) {
      jobs.push(
        runAnswer(ctx, relayUrl, {
          serverId,
          playerId: `${runLabel}-quota-server-player-${player}`,
        }),
      );
    }
  }
  await Promise.all(jobs);

  const accepted = ctx.answers.filter((answer) => answer.postStatus === 200);
  const rejected = ctx.answers.filter((answer) => answer.postStatus === 429);
  const other = ctx.answers.filter(
    (answer) => answer.postStatus !== 200 && answer.postStatus !== 429,
  );
  const rejectedBodiesOk = rejected.every((answer) => {
    try {
      const body = JSON.parse(answer.postBody || "");
      return body?.error === "rate_limited";
    } catch {
      return false;
    }
  });
  const ok =
    accepted.length === 60 &&
    rejected.length === 6 &&
    other.length === 0 &&
    rejectedBodiesOk;
  if (!ok) {
    recordViolation(ctx, {
      type: "per_server_quota_mismatch",
      expected: { accepted: 60, rejected: 6 },
      actual: {
        accepted: accepted.length,
        rejected: rejected.length,
        other: other.map((answer) => answer.postStatus),
      },
    });
  }
  return {
    ctx,
    totalAttempts: ctx.answers.length,
    acceptedAnswers: accepted,
    rejectedAnswers: rejected,
    otherStatuses: other.map((answer) => answer.postStatus),
    ok,
  };
}

// ---------------------------------------------------------------------------
// Summaries
// ---------------------------------------------------------------------------

function summarizeAnswers(answers) {
  const total = answers.length;
  const completed = answers.filter((answer) => answer.done === true).length;
  const matched = answers.filter((answer) => answer.match === true).length;
  const chunkCountsOk = answers.filter(
    (answer) => answer.match === true && answer.chunkCountOk === true,
  ).length;
  const errors = answers
    .filter((answer) => answer.error)
    .map((answer) => ({
      serverId: answer.serverId,
      playerId: answer.playerId,
      answerId: answer.answerId,
      postStatus: answer.postStatus,
      error: String(answer.error).slice(0, 300),
    }));
  const firstChunkTimes = answers
    .filter((answer) => typeof answer.firstChunkMs === "number")
    .map((answer) => answer.firstChunkMs);
  const doneTimes = answers
    .filter((answer) => answer.done === true && typeof answer.doneMs === "number")
    .map((answer) => answer.doneMs);
  const pollCounts = answers.map((answer) => answer.polls || 0);
  const models = {};
  for (const answer of answers) {
    if (answer.model) models[answer.model] = (models[answer.model] || 0) + 1;
  }
  return {
    total,
    completed,
    completionRate: total ? completed / total : 0,
    matched,
    matchRate: total ? matched / total : 0,
    chunkCountsOk,
    expectedChunksPerAnswer: PROGRAM_CHUNKS.length,
    errors,
    firstChunkMs: {
      p50: round1(percentile(firstChunkTimes, 0.5)),
      p95: round1(percentile(firstChunkTimes, 0.95)),
      max: round1(firstChunkTimes.length ? Math.max(...firstChunkTimes) : null),
      count: firstChunkTimes.length,
    },
    doneMs: {
      p50: round1(percentile(doneTimes, 0.5)),
      p95: round1(percentile(doneTimes, 0.95)),
      max: round1(doneTimes.length ? Math.max(...doneTimes) : null),
      count: doneTimes.length,
    },
    polls: {
      total: sum(pollCounts),
      average: total ? round1(sum(pollCounts) / total) : null,
      min: pollCounts.length ? Math.min(...pollCounts) : null,
      max: pollCounts.length ? Math.max(...pollCounts) : null,
    },
    models,
  };
}

function summarizeContext(ctx) {
  const bad = Object.entries(ctx.statusCounts)
    .filter(([key]) => {
      if (key.endsWith("network")) return true;
      const match = key.match(/^(?:POST|POLL) (\d+)$/);
      return match ? Number(match[1]) >= 400 : false;
    })
    .sort(([a], [b]) => a.localeCompare(b));
  const pollLatencies = ctx.pollLatencies;
  return {
    statusCounts: ctx.statusCounts,
    badStatuses: Object.fromEntries(bad),
    pollLatencyMs: {
      p50: round1(percentile(pollLatencies, 0.5)),
      p95: round1(percentile(pollLatencies, 0.95)),
      max: round1(pollLatencies.length ? Math.max(...pollLatencies) : null),
      count: pollLatencies.length,
    },
    violationCount: ctx.violations.length,
    violations: ctx.violations.slice(0, 20),
  };
}

function fallbackSummary(run, mockStats) {
  const modelCounts = {};
  for (const answer of run.ctx.answers) {
    if (answer.model) modelCounts[answer.model] = (modelCounts[answer.model] || 0) + 1;
  }
  const fallbackAnswers = run.ctx.answers.filter(
    (answer) => answer.model && answer.model !== FIRST_MODEL,
  ).length;
  const exhausted = run.ctx.answers.filter(
    (answer) => answer.error && answer.error.includes("All models failed"),
  );
  return {
    mockStats,
    modelCounts,
    fallbackAnswers,
    exhaustedRetries: exhausted.length,
    exhaustedSamples: exhausted.slice(0, 5).map((answer) => ({
      answerId: answer.answerId,
      serverId: answer.serverId,
      playerId: answer.playerId,
      error: answer.error,
      done: answer.done,
      polls: answer.polls,
    })),
  };
}

function formatBadStatuses(summary) {
  const entries = Object.entries(summary.badStatuses);
  return entries.length
    ? entries.map(([key, count]) => `${key}=${count}`).join(", ")
    : "0";
}

function formatStatusCounts(statusCounts) {
  return Object.entries(statusCounts)
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([key, count]) => `${key}=${count}`)
    .join(", ");
}

function printRunSummary(title, summary, context, extraLines) {
  console.log(`\n=== ${title} ===`);
  console.log(
    `answers=${summary.total} finished=${summary.completed}/${summary.total} (${(summary.completionRate * 100).toFixed(1)}%) exactMatch=${summary.matched}/${summary.total} (${(summary.matchRate * 100).toFixed(1)}%) chunksOk=${summary.chunkCountsOk}/${summary.total} (${summary.expectedChunksPerAnswer} chunks each)`,
  );
  console.log(
    `firstChunkMs p50=${summary.firstChunkMs.p50} p95=${summary.firstChunkMs.p95} max=${summary.firstChunkMs.max} | doneMs p50=${summary.doneMs.p50} p95=${summary.doneMs.p95} max=${summary.doneMs.max}`,
  );
  console.log(
    `polls/answer avg=${summary.polls.average} min=${summary.polls.min} max=${summary.polls.max} | relay HTTP statuses: ${formatStatusCounts(context.statusCounts)}`,
  );
  console.log(
    `relay 4xx/5xx: ${formatBadStatuses(context)} | order/seq violations: ${context.violationCount} | pollLatencyMs p50=${context.pollLatencyMs.p50} p95=${context.pollLatencyMs.p95}`,
  );
  if (extraLines) for (const line of extraLines) console.log(line);
  if (context.violations.length) {
    console.log("violation samples:");
    for (const violation of context.violations.slice(0, 5)) {
      console.log(`  ${JSON.stringify(violation)}`);
    }
  }
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

function parseRunsArg(argv) {
  for (const arg of argv) {
    if (arg.startsWith("--runs=")) {
      const parts = arg
        .slice("--runs=".length)
        .split(",")
        .map((value) => Number(value.trim()))
        .filter((value) => [1, 2, 3].includes(value));
      if (parts.length) return new Set(parts);
    }
  }
  return new Set([1, 2, 3]);
}

async function main() {
  const runs = parseRunsArg(process.argv.slice(2));
  fs.mkdirSync(LOAD_DIR, { recursive: true });
  fs.mkdirSync(LOG_DIR, { recursive: true });
  fs.mkdirSync(STATE_ROOT, { recursive: true });

  const results = {
    generatedAt: new Date().toISOString(),
    relayDir: RELAY_DIR,
    stateRoot: STATE_ROOT,
    program: {
      chars: PROGRAM.length,
      bytes: Buffer.byteLength(PROGRAM, "utf8"),
      chunks: PROGRAM_CHUNKS.length,
    },
    runs: {},
  };

  console.log(
    `[load] program=${PROGRAM.length} chars/${Buffer.byteLength(PROGRAM, "utf8")} bytes/${PROGRAM_CHUNKS.length} chunks; state=${STATE_ROOT}; runs=${[...runs].join(",")}`,
  );

  try {
    // ---- Run 1: throughput with generous quotas --------------------------
    if (runs.has(1)) {
      const runLabel = "run1-throughput";
      let mock;
      let wrangler;
      try {
        mock = await startMock(runLabel, 0);
        wrangler = await startWrangler(runLabel, mock.port, { highQuotas: true });
        console.log(
          `[run1] mock port=${mock.port} wrangler=${wrangler.url} quotas=high (100000/min player+server)`,
        );
        const run = await runThroughputScenario(runLabel, wrangler.url, {
          servers: 50,
          playersPerServer: 4,
          windowMs: 9000,
        });
        const mockStats = await getMockStats(mock);
        const summary = summarizeAnswers(run.ctx.answers);
        const context = summarizeContext(run.ctx);
        const record = {
          name: "1-throughput",
          description:
            "50 servers x 4 players = 200 answers started within ~9s, generous quotas, 0% mock 429s",
          quotaMode: "high",
          mockFailRate: 0,
          persistDir: wrangler.persistDir,
          startedWindowMs: run.startedWindowMs,
          loadWallMs: run.loadWallMs,
          summary,
          context,
          mockStats,
          logs: { mock: mock.logPath, wrangler: wrangler.logPath },
        };
        results.runs.run1 = record;
        printRunSummary("Run 1: throughput (50 servers x 4 players, generous quotas)", summary, context, [
          `answer start window: ${run.startedWindowMs} ms (load wall ${run.loadWallMs} ms)`,
          `mock: requests=${mockStats.requests} streamsCompleted=${mockStats.streamsCompleted} streamsAborted=${mockStats.streamsAborted} 429s=${mockStats.responses429} deltasSent=${mockStats.deltasSent}`,
          `logs: ${mock.logPath} , ${wrangler.logPath}`,
        ]);
      } finally {
        await stopProcess(wrangler);
        await stopProcess(mock);
      }
    }

    // ---- Run 2: 20% mock 429s / fallback --------------------------------
    if (runs.has(2)) {
      const runLabel = "run2-fallback";
      let mock;
      let wrangler;
      try {
        mock = await startMock(runLabel, 0.2);
        wrangler = await startWrangler(runLabel, mock.port, { highQuotas: true });
        console.log(
          `[run2] mock port=${mock.port} wrangler=${wrangler.url} quotas=high mockFailRate=0.2`,
        );
        const run = await runThroughputScenario(runLabel, wrangler.url, {
          servers: 50,
          playersPerServer: 4,
          windowMs: 9000,
        });
        const mockStats = await getMockStats(mock);
        const summary = summarizeAnswers(run.ctx.answers);
        const context = summarizeContext(run.ctx);
        const fallback = fallbackSummary(run, mockStats);
        const record = {
          name: "2-fallback",
          description:
            "50 servers x 4 players = 200 answers started within ~9s, generous quotas, 20% mock LLM 429s",
          quotaMode: "high",
          mockFailRate: 0.2,
          persistDir: wrangler.persistDir,
          startedWindowMs: run.startedWindowMs,
          loadWallMs: run.loadWallMs,
          summary,
          context,
          mockStats,
          fallback,
          logs: { mock: mock.logPath, wrangler: wrangler.logPath },
        };
        results.runs.run2 = record;
        printRunSummary(
          "Run 2: fallback (50 servers x 4 players, 20% mock LLM 429s)",
          summary,
          context,
          [
            `answer start window: ${run.startedWindowMs} ms (load wall ${run.loadWallMs} ms)`,
            `mock LLM: requests=${mockStats.requests} responses429=${mockStats.responses429} (${mockStats.requests ? ((mockStats.responses429 / mockStats.requests) * 100).toFixed(1) : "0"}%) streamsCompleted=${mockStats.streamsCompleted} streamsAborted=${mockStats.streamsAborted}`,
            `answer models: ${JSON.stringify(fallback.modelCounts)} fallbackAnswers=${fallback.fallbackAnswers} exhaustedRetries=${fallback.exhaustedRetries}`,
            `mock byModel: ${JSON.stringify(mockStats.byModel)}`,
            `logs: ${mock.logPath} , ${wrangler.logPath}`,
          ],
        );
      } finally {
        await stopProcess(wrangler);
        await stopProcess(mock);
      }
    }

    // ---- Run 3: default quotas, per-player (and per-server) 429s --------
    if (runs.has(3)) {
      const runLabel = "run3-default-quotas";
      let mock;
      let wrangler;
      try {
        mock = await startMock(runLabel, 0);
        wrangler = await startWrangler(runLabel, mock.port, { highQuotas: false });
        console.log(
          `[run3] mock port=${mock.port} wrangler=${wrangler.url} quotas=default (player 6/min, server 60/min)`,
        );

        const perPlayer = await runPerPlayerQuotaScenario(runLabel, wrangler.url);
        const perPlayerSummary = summarizeAnswers(perPlayer.acceptedAnswers);
        const perPlayerContext = summarizeContext(perPlayer.ctx);
        const perPlayerRecord = {
          name: "3-default-quotas-per-player",
          description:
            "1 server, 4 players x 8 concurrent requests (default PLAYER_PER_MIN=6, SERVER_PER_MIN=60)",
          totalAttempts: perPlayer.totalAttempts,
          accepted: perPlayer.acceptedAnswers.length,
          rejected429: perPlayer.rejectedAnswers.length,
          expectedRejected: perPlayer.expectedRejected,
          perPlayer: perPlayer.perPlayer,
          summary: perPlayerSummary,
          context: perPlayerContext,
        };

        const perServer = await runPerServerQuotaScenario(runLabel, wrangler.url);
        const perServerSummary = summarizeAnswers(perServer.acceptedAnswers);
        const perServerContext = summarizeContext(perServer.ctx);
        const perServerRecord = {
          name: "3-default-quotas-per-server",
          description:
            "1 server, 11 players x 6 concurrent requests (default SERVER_PER_MIN=60, per-player stays within 6)",
          totalAttempts: perServer.totalAttempts,
          accepted: perServer.acceptedAnswers.length,
          rejected429: perServer.rejectedAnswers.length,
          expectedAccepted: 60,
          expectedRejected: 6,
          actual: {
            accepted: perServer.acceptedAnswers.length,
            rejected: perServer.rejectedAnswers.length,
            otherStatuses: perServer.otherStatuses,
          },
          ok: perServer.ok,
          summary: perServerSummary,
          context: perServerContext,
        };

        const mockStats = await getMockStats(mock);
        const record = {
          name: "3-default-quotas",
          description: "Default quota checks: per-player 6/min and per-server 60/min",
          quotaMode: "default",
          mockFailRate: 0,
          persistDir: wrangler.persistDir,
          perPlayer: perPlayerRecord,
          perServer: perServerRecord,
          mockStats,
          logs: { mock: mock.logPath, wrangler: wrangler.logPath },
        };
        results.runs.run3 = record;

        printRunSummary(
          "Run 3a: default quotas - per-player limit (4 players x 8 requests)",
          perPlayerSummary,
          perPlayerContext,
          [
            `attempts=${perPlayer.totalAttempts} accepted=${perPlayer.acceptedAnswers.length} 429s=${perPlayer.rejectedAnswers.length} (expected ${perPlayer.expectedRejected})`,
            `perPlayer: ${JSON.stringify(perPlayer.perPlayer.map((p) => ({ playerId: p.playerId, total: p.total, accepted: p.accepted, rejected429: p.rejected429, other: p.otherStatuses, ok: p.ok })))}`,
            `retry samples: ${JSON.stringify(perPlayer.perPlayer[0]?.retryChecks || [])}`,
          ],
        );
        printRunSummary(
          "Run 3b: default quotas - per-server limit (11 players x 6 requests)",
          perServerSummary,
          perServerContext,
          [
            `attempts=${perServer.totalAttempts} accepted=${perServer.acceptedAnswers.length}/60 expected 429s=${perServer.rejectedAnswers.length}/6 expected other=${JSON.stringify(perServer.otherStatuses)} quotaOk=${perServer.ok}`,
            `mock: requests=${mockStats.requests} streamsCompleted=${mockStats.streamsCompleted} 429s=${mockStats.responses429}`,
            `logs: ${mock.logPath} , ${wrangler.logPath}`,
          ],
        );
      } finally {
        await stopProcess(wrangler);
        await stopProcess(mock);
      }
    }
  } finally {
    await cleanupAllChildren();
  }

  const resultsPath = path.join(LOAD_DIR, "results.json");
  fs.writeFileSync(resultsPath, `${JSON.stringify(results, null, 2)}\n`);
  if (STATE_ROOT !== STATE_DIR) {
    fs.rmSync(STATE_ROOT, { recursive: true, force: true });
  }
  console.log(`\n[load] results written to ${resultsPath}`);
  console.log("[load] all started processes stopped");
}

main().catch(async (error) => {
  console.error("[load] failed:", error?.stack || error);
  await cleanupAllChildren();
  if (STATE_ROOT !== STATE_DIR) {
    fs.rmSync(STATE_ROOT, { recursive: true, force: true });
  }
  process.exit(1);
});
