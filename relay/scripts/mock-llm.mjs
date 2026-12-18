#!/usr/bin/env node
// Local OpenAI-compatible streaming mock for relay load testing.
//
//   node scripts/mock-llm.mjs --port=8899 --fail-rate=0
//
// Streams a fixed ~1.5KB OpenUI program in 40 deltas: first token after
// 300ms, then one delta every 20-80ms. With --fail-rate=X (0..1) it returns
// HTTP 429 for X% of chat-completion requests to exercise model fallback.

import http from "node:http";
import { pathToFileURL } from "node:url";

export const FIRST_TOKEN_DELAY_MS = 300;
export const JITTER_MIN_MS = 20;
export const JITTER_MAX_MS = 80;
export const DELTA_COUNT = 40;

const PROGRAM_LINES = [
  'root = Page("Brickbloom Forge", [hero, wallet, quests, market, actions], "A cozy crafting and trading game.")',
  'hero = Panel("Welcome back, builder", [intro, progress], "Your forge is warm and ready.", "🔥", "primary")',
  'intro = Text("You have 3 unclaimed orders and 1 new blueprint waiting in the workshop.")',
  'progress = Progress("Forge level 7", 0.72, "Need 240 XP to reach level 8")',
  'wallet = Card("Your wallet", [coins, gems, energy], "Tap a currency to see recent trades.")',
  'coins = Stat("Coins", 1840, "+120 today")',
  'gems = Stat("Gems", 37, "+4 today")',
  'energy = Stat("Energy", "86 / 100", "Restores fully in 14 minutes")',
  'quests = Card("Daily quests", [q1, q2, q3], "Resets in 6 hours")',
  'q1 = Row("Smelt 12 iron bars", "8 / 12", "in_progress")',
  'q2 = Row("Trade with 3 neighbors", "3 / 3", "complete")',
  'q3 = Row("Craft one emerald ring", "0 / 1", "ready")',
  'market = Table("Market", ["Item", "Price", "Stock"], [["Iron bar", "12 coins", "240"], ["Oak plank", "8 coins", "390"], ["Emerald", "150 coins", "12"]])',
  'actions = Row("Quick actions", [buyIron, sellPlank, openCraft], "Buttons call real game actions.")',
  'buyIron = Button("Buy iron bars", "Buy(\\"iron_bar\\", 1)", "primary")',
  'sellPlank = Button("Sell oak planks", "Sell(\\"oak_plank\\", 5)", "secondary")',
  'openCraft = Button("Open crafting bench", "OpenCrafting()", "secondary")',
  'footer = Text("Ask for a build planner, a trade route, or help finishing your daily quests.")',
  'tips = Text("Tip: trade iron bars for oak planks, then craft emerald rings for bonus coins.")',
];

export const PROGRAM = `${PROGRAM_LINES.join("\n")}\n`;

// Split the fixed program into DELTA_COUNT non-empty pieces (roughly equal).
export const PROGRAM_CHUNKS = (() => {
  const chars = Array.from(PROGRAM);
  const chunks = [];
  for (let i = 0; i < DELTA_COUNT; i++) {
    const start = Math.floor((i * chars.length) / DELTA_COUNT);
    const end = Math.floor(((i + 1) * chars.length) / DELTA_COUNT);
    chunks.push(chars.slice(start, end).join(""));
  }
  return chunks;
})();

function createStats(failRate) {
  return {
    failRate,
    requests: 0,
    responses429: 0,
    streamsStarted: 0,
    streamsCompleted: 0,
    streamsAborted: 0,
    deltasSent: 0,
    byModel: {},
    programChars: PROGRAM.length,
    programBytes: Buffer.byteLength(PROGRAM, "utf8"),
    deltaCount: PROGRAM_CHUNKS.length,
    startedAt: new Date().toISOString(),
  };
}

function modelStats(stats, model) {
  if (!stats.byModel[model]) {
    stats.byModel[model] = {
      requests: 0,
      responses429: 0,
      streamsStarted: 0,
      streamsCompleted: 0,
      streamsAborted: 0,
    };
  }
  return stats.byModel[model];
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function parseArgs(argv) {
  let port = Number(process.env.MOCK_LLM_PORT || 8899);
  let failRate = Number(process.env.MOCK_429_RATE || 0);
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--port" || arg.startsWith("--port=")) {
      port = Number(arg.includes("=") ? arg.split("=")[1] : argv[++i]);
    } else if (arg === "--fail-rate" || arg.startsWith("--fail-rate=")) {
      failRate = Number(arg.includes("=") ? arg.split("=")[1] : argv[++i]);
    }
  }
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new Error(`invalid --port: ${port}`);
  }
  if (!Number.isFinite(failRate) || failRate < 0 || failRate > 1) {
    throw new Error(`invalid --fail-rate: ${failRate}`);
  }
  return { port, failRate };
}

