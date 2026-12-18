# Components, themes and the look

Brickbloom draws a model's OpenUI Lang answer as native Roblox UI. The library is game UI, not a
web page in a frame: chunky panels, bold display type, rarity colours, satisfying presses, and a
theme that makes it match the game it runs in.

## Design rules (apply to every component)

1. **The model picks meaning, the theme picks looks.** Props are semantic (`tone = "legendary"`,
   `variant = "primary"`, `size = "lg"`). A component never takes a colour, font or pixel size from
   the model. Every colour, font, size, radius and sound comes from `ctx.theme`.
2. **Game, not web.** No thin grey borders, no 14px body text, no tiny pills, no flat white cards.
   Panels have a 2px darker stroke, 12–16px corners, a subtle vertical gradient and a soft drop
   shadow (an offset dark frame behind). Headings use the theme's display font. Buttons are tall
   (min 44px, 48px on touch), bold, press down (scale 0.96 over 0.08s) and click.
3. **Mobile first.** Most players are on phones. Size by `ctx.platform.viewport` (a Vector2); keep
   tap targets ≥ 44px; nothing may overflow a 390×844 screen; long content scrolls inside the
   panel (`ScrollingFrame` with `AutomaticCanvasSize`).
4. **Streaming without jumps.** Elements appear as text arrives. Each new element pops in once
   (`Enter` tween: transparency 1 → final and a small upward offset, 0.18s Quad Out). Updates to an
   existing element never re-animate. Interactive elements are disabled (dimmed, no input) while
   `ctx.isStreaming` is true.
5. **Readable on any background.** Text on panels uses `theme.color.text`; text over images or
   colour uses a stroke (`TextStrokeTransparency 0.6`). Body ≥ 16px, labels ≥ 14px.
6. **Layout with Roblox layouts only.** `UIListLayout`, `UIGridLayout`, `UIPadding`,
   `AutomaticSize`, `UISizeConstraint`, `UIFlexItem`. No manual absolute positioning.
7. **Icons are emoji or short glyphs** (`⚔️ 🛡️ 🪙 💎 ⭐ ❤️ ⚡ 🔒 ✔ ✖`), sized by the theme, so no
   asset uploads are needed. Images take `rbxassetid://` ids; anything else shows a tinted
   placeholder tile with the item's initial.

## Theme (`src/OpenUI/themes/`)

A theme is a plain table. `Themes.make(base, overrides)` deep-merges overrides into a preset.

```lua
export type Tone = { fill: Color3, text: Color3, stroke: Color3, glow: Color3? }
export type Theme = {
	name: string,
	font: { display: Font, heading: Font, body: Font, mono: Font },
	text: { xs: number, sm: number, md: number, lg: number, xl: number, xxl: number },
	space: { xs: number, sm: number, md: number, lg: number, xl: number },
	radius: { sm: number, md: number, lg: number, pill: number },
	stroke: { thin: number, thick: number },
	color: {
		backdrop: Color3, -- dim layer behind modal panels
		surface: Color3, surfaceAlt: Color3, surfaceSunken: Color3,
		border: Color3, shadow: Color3,
		text: Color3, textMuted: Color3, textOnAccent: Color3,
	},
	gradient: { surface: ColorSequence?, button: ColorSequence? }, -- vertical sheen, optional
	tone: { [string]: Tone }, -- neutral, primary, success, warning, danger, info,
	                          -- common, uncommon, rare, epic, legendary, mythic, coins, gems
	motion: { fast: TweenInfo, base: TweenInfo, pop: TweenInfo },
	sound: { click: string?, open: string?, success: string?, error: string? }, -- asset ids
	panelImage: { image: string, sliceCenter: Rect }?, -- optional 9-slice frame art
}
```

