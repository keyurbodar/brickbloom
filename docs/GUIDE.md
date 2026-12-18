# Brickbloom Developer Guide

## 1. What it is

Brickbloom turns an AI answer written in OpenUI Lang into native, themed Roblox UI. The model streams text from your relay; your game server filters it and your client renders it with Roblox instances. Every button the model draws is wired to an action your game server validates and handles, so the game stays in control of every effect.

## 2. Architecture

```text
Player (Roblox client)
  │ ask (RemoteEvent)
  ▼
Game server (ServerScriptService)
  │ OpenUI.Server:ask(player, messages)  ── POST /v1/answers  (Bearer secret)
  ▼                                        { messages, playerId, serverId }
Relay (Cloudflare Worker: Hono routes, auth, quotas, /healthz)
  │
  ▼
Durable Object AnswerSession (SQLite: meta + chunks)  ──►  LLM
  │  model fallback before first token; persisted chunks     (OpenAI-compatible)
  │
  │ SSE GET /v1/answers/:id/stream (Studio)  or  poll GET /v1/answers/:id/poll?after=<seq> (live)
  ▼
Game server filter: Filter.stream(Filter.roblox(player))
  │ finished statements only; string literals filtered for that player
  │ Stream RemoteEvent { id, text, done, error }
  ▼
Client: OpenUI.Client → onAnswer(id) → Session:append(chunk) → OpenUI Lang runtime
  │
  ▼
Native Roblox instances (Panel, Shop, Dialogue, ...)
  │ button press → ActionEvent
  ▼
Client:sendAction(answerId, event)  ── Action RemoteEvent ──►  Game server
                                                                 │ validate + rate limit
                                                                 │ server:onAction(name, handler)
                                                                 ▼
                                                              handler result
  Stream RemoteEvent { id, actionResult = { name, ok, message? } }  ◄──┘
```

## 3. Quick start

You need Node/pnpm, a Cloudflare account for deployment, and Roblox Studio. The working demo lives in `examples/blacksmith/`; this section mirrors its setup with smaller scripts.

### 3.1 Deploy the relay

The relay is a Cloudflare Worker plus two SQLite Durable Objects (`AnswerSession`, `RateLimiter`).

Local development:

```sh
cd relay
pnpm install
```

Create `relay/.dev.vars` (gitignored) with these names. Put your own values in it:

```sh
RELAY_SECRET=<your-shared-secret>
LLM_API_KEY=<your-opencode-api-key>
```

Run locally on `http://127.0.0.1:8787`:

```sh
pnpm dev
```

`pnpm dev` regenerates `src/system-prompt.generated.ts` from `library/brickbloom.spec.json` and `library/prompt.md`, then starts Wrangler. Smoke test it with the same `RELAY_SECRET`:

```sh
RELAY_URL=http://127.0.0.1:8787 RELAY_SECRET=<your-shared-secret> node scripts/smoke.mjs "Your question"
```

Deploy:

```sh
wrangler secret put RELAY_SECRET
wrangler secret put LLM_API_KEY
pnpm deploy
```

Optional plain vars in `relay/wrangler.jsonc`: `LLM_BASE_URL`, `LLM_MODELS`, `PLAYER_PER_MIN`, `SERVER_PER_MIN`. Check the deployed worker with `GET /healthz` (no auth, returns `{"ok":true}`). Do not commit secret values.

### 3.2 Roblox secrets and HTTP requests

The demo reads its relay config from two places:

- `brickbloom_relay_url` (a `ServerStorage` attribute): your relay origin, for example `https://your-relay.workers.dev`
- `brickbloom_relay_secret` (an experience secret read with `HttpService:GetSecret`): the same value as the relay's `RELAY_SECRET`

`OpenUI.Server.new` requires `relayUrl` to be a plain string, while `secret` may be a string or an `HttpService:GetSecret` `Secret`. Put the URL in a constant or a `ServerStorage` attribute, and read the secret with `HttpService:GetSecret("brickbloom_relay_secret")`. For local Studio testing, the demo also accepts a `ServerStorage` attribute named `brickbloom_relay_secret`; see `examples/blacksmith/server/Main.server.luau`.

Enable HTTP requests in the place: **Game Settings → Security → Allow HTTP Requests** (or set `HttpService.HttpEnabled = true`, as `demo.project.json` does).

### 3.3 Install the module

Wally (`wally.toml` in this repo publishes `keyur/openui@0.1.0`):

```toml
[dependencies]
OpenUI = "keyur/openui@0.1.0"
```

Map the package to `ReplicatedStorage.OpenUI` in your Rojo project. Or build an `.rbxm` from this repo and drop it into `ReplicatedStorage` as `OpenUI`:

```sh
rojo build default.project.json -o OpenUI.rbxm
```

### 3.4 Minimal server script

Put this in `ServerScriptService` as a `Script` named `OpenUIServer`.