export function createMockServer({ failRate = 0 } = {}) {
  const stats = createStats(failRate);

  const server = http.createServer((req, res) => {
    const url = new URL(req.url || "/", "http://127.0.0.1");

    if (req.method === "GET" && url.pathname === "/healthz") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true, failRate: stats.failRate }));
      return;
    }
    if (req.method === "GET" && url.pathname === "/stats") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(stats));
      return;
    }
    if (req.method === "POST" && url.pathname === "/reset") {
      Object.assign(stats, createStats(failRate));
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true }));
      return;
    }
    if (req.method !== "POST" || !url.pathname.endsWith("/chat/completions")) {
      res.writeHead(404, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: "not found" }));
      return;
    }

    let raw = "";
    req.setEncoding("utf8");
    req.on("data", (chunk) => {
      raw += chunk;
    });
    req.on("end", () => {
      let body = {};
      try {
        body = JSON.parse(raw);
      } catch {
        res.writeHead(400, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ error: { message: "invalid json" } }));
        return;
      }

      stats.requests += 1;
      const model = typeof body?.model === "string" ? body.model : "unknown";
      const ms = modelStats(stats, model);
      ms.requests += 1;

      if (Math.random() < failRate) {
        stats.responses429 += 1;
        ms.responses429 += 1;
        console.log(`[mock] 429 model=${model} requests=${stats.requests} response429s=${stats.responses429}`);
        res.writeHead(429, {
          "Content-Type": "application/json",
          "Retry-After": "1",
        });
        res.end(
          JSON.stringify({
            error: { message: "mock injected 429", type: "rate_limit_error" },
          }),
        );
        return;
      }

      stats.streamsStarted += 1;
      ms.streamsStarted += 1;

      res.writeHead(200, {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache",
        Connection: "keep-alive",
      });

      let finished = false;
      let aborted = false;
      let abortedCounted = false;
      const markAborted = () => {
        if (finished || abortedCounted) return;
        aborted = true;
        abortedCounted = true;
        stats.streamsAborted += 1;
        ms.streamsAborted += 1;
      };
      res.on("close", markAborted);
      res.on("error", markAborted);

      const writeData = (payload) => {
        if (res.destroyed || aborted) return false;
        res.write(`data: ${JSON.stringify(payload)}\n\n`);
        return true;
      };
      const envelope = (delta, finishReason = null) => ({
        id: "chatcmpl-mock",
        object: "chat.completion.chunk",
        created: Math.floor(Date.now() / 1000),
        model,
        choices: [
          {
            index: 0,
            delta,
            finish_reason: finishReason,
          },
        ],
      });

      void (async () => {
        try {
          await sleep(FIRST_TOKEN_DELAY_MS);
          if (res.destroyed) {
            markAborted();
            return;
          }

          for (let i = 0; i < PROGRAM_CHUNKS.length; i++) {
            if (res.destroyed) {
              markAborted();
              return;
            }
            const ok = writeData(envelope({ content: PROGRAM_CHUNKS[i] }));
            if (!ok) {
              markAborted();
              return;
            }
            stats.deltasSent += 1;
            if (i < PROGRAM_CHUNKS.length - 1) {
              const jitter =
                JITTER_MIN_MS + Math.random() * (JITTER_MAX_MS - JITTER_MIN_MS);
              await sleep(jitter);
            }
          }

          if (res.destroyed) {
            markAborted();
            return;
          }
          if (!writeData(envelope({}, "stop"))) {
            markAborted();
            return;
          }
          if (res.destroyed) {
            markAborted();
            return;
          }
          res.write("data: [DONE]\n\n");
          finished = true;
          stats.streamsCompleted += 1;
          ms.streamsCompleted += 1;
          res.end();
        } catch (error) {
          if (!res.destroyed) {
            console.error("[mock] stream error", error);
            try {
              res.destroy();
            } catch {
              // ignore
            }
          }
          markAborted();
        }
      })();
    });
  });

  server.keepAliveTimeout = 65_000;
  server.headersTimeout = 70_000;
  return { server, stats };
}

async function main() {
  const { port, failRate } = parseArgs(process.argv.slice(2));
  const { server, stats } = createMockServer({ failRate });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(port, "127.0.0.1", resolve);
  });
  const address = server.address();
  const actualPort = typeof address === "object" && address ? address.port : port;
  console.log(
    `[mock] listening on http://127.0.0.1:${actualPort} failRate=${failRate} programChars=${stats.programChars} programBytes=${stats.programBytes} deltas=${stats.deltaCount}`,
  );

  const shutdown = () => {
    console.log(
      `[mock] shutting down requests=${stats.requests} 429s=${stats.responses429} completed=${stats.streamsCompleted} aborted=${stats.streamsAborted}`,
    );
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 1000).unref();
  };
  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
}

const isEntry =
  process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isEntry) {
  main().catch((error) => {
    console.error("[mock] fatal:", error);
    process.exit(1);
  });
}