Presets: `Themes.clean` (neutral, modern), `Themes.fantasy` (parchment and gold, serif display),
`Themes.scifi` (dark glass, cyan accents, mono labels), `Themes.cartoon` (bright, thick outlines,
rounded display font). `Themes.fromGui(screenGui)` derives a theme from a game's existing UI
(most common fonts, colours, corner radius).

## Shared building blocks (`src/OpenUI/components/primitives.luau`)

Components compose these instead of styling raw instances:

```lua
P.panel(theme, props, children)        -- Frame: surface fill, stroke, corner, gradient, shadow, padding
P.stack(theme, { direction, gap, align, wrap }, children) -- transparent Frame + UIListLayout
P.text(theme, { text, size, weight, color, role = "body"|"heading"|"display"|"mono", rich, align })
P.button(theme, ctx, { label, icon, variant = "primary"|"secondary"|"ghost"|"danger", size, disabled, onPress })
P.badge(theme, { text, tone })         -- chunky pill with tone fill and stroke
P.icon(theme, { glyph, size })
P.divider(theme)
P.shadow(theme)                        -- drop shadow frame to put behind a panel
P.enter(theme)                         -- the standard Enter tween props
```

## Component contract

A library component is `Library.defineComponent({ name, description, props, component })` where
`component = function(props, ctx): VNode?` returns a host vnode tree built with `V.h` (see
`src/OpenUI/render/vnode.luau`). `props` are evaluated values. `ctx` (built in
`src/OpenUI/render/session.luau`):

| Field | What it is |
|---|---|
| `ctx.theme` | the Theme |
| `ctx.platform` | `{ viewport: Vector2, touch: boolean, gamepad: boolean }` |
| `ctx.isStreaming` | the answer is still arriving: disable interaction |
| `ctx.render(child, scope?)` | vnode for a prop holding an element, nil otherwise |
| `ctx.renderList(list, scope?)` | vnodes for every element in a list prop |
| `ctx.state(name, initial)` | `value, set` local UI state (open, page, hover) |
| `ctx.field(name, binding)` | `{ value, setValue, isReactive }` for bound inputs |
| `ctx.trigger(label, action?)` | fire an action as a click would |
| `ctx.formName` | the enclosing Form's name, if any |

## The library (`src/OpenUI/components/`)

Root: `Panel`. Conformance names keep the spec's test-library signatures so the official
interaction fixtures also run through the Roblox renderer.

| Group | Components |
|---|---|
| Layout | `Panel(title, children, subtitle?, icon?, tone?)`, `Stack(children, direction?)`, `Card(title, children)`, `Grid(children, columns?)`, `Tabs(tabs)` + `Tab(label, children)`, `Divider()` |
| Text | `Text(text, size?, tone?)` (light markdown: **bold**, *italic*, lists), `Title(text, subtitle?)`, `Tag(text, tone?)`, `Callout(text, tone?, title?)`, `Metric(label, value, tone?)` |
| Game | `ItemTile(name, price?, currency?, rarity?, image?, icon?, action?, owned?, stock?)`, `Shop(title, items, balance?, currency?)`, `Dialogue(speaker, text, choices, portrait?)` + `Choice(text, action)`, `Quest(title, description, objectives, rewards, action?)` + `Objective(text, done?, progress?, goal?)` + `Reward(icon, amount, label?)`, `StatBar(label, value, max, tone?, icon?)`, `Leaderboard(rows, title?)`, `Confirm(title, text, confirm, cancel?)`, `Countdown(seconds, label?)` |
| Input | `Button(label, action?, variant?)`, `Buttons(buttons)`, `Form(name, children, submit?)`, `Input(name, placeholder?, value?)`, `Select(name, items, value?)` + `SelectItem(label, value)`, `Toggle(name, label, value?)`, `Slider(name, min, max, step?, value?)`, `Stepper(name, min, max, value?)` |
| Data | `Table(columns, rows)` + `Col(label, key?)`, `BarChart(labels, series, title?)`, `LineChart(labels, series, title?)`, `Series(name, values)`, `Progress(value, max, label?)` |