```lua
-- ServerScriptService/OpenUIServer.server.luau
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI"))

local relayUrl = ServerStorage:GetAttribute("brickbloom_relay_url")
	or "https://YOUR-RELAY.workers.dev"
local ok, secret = pcall(function()
	return HttpService:GetSecret("brickbloom_relay_secret")
end)
if not ok or secret == nil then
	secret = ServerStorage:GetAttribute("brickbloom_relay_secret")
end

local server = OpenUI.Server.new({
	relayUrl = relayUrl,
	secret = secret,
	actions = {
		actions = {
			Buy = {
				params = { itemId = "string", ["quantity?"] = "number" },
			},
		},
	},
})

server:onAction("Buy", function(player, params)
	return { ok = true, message = "Bought " .. tostring(params.itemId) }
end)

local ask = Instance.new("RemoteEvent")
ask.Name = "Ask"
ask.Parent = ReplicatedStorage
ask.OnServerEvent:Connect(function(player, text)
	if type(text) ~= "string" or text == "" then return end
	local _, err = server:ask(player, text)
	if err then warn("[OpenUI] ask failed:", err) end
end)
```

### 3.5 Minimal client script

Put this in `StarterPlayerScripts` as a `LocalScript` named `OpenUIClient`.

```lua
-- StarterPlayerScripts/OpenUIClient.client.luau
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local openUIFolder = ReplicatedStorage:WaitForChild("OpenUI")
local OpenUI = require(openUIFolder)
local Components = require(openUIFolder:WaitForChild("components"))
local library = Components.create({ actions = { actions = { Buy = { params = { itemId = "string", ["quantity?"] = "number" } } } } })
local screen = Instance.new("ScreenGui")
screen.ResetOnSpawn = false
screen.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(420, 520); panel.Position = UDim2.fromOffset(40, 40)
panel.BackgroundTransparency = 1; panel.Parent = screen
local active, client
client = OpenUI.Client.new({
	onAnswer = function(id)
		if active then active:destroy() end
		active = OpenUI.Session.new({
			parent = panel,
			library = library,
			theme = OpenUI.Themes.fantasy,
			platform = {
				viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720),
				touch = UserInputService.TouchEnabled, gamepad = UserInputService.GamepadEnabled,
			},
			callbacks = { onAction = function(event) client:sendAction(id, event) end },
		})
		return active
	end,
})
local box = Instance.new("TextBox")
box.Size = UDim2.fromOffset(300, 40); box.PlaceholderText = "Ask..."; box.Parent = screen
local send = Instance.new("TextButton")
send.Size = UDim2.fromOffset(80, 40); send.Position = UDim2.fromOffset(310, 0)
send.Text = "Ask"; send.Parent = screen
send.Activated:Connect(function()
	if box.Text ~= "" then ReplicatedStorage:WaitForChild("Ask"):FireServer(box.Text) end
end)
```

Press Play in Studio and ask a question. You should see streamed native UI in the frame, and clicking a `@Buy(...)` button should run the server handler. The server automatically sends the declared action signatures to the relay in the `game.actions` field. The client library must also declare the same actions (`Components.create({ actions = declarations })`) so the parser and evaluator emit `@Buy` actions; `OpenUI.library` is the built-in library with no game actions.

## 4. Game actions, assets, and context

### 4.1 Declaring actions in JSON

Game actions use this shape (see `library/games/blacksmith.actions.json`):

```json
{
  "actions": {
    "Buy": {
      "params": { "itemId": "string", "quantity?": "number" },
      "description": "Buy an item from a shop or merchant; pass the item id from the conversation context and optional quantity, default 1."
    },
    "Equip": {
      "params": { "itemId": "string" },
      "description": "Equip an item the player owns; pass the item id from the conversation context."
    }
  }
}
```

Pass the decoded table as `actions` to `OpenUI.Server.new` (or inline it as in the quick start):

```lua
local declarations = HttpService:JSONDecode(jsonText)
local server = OpenUI.Server.new({
	relayUrl = relayUrl,
	secret = secret,
	actions = declarations,
})
```

Register each handler with `server:onAction(name, handler)`:

```lua
server:onAction("Buy", function(player, params)
	if params.quantity and params.quantity > 10 then
		return { ok = false, message = "Too many at once." }
	end
	return { ok = true, message = "Bought " .. params.itemId }
end)
```

The model calls actions as `@Buy("iron_sword")` (or with named params from the language). `description` is shown to the model in the `game.actions` prompt section; the parser uses the action name and the params schema built from `params`.

The server sends the declarations to the relay automatically as the `game.actions` prompt section when you pass `actions` to `Server.new`. To inspect or reuse the signature lines yourself, require the internal module and call `prompt()`:

```lua
local Actions = require(ReplicatedStorage.OpenUI.transport.actions)
local prompt = Actions.new(declarations):prompt()
-- Buy(itemId: string, quantity?: number) — Buy an item...
```

On the client, create a library with the same declarations and pass it to `Session.new({ library = ... })` so `@Buy(...)` is a known action:

```lua
local Components = require(ReplicatedStorage.OpenUI.components)
local library = Components.create({ actions = declarations })
```

### 4.2 What the server validates

Validation only runs when `actions` is passed to `OpenUI.Server.new`. With `actions` set, incoming action events go through `Actions.validate` before the handler:

