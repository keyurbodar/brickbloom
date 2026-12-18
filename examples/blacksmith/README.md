# Brickbloom Blacksmith demo

A small Roblox place that shows Brickbloom rendering AI-written OpenUI Lang as native Roblox UI.

- Walk up to **Brom the Blacksmith** and trigger his ProximityPrompt (`E` on keyboard, tap on mobile).
- A themed ask box appears at the bottom of the screen. Ask about swords, shields, or quests.
- The latest answer streams into a centered, phone-friendly panel; the same UI is mirrored live on
  the wooden **sign** in the world (a server-rendered `SurfaceGui`, so everyone sees it). The sign
  text is filtered for broadcast with `Filter.roblox(player, nil, "broadcast")` on the server before
  it is rendered.
- `Buy`, `Equip`, `AcceptQuest`, `Craft`, `Teleport`, and `Trade` actions are declared from
  `shared/Actions.luau` (identical to `library/games/blacksmith.actions.json`) and handled on the
  server. `Buy` charges the server's own catalog price (never a client-supplied price), deducts
  `Coins`, and puts `Tool`s in your backpack. `Craft`, `Teleport`, and `Trade` reply `Coming soon`
  in this demo.
- Press **T** (or the 🎨 button) to cycle themes live: clean → fantasy → scifi → cartoon.
- Press **Esc**, gamepad **B**, or the ✕ button to close the panel and ask box.

Everything in the scene (forge, anvil, NPC, nameplate, wooden sign) is built from plain parts in
`server/World.server.luau`, so the place needs no uploaded assets.

On every question the server sends the relay a `game` payload: the game name, the declared action
signatures, an `Assets` catalog built from the demo's items, and per-player context (level, coins,
active quest, equipped item).

## Requirements

- [Rojo](https://rojo.space/) 7.x (`~/.rokit/bin/rojo` in this repo) and the Rojo Studio plugin.
- Roblox Studio.
- The Brickbloom relay running somewhere Studio can reach:
  - Local: `cd relay && pnpm install`, create `relay/.dev.vars` with `RELAY_SECRET` and
    `LLM_API_KEY`, then `pnpm dev` (listens on `http://127.0.0.1:8787`).
  - Or a deployed relay URL.

## Run it in Studio

1. Serve the place to Studio:

   ```sh
   ~/.rokit/bin/rojo serve demo.project.json
   ```

2. In Roblox Studio, open a new Baseplate place (or any empty place), open the Rojo plugin, and
   connect to `localhost:34872` to sync the demo project.

3. Configure the two secrets `brickbloom_relay_url` and `brickbloom_relay_secret`. The server reads
   them from `HttpService:GetSecret(...)`. For live/published places, store them as experience
   secrets named exactly `brickbloom_relay_url` and `brickbloom_relay_secret`.

   For local Studio testing, `Main.server.luau` falls back to `ServerStorage` attributes with the
   same names. In Studio's Explorer, select `ServerStorage` → **Properties** → **Attributes**, add:

   | Attribute | Type | Example value |
   | --- | --- | --- |
   | `brickbloom_relay_url` | String | `http://127.0.0.1:8787` |
   | `brickbloom_relay_secret` | String | the same `RELAY_SECRET` as `relay/.dev.vars` |

   You can also run this in the Studio command bar before pressing Play:

   ```lua
   local ss = game:GetService("ServerStorage")
   ss:SetAttribute("brickbloom_relay_url", "http://127.0.0.1:8787")
   ss:SetAttribute("brickbloom_relay_secret", "your-relay-secret")
   ```

   Note: `HttpService.HttpEnabled` is already set in `demo.project.json`, and Studio may require you
   to enable **Game Settings → Security → Allow HTTP Requests** for a new place.

4. Press **Play** (F5). You spawn on the plaza facing the forge. Walk up to Brom behind the anvil.

## What to type for the demo

Start with 250 coins. Try one of these in the ask box:

- `Show me the swords and shields you have for sale.`
- `What can I buy for under 100 coins?`
- `I want to buy the Iron Sword.` → click **Buy** on the shop tile/button.
- `Equip my Iron Sword.`
- `What quests do you have for me?` → click **Accept** on the quest.

Buying resolves the item id against the server catalog (`iron_sword` 50, `steel_sword` 120,
`emberblade` 200, `oak_shield` 45, `iron_bulwark` 95, `aegis_of_dawn` 180), charges that catalog
price, deducts coins, and adds a Tool named after the item to your Backpack. A toast confirms
success or the exact failure reason (for example, unknown item or not enough coins).

While an answer is on screen, press **T** or click the 🎨 button at the top-left of the panel to
watch the same answer re-render in clean, fantasy, scifi, and cartoon themes. The world sign follows
the latest answer and theme live.

## Checks

From the repo root:

```sh
~/.rokit/bin/rojo build demo.project.json -o build/demo.rbxl
~/.rokit/bin/lune run tests/run transport
~/.rokit/bin/lune run tests/run demo
```
