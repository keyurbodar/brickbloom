# Live engine geometry screenshots

PNG screenshots of the OpenUI example answers whose layout (`AbsolutePosition`,
`AbsoluteSize`, `TextBounds`, decorators, wrapping) comes from the **real Roblox
engine** via Open Cloud Luau Execution on the published place, not from the Lune
mock / browser preview.

## Pipeline

1. **`geometry.mjs` + `geometry.luau`** — embeds a batch of jobs (example source
   text as long-bracket strings, theme, device) into `geometry.luau`, runs it with
   `tools/opencloud/exec.mjs` (`executeScript`), and writes one JSON per job to
   `build/live-geometry/<theme>/<device>/<example>.json`.
   - The script renders each answer through a real `OpenUI.Session` into a
     SurfaceGui holder frame on a headless Part (same setup as
     `tools/live/probe.luau`).
   - Geometry JSON is emitted as compact chunked log lines (`GEOM1|...`) because
     the Luau Execution task result payload is truncated around 16 KiB; the driver
     reassembles the chunks and splits a batch automatically if any are missing.
   - Devices: `desktop` = 1280×720 canvas, contentWidth 420; `phone` = 844×390
     canvas, contentWidth 360 (touch).
   - `PanelHost` is not used for these captures: in the headless Luau Execution
     server `Players.LocalPlayer` is nil and `Players:GetPlayers()` is empty, so
     `OpenUI.PanelHost.new` fails with
     `[PanelHost] PlayerGui not found; pass host.PlayerGui or host.Players`.
     The template captures this diagnostic (`diag`) and falls back to the bare
     holder frame like `probe.luau`.

2. **`geometry-render.mjs`** — reads the JSON files, builds standalone HTML where
   every node is absolutely positioned from its engine coordinates/size (nested
   offsets are engine absolute positions minus the parent's; clipping comes from
   `ClipsDescendants`), screenshots each example with headless Chromium to
   `build/live-geometry/<theme>/<device>/<example>.png`, and assembles one
   labeled contact sheet per theme/device at
   `build/live-geometry/sheets/<theme>-<device>.png`.
   - Text uses the engine `TextSize`/`FontFace`/alignment and the preview webfont
     mapping from `tools/preview/lib/convert.mjs`. Headless Luau Execution lays
     text out with fallback (Source Sans 3) metrics, so the renderer applies a
     horizontal scale based on `tools/snapshot/font-metrics.json` to keep wrapped
     text inside its engine box.
   - `rbxassetid` images cannot load in the browser, so they render as neutral
     placeholder boxes labeled with the asset id.
   - Skips JSON files that contain an engine `error` (reported in output).

## Usage

Run the full matrix (15 examples × 4 themes × 2 devices = 120 jobs, 8 batches),
then render PNGs and contact sheets:

```sh
node tools/live/geometry.mjs
node tools/live/geometry-render.mjs
```

Filter or pass a place version:

```sh
node tools/live/geometry.mjs --only 01-blacksmith-shop --theme fantasy --device desktop
node tools/live/geometry.mjs --theme clean --device phone --version 7
node tools/live/geometry.mjs --batch 10
node tools/live/geometry-render.mjs --only dialogue --theme fantasy --device desktop
```

Flags:

- `geometry.mjs`: `--only <example-substring>`, `--theme fantasy|scifi|cartoon|clean`,
  `--device desktop|phone`, `--version N`, `--batch N` (default 15), `--out <dir>`
  (default `build/live-geometry`).
- `geometry-render.mjs`: `--only <example-substring>`,
  `--theme fantasy|scifi|cartoon|clean`, `--device desktop|phone`, `--in <dir>`
  (default `build/live-geometry`); accepts and ignores `--version`.

## Outputs

```
build/live-geometry/<theme>/<device>/<example>.json   engine geometry
build/live-geometry/<theme>/<device>/<example>.png    screenshot
build/live-geometry/sheets/<theme>-<device>.png       labeled contact sheet
```

Credentials are read by `tools/opencloud/config.mjs` from the environment or
`~/.config/openui-roblox/secrets.env`; nothing secret is printed.

## Known issue

`15-shop-tabs` on desktop stalls the geometry task until Open Cloud's 5-minute
limit, even with the per-job watchdog. The same answer renders fine in the
engine with fonts preloaded (`Session` finishes in under 0.3 s), so the stall
is in this tool's capture path, not in OpenUI. Phone captures work.
