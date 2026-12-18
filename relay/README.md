# OpenUI Roblox relay

Cloudflare Worker (Hono) + one SQLite-backed Durable Object per answer. A Roblox game server POSTs a conversation, the relay asks an OpenAI-compatible LLM to answer in OpenUI Lang, and streams persisted deltas back over SSE or polling.

## API

All `/v1/*` requests require `Authorization: Bearer <RELAY_SECRET>`.

- `GET /healthz` (no auth) → `{ "ok": true }`
- `POST /v1/answers` body `{ "messages": [{ "role": "user", "content": "..." }], "playerId"?: "...", "serverId"?: "...", "locale"?: "pt-br", "game"?: { "name"?: "...", "actions"?: "...", "catalog"?: "...", "context"?: "..." } }` → `{ "id": "..." }`.
  Creates a Durable Object named by a random UUID and starts generation inside the DO.
  - `playerId` and `serverId` are optional non-empty strings identifying the caller. When present they are rate-limited independently through the `RateLimiter` Durable Object (one bucket per key): defaults are 6 answers/minute per player (`PLAYER_PER_MIN`) and 60 answers/minute per server (`SERVER_PER_MIN`). Over the limit returns `429 { "error": "rate_limited", "retryAfterMs": <number> }` with a `Retry-After` header. Requests without the corresponding id skip that quota.
  - Prompts with any message content over 4000 characters return `413 { "error": "prompt too long" }`; conversations with more than 20 messages return `413 { "error": "too many messages" }`.
  - `game` is an optional object describing what the game offers so the LLM can use real item ids and real server actions. Every field is optional plain text already formatted by the game server: `name` (≤80 chars), `actions` (≤3000 chars, one signature per line such as `Buy(itemId: string, quantity?: number) — Buy an item`), `catalog` (≤4000 chars, item ids and details), and `context` (≤2000 chars, the current player's situation). Wrong types return `400 { "error": "game.<field> must be a string" }` (or `game must be an object`); oversized fields return `413 { "error": "game.<field> too long" }`. For each answer the relay appends a `## This game` section to the static system prompt with the present subsections (`Game: <name>`, `### Game actions`, `### Items`, `### Player right now`). Lines starting with markdown headings (`# `, `## `, …) are stripped from game-provided text so it cannot fake prompt sections, and the added section is capped at 8000 characters. The generated static prompt is cached unchanged; the combined prompt is built per answer. Omitting `game` (or supplying no non-empty fields) leaves the system prompt as the static prompt alone.
  - `locale` is an optional BCP-47-ish player language tag (≤16 chars, matching `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`; wrong type or malformed tag returns `400 { "error": "locale must be a string" }` / `{ "error": "locale must be a valid locale tag" }`). When present and not English, the relay appends one line after the game section: `Write all player-facing text in <language name> (<locale>). Keep ids, action names, component names and code in English.` Common Roblox locales (`en`, `es`, `pt-br`, `fr`, `de`, `it`, `ja`, `ko`, `zh-cn`, `zh-tw`, `ru`, `tr`, `id`, `th`, `vi`, `pl`, `ar`) map to readable language names; other tags fall back to the raw locale as the name. English locales (`en`, `en-*`) and omitted `locale` leave the prompt unchanged.
- `GET /v1/answers/:id/stream` → `text/event-stream`. Replays stored chunks, then live ones:
  - `event: delta` / `data: {"seq":1,"text":"..."}`
  - `event: done` / `data: {"model":"..."}` (or `event: error` / `data: {"message":"..."}`)
- `GET /v1/answers/:id/poll?after=<seq>` →
  `{ "chunks": [{ "seq": 1, "text": "..." }], "done": true, "model": "...", "error": "..." }`
  (`model` is present once a model has answered; `error` is present on failure; `done` is true for both `done` and `error` states). `after` is the last sequence number already received.
- Unknown ids return `404 { "error": "not found" }`. Cleaned-up/expired answers return `404 { "error": "expired" }`.

## LLM and fallback chain

- `LLM_BASE_URL` defaults to `https://opencode.ai/zen/go/v1`
- `LLM_API_KEY` is a secret (local: `.dev.vars`, deployed: `wrangler secret put LLM_API_KEY`)
- `LLM_MODELS` defaults to `hy4-flash,subq-savant-1.4-free,iceman-contributor-free` (fastest first; iceman reasons for ~50s before its first token)
- `PLAYER_PER_MIN` defaults to `6`
- `SERVER_PER_MIN` defaults to `60`

Models are tried in order. The relay moves to the next model if the request fails before the first text token: any non-2xx HTTP status (including 404 unknown model, 429, 5xx), network error, empty stream, or a 20-second timeout to first byte/body data. Once a model has produced a token, errors are terminal instead of falling back, so output is never mixed across models. The winning model is stored and returned by poll and the `done` event. OpenCode Go requests include a stable `x-opencode-session` per answer and a client `User-Agent`, as required by that endpoint.

## System prompt generation

`scripts/generate-system-prompt.mjs` builds the prompt from `../library/brickbloom.spec.json` and `../library/prompt.md` via the shared `library/build-prompt.mjs` builder (the same one `library/validate.mjs` uses) in Node at build time and writes `src/system-prompt.generated.ts`. Game actions are not merged into the base prompt; games send them per request through the `game` field. Running `pnpm generate` (also done automatically by `dev`, `test`, `build`, and `deploy`) regenerates it, so editing the Brickbloom spec or prompt options updates the prompt without pulling `@openuidev/lang-core` into Workerd.

## Durable Object and background generation

Each answer DO (`AnswerSession`) owns its SQLite database:

- `meta(key, value)` stores `status`, `model`, `error`, `messages`, and `session_id`
- `chunks(seq, text)` stores every non-empty text delta with an explicit increasing sequence number

A second SQLite-backed DO class, `RateLimiter` (binding `RATE_LIMITER`), holds token-bucket state per caller key via `idFromName`. Its state is in the `v2` migration in `wrangler.jsonc`; the existing `v1` migration is unchanged.

Answer cleanup runs through Durable Object alarms. Creating an answer sets an alarm for 15 minutes after creation; finishing (done or error) reschedules it for 10 minutes after finishing. When the alarm fires, it calls `deleteAll()` to wipe the answer's storage and leaves an `expired` tombstone so later poll/stream requests return `404 { "error": "expired" }` instead of looking like an unknown id.

`POST /start` persists `running`, then starts `run()` via `this.ctx.waitUntil(...)` inside the DO and returns immediately. All LLM `fetch()` calls and SSE parsing happen inside the DO, not in the Worker request that created the answer. `ctx.waitUntil` keeps a DO from being evicted until its promise settles or up to 15 minutes (Cloudflare Durable Objects lifecycle docs), so generation does not depend on a connected SSE client. SSE endpoints and polling only read persisted chunks; they never own the LLM fetch.

Verified:

- Automated tests create an answer and wait for completion via polling without ever opening `/stream`; the stored chunks and model are complete, and a later `/stream` request replays all deltas and `done`.
- Automated test cancels an SSE response body immediately after creation; polling still reaches `done` with all 3 chunks.
- Against `wrangler dev` with the real LLM: created an answer, made no stream connection and no requests for 6 seconds, then the first poll returned `done=true chunks=3 model=iceman-contributor-free`; a late `/stream` replay emitted 3 `delta` events and a `done` event.

Note: after the 15-minute/eviction window, chunks already written remain in SQLite and can still be polled/streamed, but an interrupted generation is not resumed.

## Commands

```sh
cd relay
pnpm install
```

Local dev needs `relay/.dev.vars` (gitignored):

```sh
RELAY_SECRET=<random-shared-secret>
LLM_API_KEY=<opencode-api-key>
```

```sh
# dev (regenerates system prompt, starts Worker + DO on http://127.0.0.1:8787)
pnpm dev

# smoke against a running relay (prints streamed text and model)
RELAY_URL=http://127.0.0.1:8787 RELAY_SECRET=<same-secret> node scripts/smoke.mjs "Your question here"
# or: RELAY_URL=... RELAY_SECRET=... pnpm smoke

# tests (Workers runtime via @cloudflare/vitest-pool-workers, mocked streaming LLM)
pnpm test

# typecheck / dry-run bundle
pnpm typecheck
pnpm build

# deploy (not run by this task; upload secrets once first)
wrangler secret put RELAY_SECRET
wrangler secret put LLM_API_KEY
pnpm deploy
```

`wrangler.jsonc` uses `new_sqlite_classes` for `AnswerSession`, so the DO is SQLite-backed and compatible with the Workers free plan.