- Supported param types are `string`, `number`, and `boolean`. A trailing `?` on a param name makes it optional. Unsupported/malformed param specs are ignored when declarations are built.
- Unknown action name or non-string name: rejected with code `unknown_action`, player message `Unknown action`.
- Non-table params, missing required param, or wrong type: rejected with code `bad_params`, player message `Invalid action`.
- Strings must be at most 200 characters. Numbers must be finite (no `NaN`/inf) and within +/-1e9. Booleans must be booleans.
- Extra keys are dropped; the handler receives only declared, validated params.
- Rate limit per player: 0.25 second cooldown between actions (`ACTION_COOLDOWN`), and at most 20 actions per 10 seconds (`ACTION_LIMIT` / `ACTION_WINDOW`). Exceeding either sends `Too fast — please wait a moment`.
- Handler results are normalized: `{ ok = false }` or `false` is failure; `{ ok = true, message = "..." }` is success; any other return is success. `message` is truncated to 200 characters. A thrown handler error is logged as `[OpenUI] action handler failed` and returns `Something went wrong`.
- With `actions` set, the result is sent to that client as `{ id, actionResult = { name, ok, message? } }` on the `Stream` RemoteEvent. `OpenUI.Client` forwards it to `session:actionResult(result)` when the session has that method; the bundled `Session` does not define `actionResult` in this revision, so add a wrapper or use your own remote for action feedback.
- Without `actions`, server validation and action rate limiting are off, handlers run with raw params, and no `actionResult` is sent.

Built-in behavior: `@ToAssistant("...")` sends `type = "continue_conversation"`; the server starts a follow-up question for that player using its conversation history. A button with no action sends its label as `continue_conversation` with the button text as `humanFriendlyMessage`.

### 4.3 Item catalog (Assets API)

`src/OpenUI/assets.luau` resolves model ids to real Roblox assets; the model never invents asset ids.

```lua
local Assets = require(ReplicatedStorage.OpenUI.assets)

local catalog = Assets.new({
	{
		id = "iron_sword",
		name = "Iron Sword",
		price = 50,
		currency = "coins",
		rarity = "common",
		description = "A dependable starter blade.",
		image = "rbxassetid://1234567890", -- rbxassetid://, rbxasset:// or rbxthumb:// only
		model = "Items/IronSword", -- path under ReplicatedStorage, or an Instance
	},
})

-- Or build from a Folder of Models/Tools/BaseParts using Attributes:
-- DisplayName, Price, Currency, Rarity, Image, Icon, Description
local fromFolder = Assets.fromFolder(ReplicatedStorage:WaitForChild("Items"))
```

Assets API:

- `Assets.new(entries?, root?)` creates a catalog from an array of `{ id, ... }` entries or an id-to-entry map.
- `Assets.fromFolder(folder)` walks a Folder and registers Models, Tools, and BaseParts by `Name` using their `DisplayName`, `Price`, `Currency`, `Rarity`, `Image`, `Icon`, `Description` attributes.
- `catalog:register(id, entry?)` adds or replaces an item. Entry fields: `name`, `image`, `model`, `icon`, `price`, `currency`, `rarity`, `description`, `id`.
- `catalog:resolve(ref)` matches exact id, then case-insensitive name, then normalized slug (`"Iron Sword"` == `"iron_sword"` == `"IronSword"`).
- `catalog:resolveImage(ref)` returns a valid Roblox image URL or nil; `http(s)` URLs are rejected. `catalog:resolveModel(ref, root?)` returns the model Instance, lazily resolving path strings under `root` or `ReplicatedStorage`.
- `catalog:toPrompt()` returns compact lines `- id | name | price currency | rarity` under `Items (refer to items by id or name):`.
- `Assets.isValidImageUrl(value)` and `Assets.resolveModelPath(path, root?)` are standalone helpers.

Pass the catalog to each session as `assets = catalog` and/or to `Server.new` as `game.catalog` (the relay prompt uses `catalog:toPrompt()`). `Session` exposes it as `ctx.assets`; the item preview module (`src/OpenUI/components/item-preview.luau`) resolves images and models from it. `ItemTile` itself takes explicit `image` / `icon` props from the answer.

```lua
local session = OpenUI.Session.new({
	parent = panel,
	library = OpenUI.library,
	theme = OpenUI.Themes.fantasy,
	assets = catalog,
})
```

### 4.4 Sending game context (the `game` field)

Relay `POST /v1/answers` accepts an optional `game` object, separate from `messages`. `OpenUI.Server.new` builds it from its `game` option and its `actions` declarations:

```lua
local server = OpenUI.Server.new({
	relayUrl = relayUrl,
	secret = secret,
	actions = declarations,
	game = {
		name = "Blacksmith",
		catalog = catalog, -- an Assets catalog (:toPrompt()) or a preformatted string
		context = function(player)
			return string.format("Level %d, %d coins", 1, 250)
		end,
	},
})
```

