# Deploying the OpenUI Roblox relay

Everything below is run from `relay/`. Node and pnpm live at `/home/ubuntu/.local/node/bin` on this machine; add them to `PATH` first if needed:

```sh
cd relay
export PATH=/home/ubuntu/.local/node/bin:$PATH
pnpm install
```

The Worker deploys to `openui-roblox-relay` on `workers.dev` (there are no routes or custom domains in `wrangler.jsonc`). Its first deploy applies the two Durable Object SQLite migrations in `wrangler.jsonc`: `v1` creates `AnswerSession` and `v2` creates `RateLimiter`, both with `new_sqlite_classes` (required on the Workers Free plan).

## First deploy

1. Check Cloudflare login and account:

   ```sh
   pnpm exec wrangler whoami
   ```

   It must print the intended account. If it does not, run `pnpm exec wrangler login` (or provide `CLOUDFLARE_API_TOKEN` for the account) and re-check.

2. Set the two Worker secrets (values are entered at the prompt; never put them in `wrangler.jsonc`):

   ```sh
   pnpm exec wrangler secret put RELAY_SECRET
   pnpm exec wrangler secret put LLM_API_KEY
   ```

   - `RELAY_SECRET` — the shared bearer token that the Roblox game server and this relay both know. Every `/v1/*` request must send `Authorization: Bearer <RELAY_SECRET>`; if the secret is unset or wrong, the relay fails closed with `401 {"error":"unauthorized"}`.
   - `LLM_API_KEY` — the API key for the OpenAI-compatible LLM provider at `LLM_BASE_URL` (default `https://opencode.ai/zen/go/v1`). If it is unset, answers finish with an `LLM_API_KEY is not configured` error.

   On a brand-new account where the Worker does not exist yet, Wrangler may ask `There doesn't seem to be a Worker called "openui-roblox-relay". Do you want to create a new Worker...` — answer yes (it creates a placeholder) and the next step replaces it. Alternatively, run `pnpm deploy` first and then set the secrets: deploying without them is safe because `/v1/*` fails closed with 401 until `RELAY_SECRET` is set, and each `wrangler secret put` immediately deploys the existing code with the new secret.

3. Deploy:

   ```sh
   pnpm deploy
   ```

   This runs `scripts/generate-system-prompt.mjs` and then `wrangler deploy`. If Wrangler prompts to register a `workers.dev` subdomain, accept it. Note the printed URL, typically:

   ```text
   https://openui-roblox-relay.<your-subdomain>.workers.dev
   ```

   First-deploy output should provision both Durable Object namespaces (`AnswerSession` and `RateLimiter`) and upload the bundle (about 107 KiB raw / 30 KiB gzip locally, well under the 64 MiB Free-plan uncompressed Worker size limit).

4. Smoke test the deployed Worker:

   ```sh
   curl -sS https://openui-roblox-relay.<your-subdomain>.workers.dev/healthz
   # {"ok":true}

   RELAY_URL=https://openui-roblox-relay.<your-subdomain>.workers.dev \
   RELAY_SECRET=<same value you set for RELAY_SECRET> \
   node scripts/smoke.mjs "Create a small welcome card titled 'Hello Roblox'"
   ```

   `scripts/smoke.mjs` takes the base URL from the `RELAY_URL` environment variable, not as a positional argument: positional arguments are joined into the question text. It prints the streamed OpenUI program followed by `Model: ...` and `Answer ID: ...`. `RELAY_URL` defaults to `http://127.0.0.1:8787` if omitted.

   Optional auth check: omitting the header must fail closed:

   ```sh
   curl -sS -i -X POST https://openui-roblox-relay.<your-subdomain>.workers.dev/v1/answers \
     -H 'Content-Type: application/json' \
     -d '{"messages":[{"role":"user","content":"hi"}]}'
   # HTTP/2 401  {"error":"unauthorized"}
   ```

Non-secret defaults in `wrangler.jsonc`: `LLM_BASE_URL=https://opencode.ai/zen/go/v1`, `LLM_MODELS=hy4-flash,subq-savant-1.4-free,iceman-contributor-free`, `PLAYER_PER_MIN=6`, `SERVER_PER_MIN=60`.

## Rollback

List recent deployments, then roll back to a previous version ID (or run without an ID to pick interactively):

```sh
pnpm exec wrangler deployments list
pnpm exec wrangler rollback <version-id> --message "reason for rollback"
# interactive: pnpm exec wrangler rollback
```

A rollback creates a new deployment at 100% of traffic for the selected version. It does **not** change secrets, `vars`, Durable Object storage, or Durable Object migrations. Cloudflare will not roll back across a Durable Object lifecycle/migration change, so there is no version to roll back to before the first deploy that created `AnswerSession` and `RateLimiter`; rollback works for later code-only deploys. Only the 100 most recent versions (within 30 days) can be rolled back to.

## Tail logs

Real-time logs (console output, exceptions, request metadata):

```sh
pnpm exec wrangler tail
# print pretty, only errors, or filter by text:
pnpm exec wrangler tail --format pretty --status error
pnpm exec wrangler tail --search "streaming from model"
```

`observability` (Workers Logs with invocation logs) is enabled in `wrangler.jsonc`, so logs are also retained in the Cloudflare dashboard under **Workers & Pages → openui-roblox-relay → Logs**. Useful relay log lines include `[answer] streaming from model <name>` and `[answer] model <name> failed before first token: ...`.
