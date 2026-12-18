# Engine test runner

Runs the Lune `tests/**/*.spec.luau` suite inside the real Roblox engine through Open Cloud
Luau Execution.

## Commands

Validate the generated bundles locally under Lune (no Open Cloud credentials needed):

```sh
node tools/engine/run.mjs --dry-run
```

Run the whole suite in the configured Roblox place:

```sh
node tools/engine/run.mjs
```

The real run reads `ROBLOX_API_KEY`, `ROBLOX_UNIVERSE_ID`, `ROBLOX_PLACE_ID` (and optional
`ROBLOX_API_BASE`) through `tools/opencloud/config.mjs` — environment variables or
`~/.config/openui-roblox/secrets.env`. Optional flags: `--version N` (or `ROBLOX_PLACE_VERSION=N`)
and `--timeout 120s`.

## How it works

- `bundle.mjs` bundles each spec with its required `src/`/`tests/` modules, a module-system
  `require` shim, inlined fixture/golden JSON as Luau long strings in a virtual filesystem, and
  shims for `@lune/fs` and `@lune/serde` (JSON through `src/OpenUI/lang/json.luau`, preserving
  key order and JS semantics rather than using `HttpService:JSONDecode`).
- Specs needing Lune-only modules (`@lune/roblox`, `@lune/luau`, etc.) are skipped and listed
  with their reason in the output.
- Each bundle prints one compact JSON result line at the end:
  `{"passed":N,"failed":N,"skipped":[...],"failures":[{"name":...,"error":...}]}`.
- If the combined script would exceed the documented 4 MB Luau Execution script size limit,
  specs are split into several bundles that run sequentially.

## Open Cloud limits

From <https://create.roblox.com/docs/cloud/reference/LuauExecutionSessionTask>:

- "Scripts can be up to 4 MB in size and run for up to 5 minutes."
- "The total size of the return values after JSON serialization must not exceed 4 MB."
- "A maximum of 450 KB of logs are retained. If the amount of logs exceeds the limit, older
  logs are discarded."
- At most 10 incomplete tasks per place; task creation is rate-limited (5 per minute per API
  key owner).