`game.name` is a string, `game.catalog` is a string or an Assets catalog (its `toPrompt()` output is used), and `game.context` is a `function(player) -> string`. Declared `actions` are included automatically as `game.actions` from `Actions.new(declarations):prompt()`. The server truncates each field to the relay limits at complete line boundaries before posting; if `game.catalog` or `game.context` throws, the server logs `[OpenUI] game.catalog failed:` / `[OpenUI] game.context failed:` and omits that field. If every field is empty, no `game` field is sent.

Relay limits:

| Field | Limit | Prompt subsection |
| --- | ---: | --- |
| `name` | 80 chars | `Game: <name>` |
| `actions` | 3000 chars | `### Game actions` |
| `catalog` | 4000 chars | `### Items` |
| `context` | 2000 chars | `### Player right now` |

The full appended `## This game` section is capped at 8000 characters. Lines starting with markdown headings (`# `, `## `, ...) are stripped from game text. Wrong types return `400 {"error":"game.<field> must be a string"}` (or `game must be an object`); oversized fields return `413 {"error":"game.<field> too long"}`.

Direct relay request shape:

```json
{
  "messages": [{ "role": "user", "content": "Show me swords" }],
  "playerId": "12345",
  "serverId": "job-id",
  "locale": "pt-br",
  "game": {
    "name": "Blacksmith",
    "actions": "Buy(itemId: string, quantity?: number) — Buy an item",
    "catalog": "iron_sword | Iron Sword | 50 coins | common",
    "context": "Player has 250 coins."
  }
}
```

The relay also accepts an optional `locale` string (BCP-47-ish, <=16 chars, for example `pt-br`). Wrong types return `400 {"error":"locale must be a string"}`; malformed tags return `400 {"error":"locale must be a valid locale tag"}`. Non-English locales append one instruction line so player-facing text is written in that language while ids, actions, component names and code stay in English. `OpenUI.Server.new` does not send `locale` yet; `src/OpenUI/transport/locale.luau` exposes `Locale.forPlayer(player)` for direct relay calls.

## 5. Theming

### 5.1 Presets and tokens

Presets on `OpenUI.Themes`: `clean`, `fantasy`, `scifi`, `cartoon`. A theme is a plain table with these tokens:

- `name: string`
- `font: { display, heading, body, mono }` (Roblox `Font`)
- `text: { xs, sm, md, lg, xl, xxl }`
- `space: { xs, sm, md, lg, xl }`
- `radius: { sm, md, lg, pill }`
- `stroke: { thin, thick }`
- `color: { backdrop, surface, surfaceAlt, surfaceSunken, border, shadow, text, textMuted, textOnAccent }`
- `gradient: { surface?, button? }` (optional `ColorSequence`)
- `tone: { [tone]: { fill, text, stroke, glow? } }` with tones `neutral`, `primary`, `success`, `warning`, `danger`, `info`, `common`, `uncommon`, `rare`, `epic`, `legendary`, `mythic`, `coins`, `gems`
- `motion: { fast, base, pop }` (`TweenInfo`)
- `sound: { click?, open?, success?, error? }` (asset ids; the optional `Sound` module maps these to `press`, `open`, `success`, `failure`)
- `panelImage: { image, sliceCenter }` (optional 9-slice frame art)

Components take semantic props only (`tone`, `variant`, `rarity`, `size`); all colours, fonts, spacing, radii, motion and sound come from the theme.

### 5.2 Overriding tokens

`OpenUI.Themes.make(base, overrides)` deep-merges overrides into a preset and returns a new table without mutating inputs.

```lua
local myTheme = OpenUI.Themes.make(OpenUI.Themes.fantasy, {
	name = "my-game",
	color = {
		surface = Color3.fromRGB(30, 24, 18),
		surfaceAlt = Color3.fromRGB(44, 34, 26),
		border = Color3.fromRGB(138, 100, 44),
		text = Color3.fromRGB(245, 232, 203),
	},
	tone = {
		primary = {
			fill = Color3.fromRGB(210, 150, 50),
			text = Color3.fromRGB(30, 20, 5),
			stroke = Color3.fromRGB(120, 80, 20),
		},
	},
	radius = { md = 6 },
	font = {
		body = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium),
	},
})
```

Pass `theme = myTheme` to every `OpenUI.Session.new` and to `PanelHost.new` so the chrome and rendered UI match.

### 5.3 Matching an existing game GUI

`OpenUI.Themes.fromGui(screenGui)` derives a theme from an existing `ScreenGui`: the most common `FontFace` (or legacy `Font`), `BackgroundColor3`, `TextColor3`, and `UICorner` radius win; anything missing falls back to `clean`. It returns `Themes.make(clean, overrides)`.

```lua
local myTheme = OpenUI.Themes.fromGui(existingScreenGui)
local tuned = OpenUI.Themes.make(myTheme, {
	tone = { primary = { fill = Color3.fromRGB(220, 80, 60) } },
})
```

`fromGui` does not change fonts on non-text descendants, gradients, image art, or tones; override those tokens explicitly with `Themes.make` for a closer match.

### 5.4 Replacing a component

