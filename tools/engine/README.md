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
  `require` shim, inlined fixture/golden/library JSON as Luau long strings in a virtual
  filesystem, and shims for `@lune/fs`, `@lune/serde` (JSON through
  `src/OpenUI/lang/json.luau`, preserving key order and JS semantics rather than using
  `HttpService:JSONDecode`) and `@lune/task`.
- `@lune/roblox` and `tests/mock/roblox.luau` resolve to
  `tools/engine/shims/roblox-engine.luau` in the engine bundle. The shim wraps the real engine
  Datatypes, services and Instances with a thin proxy that only adds test-firable signals and
  the `Mock.*` helpers used by the suite; properties, hierarchy, attributes and methods go to
  the real engine Instance. `Mock.layout` waits one frame (`task.wait()`) instead of simulating
  layout, and `Mock.fire`/`Mock.click`/`Mock.type` dispatch to the proxy's test signals.
- In `--dry-run`, the bundle is generated with the real Lune `tests/mock/roblox.luau` and
  `@lune/roblox` injected by the harness (Lune has no Roblox engine globals), so dry-run runs
  the same specs under the Lune mock.
- The engine bundle sets `_G.OPENUI_ENGINE = true`; specs can read it through
  `tests/support/engine.luau` (`Engine.isEngine()` / `Engine.unlessEngine(fn)`). Mock-only
  deterministic numeric assertions (text metrics and exact `AbsoluteSize` layout numbers) are
  guarded so they still run under Lune but are skipped in the engine run.
- Specs needing Lune-only modules (`@lune/luau`) or filesystem writes
  (`@lune/fs` writeFile/writeDir for stress reports) are skipped and listed with their reason
  in the output.
- Each bundle prints one compact JSON result line at the end:
  `{"passed":N,"failed":N,"skipped":[...],"failures":[{"name":...,"error":...}]}`.
- If the combined script would exceed the documented 4 MB Luau Execution script size limit,
  specs are split into several bundles that run sequentially.

## Engine-run caveats

From <https://create.roblox.com/docs/cloud/reference/LuauExecutionSessionTask>:

- "A server launches, loads the place, and executes your code."
- "In a task, physics simulation does not run. Server and local scripts within the place also
  do not automatically run."
- "The script may access and update the data model of the place, including invoking any module
  scripts. However, data model changes are local to the task and cannot be persisted."
- `RunService:IsServer` documents server context as a `Script` with `RunContext.Server` or
  `Legacy`, or a `ModuleScript` required by one.

Luau Execution is a server context with no client renderer/player. The engine can create
`ScreenGui`/`TextLabel` Instances and compute real properties, but GUI layout/rendering docs
say a `ScreenGui` "only shows if parented to a player's `PlayerGui`", and DevForum reports that
`TextBounds` is `0, 0` on the server because text is not rendered (e.g.
<https://devforum.roblox.com/t/225117>) and `AbsoluteSize` can similarly be `0` server-side
(<https://devforum.roblox.com/t/439344>). The engine shim still forwards properties to the
real Instance and `Mock.layout` waits a frame, so if the execution context does compute layout
the real values are used; mock-deterministic layout assertions are skipped on engine.

## Open Cloud limits

From <https://create.roblox.com/docs/cloud/reference/LuauExecutionSessionTask>:

- "Scripts can be up to 4 MB in size and run for up to 5 minutes."
- "The total size of the return values after JSON serialization must not exceed 4 MB."
- "A maximum of 450 KB of logs are retained. If the amount of logs exceeds the limit, older
  logs are discarded."
- At most 10 incomplete tasks per place; task creation is rate-limited (5 per minute per API
  key owner).