Use `Components.create({ actions?, overrides? })` to build a library with overridden components. `overrides` is keyed by component name; each override is `function(props, ctx, default)` where `default(props, ctx)` renders the built-in component. Unknown names and non-function overrides error. The module is at `ReplicatedStorage.OpenUI.components`; it is not re-exported on the `OpenUI` table in this revision.

```lua
local Components = require(ReplicatedStorage.OpenUI.components)

local myLibrary = Components.create({
	actions = declarations,
	overrides = {
		Button = function(props, ctx, default)
			local node = default(props, ctx)
			-- Wrap, replace or post-process the vnode tree here; returning default(...) uses the built-in.
			return node
		end,
	},
})
```

Pass `library = myLibrary` to `Session.new`. `Components.library` is the default library (root `Panel`). To build a full custom library instead, the underlying API is still exposed through `OpenUI.Library`:

- `Library.defineComponent({ name, description, props, component })`
- `Library.props({ { name, schema, required?, description? }, ... })`
- `Library.defineFunction(...)` / `Library.defineAction(...)`
- `Library.createLibrary({ root = "Panel", components = { ... }, actions = { ... }, functions = { ... } })`

A component is `function(props, ctx): VNode?`; `ctx` carries `theme`, `platform`, `assets`, `isStreaming`, `formName`, `render`, `renderList`, `state`, `field`, `trigger`. Build host trees with `src/OpenUI/render/vnode.luau` (`V.h`). See `docs/COMPONENTS.md`. To change only the look of the built-in library, override theme tokens instead of replacing components.

### 5.5 Optional panel host

`src/OpenUI/render/panel-host.luau` places answers on screen without fighting your HUD. It is not re-exported on the `OpenUI` table in this revision; require its module path:

```lua
local PanelHost = require(ReplicatedStorage.OpenUI.render["panel-host"])
local host = PanelHost.new({ theme = myTheme })
```

`PanelHost.new({ host?, theme, platform?, maxHistory?, onClose?, displayOrder? })` creates a safe-area `ScreenGui` with a side sheet on desktop/wide screens and a bottom sheet (with drag handle) on touch or viewports narrower than 700px. Methods: `open(answerId)` returns the parent frame for a session; `track(answerId, destroyFn)` cleans up when history evicts or closes; `setStreaming(answerId, streaming)` updates the header indicator; `back()`, `forward()`, `close()`, `destroy()`. It attaches `Navigation.attach` for gamepad/touch/back.

### 5.6 Optional ask bar

`src/OpenUI/render/ask-bar.luau` is a themed bottom-center input with a send button and up to four suggestion chips:

```lua
local AskBar = require(ReplicatedStorage.OpenUI.render["ask-bar"])
local askRemote = ReplicatedStorage:WaitForChild("Ask")
local bar = AskBar.new({
	parent = screen,
	theme = myTheme,
	placeholder = "Ask about the forge...",
	suggestions = { "What do you sell?", "Any quests?" },
	onSubmit = function(text)
		askRemote:FireServer(text)
	end,
})
local disconnectPrompt = AskBar.bindPrompt(npcPrompt, bar)
local disconnectHotkey = AskBar.bindHotkey(Enum.KeyCode.F, bar)
```

Options: `host?`, `parent`, `theme`, `placeholder?`, `suggestions?`, `maxLength?`, `onSubmit(text)`, `cooldown?`. Methods: `open(prefill?)`, `close()`, `setSuggestions(list?)`, `setBusy(value)`, `destroy()`. `AskBar.bindPrompt(prompt, askBar)` and `AskBar.bindHotkey(keyCode, askBar, host?)` return disconnect functions. The bar tracks keyboard/touch layout, lifts above the on-screen keyboard, enforces cooldown/busy state, and attaches navigation with back-to-close.

### 5.7 Optional UI sounds

`src/OpenUI/render/sound.luau` pre-creates one `Sound` per kind in an `OpenUISounds` `SoundGroup`:

```lua
local Sound = require(ReplicatedStorage.OpenUI.render.sound)
local sound = Sound.new({ theme = myTheme, volume = 0.5 })
sound:play("press")
```

`sound:play(kind)` accepts `"press"`, `"success"`, `"failure"`, `"open"`, `"close"`. Also: `setEnabled(enabled)`, `setVolume(volume)`, `setTheme(theme)`, `destroy()`. IDs come from `theme.sound` (or `theme.sounds`) with built-in rbxasset:// defaults; each kind is throttled to one play per 60ms.

## 6. Player experience

### 6.1 Text filtering (per-player vs broadcast)

Roblox requires player-visible text from outside sources to pass `TextService:FilterStringAsync`. `OpenUI.Server.new` filters each answer by default: raw model text goes through `Filter.stream` and only finished statements are sent to the client, with their string literals filtered by `Filter.roblox(player)` (`GetNonChatStringForUserAsync`) for that player. Syntax is left byte-identical.

Options:

- Default: per-player audience `"user"`. No setup needed.
- Broadcast (text other players can see, such as a world sign): override `textFilter` with `Filter.roblox(player, nil, "broadcast")`, which uses `GetNonChatStringForBroadcastAsync` and is stricter:

```lua
local Filter = require(ReplicatedStorage.OpenUI.transport.filter)
local server = OpenUI.Server.new({
	relayUrl = relayUrl,
	secret = secret,
	textFilter = function(player)
		return Filter.roblox(player, nil, "broadcast")
	end,
})
```

- `textFilter = false` disables filtering for tests only. Never ship it.
- `Filter.program(text, filterBatch)`, `Filter.stream(filterBatch)`, and `Filter.roblox(player, textService?, audience?)` are the module's public functions. If filtering fails, the server logs `[OpenUI] text filter failed:` and sends no unfiltered text.
- Filtered: ordinary string literal values in props, action arguments, query/mutation values, state values, `@ToAssistant` messages. Not filtered: component names, identifiers, `$state` names, `@Action` names, numbers, punctuation, comments, prose/fences; the first string argument of `Query(...)`/`Mutation(...)`; object keys, member-access field names, string index keys; `@Each` loop variable; `@Filter` field/operator; `@Sort` field/direction; and the URL argument of `@OpenUrl(...)`.

### 6.2 Rate limits and budgets

Relay (Cloudflare Worker, `RateLimiter` Durable Object token bucket, per minute):

- Per player: 6 answers/minute (`PLAYER_PER_MIN`, default 6) keyed by `playerId`.
- Per game server: 60 answers/minute (`SERVER_PER_MIN`, default 60) keyed by `serverId` (`game.JobId`, or `"studio"` in Studio).
- Over limit: HTTP 429 `{"error":"rate_limited","retryAfterMs":<number>}` with a `Retry-After` header.
- Prompt limits: at most 20 messages, each message at most 4000 characters; over returns 413 `prompt too long` or `too many messages`.
- Answers are kept for 15 minutes after creation, then 10 minutes after finishing; expired ids return 404 `{"error":"expired"}`.
- Models are tried in order (`LLM_MODELS`, configured in `relay/wrangler.jsonc` as `hy4-flash,subq-savant-1.4-free,iceman-contributor-free`) with a 20-second timeout to first byte/body data. Fallback happens only before the first text token; once a token is produced, an error is terminal (`<model>: <message>`). All models failing produces `All models failed: ...`.

Roblox server (`OpenUI.Server`):

- Per player questions: 10 per 60 seconds by default (`rateLimit`, `rateWindow`); one active answer per player at a time.
- Shared HTTP budget: 450 requests per 60 seconds across all answers (`budget`, `budgetWindow`); requests wait when the budget is full.
- Delivery: Studio uses SSE (`/stream`) when `HttpService:CreateWebStreamClient` exists; live servers poll `/poll?after=<seq>` every 0.15s (`pollInterval`), backing off to 1s (`backoffInterval`) on 429/5xx. Deltas are batched for 0.1s (`batchInterval`).
- Conversation history per player keeps the last 10 messages (`maxHistory`).
- Actions (when `actions` is passed): 0.25s cooldown and 20 per 10 seconds per player.

Configure these via the options table (`rateLimit`, `rateWindow`, `budget`, `budgetWindow`, `maxHistory`, `pollInterval`, `backoffInterval`, `batchInterval`) and relay vars.

### 6.3 Reduced Motion

When `GuiService.ReducedMotionEnabled` is true:

- Enter animation becomes a 0.12s fade only, with no upward movement; staggered siblings keep their timing cap.
- Button press feedback (`Motion.press`) is disabled; no scale tween plays.
- Metric count-up (`Motion.countUp`) jumps directly to the final formatted value.
- Streaming skeleton blocks hold a steady transparency with no pulse tween.
- `PanelHost` closes instantly instead of sliding out.

`Motion.reduced(host?)` reads the setting. Keyboard/gamepad input never triggers press animation (`Motion.press` ignores those input types).

### 6.4 Gamepad and touch

- `Navigation.detectPlatform(host)` reports `"gamepad"`, `"touch"`, or `"mouse"`, preferring `UserInputService.PreferredInput`, then `GamepadEnabled`, then `TouchEnabled`. `Navigation.watchPlatform(host, callback)` updates on `PreferredInput` / `LastInputTypeChanged`.
- `Navigation.attach(root, opts)` (also used by `PanelHost`) sets up a selection group, `GuiService:Select(root)` on gamepad when nothing inside is selected, a themed selection highlight (`SelectionImageObject`) using the theme's primary fill, and a `UISizeConstraint` raising small touch buttons/TextBoxes to 44×44px.
- Back is bound with `ContextActionService:BindActionAtPriority` at priority 3000 for gamepad `ButtonB` and `Escape`.
- Components receive `ctx.platform = { viewport = Vector2, touch = boolean, gamepad = boolean }` from `Session.new({ platform = ... })` and size touch targets and layouts from it.
- `PanelHost` switches between a right side sheet and a bottom sheet using platform and viewport width (narrower than 700px), watches viewport/platform changes, and keeps the sheet inside safe areas.

## 7. Component reference

All 38 components from `library/brickbloom.spec.json`. Regenerate this table with:

```sh
node tools/docs/components-table.mjs
```

<!-- components:start -->
| Component | Signature | Description |
| --- | --- | --- |
| `Panel` | `Panel(title: string, children: any[], subtitle?: string, icon?: string, tone?: "neutral" \| "primary" \| "success" \| "warning" \| "danger" \| "info" \| "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic")` | Root game window with a title bar, optional icon and subtitle, and scrollable content. |
| `Stack` | `Stack(children: any[], direction?: "row" \| "column")` | Lays out children vertically or horizontally. |
| `Card` | `Card(title: string, children?: any[])` | Titled inset container that groups related game information. |
| `Grid` | `Grid(children: any[], columns?: number)` | Tile grid for shops, inventories and rewards; keep to six tiles or fewer on mobile. |
| `Tabs` | `Tabs(tabs: Tab[])` | Tabbed sections for switching between related game views or categories. |
| `Tab` | `Tab(label: string, children: any[])` | One labelled page inside Tabs. |
| `Divider` | `Divider()` | Thin horizontal divider separating groups of content. |
| `Text` | `Text(text: string, variant?: "body" \| "heading", size?: "sm" \| "md" \| "lg", tone?: "neutral" \| "primary" \| "success" \| "warning" \| "danger" \| "info" \| "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic")` | Short run of body copy with light markdown (**bold**, *italic*, lists). |
| `Title` | `Title(text: string, subtitle?: string)` | Large display heading for the top of a panel or section, with optional subtitle. |
| `Tag` | `Tag(text: string, color?: "gray" \| "green" \| "red", tone?: "neutral" \| "primary" \| "success" \| "warning" \| "danger" \| "info" \| "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic")` | Small bold badge for statuses, tags or rarity; prefer tone over colour. |
| `Callout` | `Callout(text: string, tone?: "neutral" \| "primary" \| "success" \| "warning" \| "danger" \| "info" \| "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic", title?: string)` | Highlighted message box for tips, warnings or important game notices. |
| `Metric` | `Metric(label: string, value: number, tone?: "neutral" \| "primary" \| "success" \| "warning" \| "danger" \| "info" \| "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic")` | Compact labelled number for balances, stats and counters. |
| `ItemTile` | `ItemTile(name: string, price?: number, currency?: "coins" \| "gems" \| "robux", rarity?: "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic", image?: string, icon?: string, action?: ActionExpression, owned?: boolean, stock?: number)` | Shop or inventory item tile with name, price, rarity colour, icon or image, and buy action. |
| `Shop` | `Shop(title: string, items: ItemTile[], balance?: number, currency?: "coins" \| "gems" \| "robux")` | Shop section that wraps ItemTiles with a title, balance and currency; use for anything sold. |
| `Dialogue` | `Dialogue(speaker: string, text: string, choices: Choice[], portrait?: string)` | NPC dialogue box with speaker, spoken line, portrait and reply choices. |
| `Choice` | `Choice(text: string, action: ActionExpression)` | One reply button in a Dialogue; action decides what happens next. |
| `Quest` | `Quest(title: string, description: string, objectives: Objective[], rewards: Reward[], action?: ActionExpression)` | Quest offer or tracker with description, objectives, rewards and an optional accept button. |
| `Objective` | `Objective(text: string, done?: boolean, progress?: number, goal?: number)` | One quest objective with an optional done flag or numeric progress. |
| `Reward` | `Reward(icon: string, amount: number, label?: string)` | One quest reward shown as icon plus amount and optional label. |
| `StatBar` | `StatBar(label: string, value: number, max: number, tone?: "neutral" \| "primary" \| "success" \| "warning" \| "danger" \| "info" \| "common" \| "uncommon" \| "rare" \| "epic" \| "legendary" \| "mythic", icon?: string)` | Labelled horizontal stat bar showing value out of max. |
| `Leaderboard` | `Leaderboard(rows: {rank: number, name: string, score: number, icon?: string}[], title?: string)` | Ranked player leaderboard list. |
| `Confirm` | `Confirm(title: string, text: string, confirm: ActionExpression, cancel?: ActionExpression)` | Confirmation dialog with confirm and optional cancel actions. |
| `Countdown` | `Countdown(seconds: number, label?: string)` | Live countdown timer for events, sales or cooldowns. |
| `Button` | `Button(label: string, action?: ActionExpression, variant?: "primary" \| "secondary" \| "ghost" \| "danger", share?: @CopyToClipboard \| @OpenUrl)` | Tall pressable button; primary for main actions, ghost/secondary for minor, danger for destructive actions. |
| `Buttons` | `Buttons(buttons: Button[])` | Horizontal row of buttons for quick actions or choices. |
| `Form` | `Form(name: string, children: any[], submit?: ActionExpression)` | Groups inputs and submit button under a form name; field values travel with actions. |
| `Input` | `Input(name: string, placeholder?: string, value?: $binding<string>, rules?: {})` | Single-line text field; bind value to a $variable for two-way binding or use inside Form. |
| `Select` | `Select(name: string, items: SelectItem[], value?: $binding<string>)` | Dropdown picker with SelectItem options; bind value to a $variable for two-way binding. |
| `SelectItem` | `SelectItem(value: string, label: string)` | One option in a Select: machine value plus shown label. |
| `Toggle` | `Toggle(name: string, label: string, value?: $binding<boolean>)` | Labelled on/off toggle switch; bind value to a $variable for two-way binding. |
| `Slider` | `Slider(name: string, min: number, max: number, step?: number, value?: $binding<number>)` | Labelled slider for choosing a number in a range; bind value to a $variable. |
| `Stepper` | `Stepper(name: string, min: number, max: number, value?: $binding<number>)` | Minus/plus number stepper for small integer choices; bind value to a $variable. |
| `Table` | `Table(columns: Col[], rows?: object[])` | Table of columns, optionally filled from row objects via Col keys. |
| `Col` | `Col(label: string, data?: any[], key?: string)` | One table column: header label, inline cell data, or a row key. |
| `BarChart` | `BarChart(labels: string[], series: Series[], title?: string)` | Vertical bar chart for comparing values across categories. |
| `LineChart` | `LineChart(labels: string[], series: Series[], title?: string)` | Line chart for showing trends over time or categories. |
| `Series` | `Series(name: string, values: number[])` | One named data series for BarChart or LineChart. |
| `Progress` | `Progress(value: number, max: number, label?: string)` | Progress bar with value, max and optional label. |
<!-- components:end -->

## 8. Troubleshooting

| Problem | Exact error text from code | Fix |
| --- | --- | --- |
| HTTP requests disabled | `relay request failed: <HttpService error>` (from `Server._postAnswer`); with HTTP off, Roblox's error text is `Http requests are not enabled. Enable via game settings` | Enable **Game Settings → Security → Allow HTTP Requests**, or set `HttpService.HttpEnabled = true` for Studio. Check `HttpService:RequestAsync` works before asking. |
| Relay secret missing or wrong | `Server.new requires secret (string or HttpService:GetSecret)`; or `relay POST failed: HTTP 401 {"error":"unauthorized"}`; demo warning: `[Blacksmith] Missing relay config. Set HttpService secrets brickbloom_relay_url and brickbloom_relay_secret, or ServerStorage attributes with the same names.` | Set `brickbloom_relay_secret` (and `brickbloom_relay_url` as a string/attribute) to the same values as the relay's `RELAY_SECRET` and URL. For local Studio, start `pnpm dev` and use `ServerStorage` attributes if `GetSecret` is unavailable. |
| Rate limited or busy | `question rate limit exceeded`; `player already has an active answer`; `relay POST failed: HTTP 429 {"error":"rate_limited","retryAfterMs":<n>}`; action result `Too fast — please wait a moment` | Wait for the active answer to finish; wait out the 60s window or raise `PLAYER_PER_MIN` / `SERVER_PER_MIN` and `rateLimit` / `rateWindow` intentionally. Relay 429 includes `Retry-After`; the server backs off 1s on 429/5xx and waits on its 450 requests/minute budget. |
| Model fallback / slow or failed answer | `All models failed: <model>: <message>; ...`; mid-stream `<model>: <message>`; `timeout after 20s waiting for first byte`; `LLM_API_KEY is not configured`; client log `[OpenUI] answer failed: <error>` | Check `LLM_API_KEY` (`wrangler secret put LLM_API_KEY` for deploy, `relay/.dev.vars` locally). `relay/wrangler.jsonc` sets `LLM_MODELS` to `hy4-flash,subq-savant-1.4-free,iceman-contributor-free`, matching the code default. The relay moves to the next model only before the first token; once a model streams text, a later error is terminal as `<model>: <message>`. Check relay logs for which model failed. |
| Action rejected | Player messages: `Invalid action` (`bad_params`), `Unknown action` (`unknown_action`), `Too fast — please wait a moment` (`rate_limited`), `Something went wrong` (handler threw). Logs: `[OpenUI] rejected action <name> <code>`, `[OpenUI] ignored unknown action: <name>`, `[OpenUI] action handler failed` | Pass `actions` to `Server.new` (otherwise validation and `actionResult` are off), make the action name match the JSON declaration, match param types (`string`/`number`/`boolean`), keep strings <=200 chars and numbers within +/-1e9. Make sure the client library also declares the action via `Components.create({ actions = declarations })`; otherwise `@Buy(...)` does not parse to a custom action. Remember the bundled `Session` has no `actionResult` method; forward results through your own remote or define it on a session wrapper. |
| Text shows `###` | Literal `###` placeholder in `filter.luau`; server log on filter throw: `[OpenUI] text filter failed: <error>` | TextService filtering failed (API error) or a custom `textFilter` returned the wrong number/non-string values, so Brickbloom replaces literals with `###` and never sends unfiltered text. Check `Filter.roblox(player)` works in Studio (not just tests), use the right audience (`"user"` for the player, `"broadcast"` for world-visible UI), and never set `textFilter = false` in production. |

