--!strict
-- Theme presets, deep-merging and deriving a theme from an existing game GUI.

export type Tone = {
	fill: Color3,
	text: Color3,
	stroke: Color3,
	glow: Color3?,
}

export type Theme = {
	name: string,
	font: { display: Font, heading: Font, body: Font, mono: Font },
	text: { xs: number, sm: number, md: number, lg: number, xl: number, xxl: number },
	space: { xs: number, sm: number, md: number, lg: number, xl: number },
	radius: { sm: number, md: number, lg: number, pill: number },
	stroke: { thin: number, thick: number },
	color: {
		backdrop: Color3, -- dim layer behind modal panels
		surface: Color3,
		surfaceAlt: Color3,
		surfaceSunken: Color3,
		border: Color3,
		shadow: Color3,
		text: Color3,
		textMuted: Color3,
		textOnAccent: Color3,
	},
	gradient: { surface: ColorSequence?, button: ColorSequence? }, -- vertical sheen, optional
	tone: { [string]: Tone }, -- neutral, primary, success, warning, danger, info,
	-- common, uncommon, rare, epic, legendary, mythic, coins, gems
	motion: { fast: TweenInfo, base: TweenInfo, pop: TweenInfo },
	sound: { click: string?, open: string?, success: string?, error: string? }, -- asset ids
	panelImage: { image: string, sliceCenter: Rect }?, -- optional 9-slice frame art
}

local Contrast = require("@self/contrast")

local Themes = {}

local function deepClone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out: { [any]: any } = {}
	for key, item in value do
		out[key] = deepClone(item)
	end
	return out
end

local function deepMerge(base: any, overrides: any): any
	if type(overrides) ~= "table" then
		return deepClone(overrides)
	end
	local out: { [any]: any } = {}
	if type(base) == "table" then
		for key, item in base do
			out[key] = deepClone(item)
		end
	end
	for key, item in overrides do
		if item ~= nil then
			if type(item) == "table" and type(out[key]) == "table" then
				out[key] = deepMerge(out[key], item)
			else
				out[key] = deepClone(item)
			end
		end
	end
	return out
end

-- Deep-merge `overrides` into a base theme. Returns a new table; neither input is mutated.
function Themes.make(base: Theme, overrides: { [string]: any }?): Theme
	return deepMerge(base, if overrides ~= nil then overrides else {}) :: Theme
end

-- `@self` resolves inside this folder in both Roblox and Lune.
local clean: Theme = require("@self/clean") :: any
local fantasy: Theme = require("@self/fantasy") :: any
local scifi: Theme = require("@self/scifi") :: any
local cartoon: Theme = require("@self/cartoon") :: any

Themes.clean = clean
Themes.fantasy = fantasy
Themes.scifi = scifi
Themes.cartoon = cartoon

-- Loads a theme's fonts before the first answer renders. Labels laid out before
-- their font arrives are measured with a fallback font and keep that size, so
-- auto-sized badges and prices clip ("COMMO"). Yields; call it in task.spawn at
-- startup and after switching themes. Returns how many font faces loaded.
function Themes.preloadFonts(theme: Theme, textService: any?): number
	local service = textService
	if service == nil then
		local ok, found = pcall(function()
			return (game :: any):GetService("TextService")
		end)
		if not ok then
			return 0
		end
		service = found
	end
	local seen: { [string]: boolean } = {}
	local loaded = 0
	for _, face in (theme :: any).font or {} do
		local key = tostring(face)
		if not seen[key] then
			seen[key] = true
			local ok = pcall(function()
				local params = Instance.new("GetTextBoundsParams")
				-- Emoji come from a separate fallback font; measure a few so it loads too.
				params.Text = "Aa0 🪙💎⭐⚔️"
				params.Size = 16
				params.Font = face
				params.Width = 1000
				service:GetTextBoundsAsync(params)
			end)
			if ok then
				loaded += 1
			end
		end
	end
	return loaded
end

--------------------------------------------------------------------------------
-- Deriving a theme from an existing game GUI
--------------------------------------------------------------------------------

local function read(inst: any, prop: string): any
	local ok, value = pcall(function()
		return inst[prop]
	end)
	if ok then
		return value
	end
	return nil
end

local function isA(inst: any, className: string): boolean
	local ok, result = pcall(function()
		return inst:IsA(className)
	end)
	if ok and result == true then
		return true
	end
	local okName, name = pcall(function()
		return inst.ClassName
	end)
	return okName and name == className
end

local function fontKey(font: any): string?
	if font == nil then
		return nil
	end
	local ok, family = pcall(function()
		return font.Family
	end)
	if not ok or family == nil then
		return nil
	end
	local okWeight, weight = pcall(function()
		return font.Weight
	end)
	local okStyle, style = pcall(function()
		return font.Style
	end)
	return tostring(family)
		.. "|"
		.. tostring(if okWeight then weight else nil)
		.. "|"
		.. tostring(if okStyle then style else nil)
end

local function colorKey(color: any): string?
	if color == nil then
		return nil
	end
	local okR, r = pcall(function()
		return color.R
	end)
	local okG, g = pcall(function()
		return color.G
	end)
	local okB, b = pcall(function()
		return color.B
	end)
	if not (okR and okG and okB) or type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
		return nil
	end
	return string.format(
		"%d,%d,%d",
		math.floor(r * 255 + 0.5),
		math.floor(g * 255 + 0.5),
		math.floor(b * 255 + 0.5)
	)
end

local function radiusPixels(udim: any): number?
	if type(udim) == "number" then
		return udim
	end
	local okOffset, offset = pcall(function()
		return udim.Offset
	end)
	local okScale, scale = pcall(function()
		return udim.Scale
	end)
	if not okOffset and not okScale then
		return nil
	end
	local off = if okOffset and type(offset) == "number" then offset else 0
	local sc = if okScale and type(scale) == "number" then scale else 0
	local px = off + sc * 100
	if px ~= px or px == math.huge or px == -math.huge then
		return nil
	end
	return px
end

local function bump(counts: { [string]: { count: number, value: any } }, key: string, value: any)
	local entry = counts[key]
	if entry then
		entry.count += 1
	else
		counts[key] = { count = 1, value = value }
	end
end

local function pick(counts: { [string]: { count: number, value: any } }): any
	local keys: { string } = {}
	for key in counts do
		table.insert(keys, key)
	end
	table.sort(keys)
	local bestKey: string? = nil
	local bestCount = -1
	for _, key in keys do
		local entry = counts[key]
		if entry.count > bestCount then
			bestCount = entry.count
			bestKey = key
		end
	end
	return if bestKey ~= nil then counts[bestKey].value else nil
end

local function mix(a: Color3, b: Color3, t: number): Color3
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

local function shade(color: Color3, amount: number): Color3
	local target = if amount >= 0 then Color3.new(1, 1, 1) else Color3.new(0, 0, 0)
	return mix(color, target, math.min(math.abs(amount), 1))
end

local function isDark(color: Color3): boolean
	local luminance = 0.2126 * color.R + 0.7152 * color.G + 0.0722 * color.B
	return luminance < 0.45
end

local function makeFont(family: any, weight: any, style: any): Font?
	local ok, font = pcall(function()
		return Font.new(tostring(family), weight, if style ~= nil then style else Enum.FontStyle.Normal)
	end)
	if ok then
		return font
	end
	return nil
end

-- Derive a theme from an existing ScreenGui. The most common FontFace, BackgroundColor3,
-- TextColor3 and UICorner radius win; anything missing falls back to `clean`.
function Themes.fromGui(screenGui: Instance): Theme
	local fontCounts: { [string]: { count: number, value: any } } = {}
	local legacyFontCounts: { [string]: { count: number, value: any } } = {}
	local backgroundCounts: { [string]: { count: number, value: any } } = {}
	local textCounts: { [string]: { count: number, value: any } } = {}
	local radiusCounts: { [string]: { count: number, value: any } } = {}

	local list: { any } = { screenGui }
	local okDesc, descendants = pcall(function()
		return screenGui:GetDescendants()
	end)
	if okDesc and type(descendants) == "table" then
		for _, item in descendants do
			table.insert(list, item)
		end
	end

	for _, item in list do
		local fontFace = read(item, "FontFace")
		local key = fontKey(fontFace)
		if key ~= nil then
			bump(fontCounts, key, fontFace)
		elseif fontFace == nil then
			local legacy = read(item, "Font")
			if legacy ~= nil and type(legacy) ~= "string" then
				bump(legacyFontCounts, tostring(legacy), legacy)
			end
		end

		local background = read(item, "BackgroundColor3")
		local backgroundKey = colorKey(background)
		if backgroundKey ~= nil then
			local transparency = read(item, "BackgroundTransparency")
			local hidden = type(transparency) == "number" and transparency >= 0.95
			if not hidden then
				bump(backgroundCounts, backgroundKey, background)
			end
		end

		local textColor = read(item, "TextColor3")
		local textKey = colorKey(textColor)
		if textKey ~= nil then
			local text = read(item, "Text")
			local empty = type(text) == "string" and text == ""
			local transparency = read(item, "TextTransparency")
			local hidden = type(transparency) == "number" and transparency >= 0.95
			if not empty and not hidden then
				bump(textCounts, textKey, textColor)
			end
		end

		if isA(item, "UICorner") then
			local pixels = radiusPixels(read(item, "CornerRadius"))
			if pixels ~= nil then
				local rounded = math.floor(pixels + 0.5)
				bump(radiusCounts, tostring(rounded), rounded)
			end
		end
	end

	local overrides: { [string]: any } = { name = "custom" }

	local commonFont = pick(fontCounts)
	if commonFont == nil then
		local legacy = pick(legacyFontCounts)
		if legacy ~= nil then
			local okFont, converted = pcall(function()
				return Font.fromEnum(legacy)
			end)
			if okFont then
				commonFont = converted
			end
		end
	end
	if commonFont ~= nil then
		local okFamily, family = pcall(function()
			return commonFont.Family
		end)
		local okStyle, style = pcall(function()
			return commonFont.Style
		end)
		local body = commonFont
		local heading = commonFont
		local display = commonFont
		if okFamily and family ~= nil then
			heading = makeFont(family, Enum.FontWeight.Bold, if okStyle then style else nil) or commonFont
			display = makeFont(family, Enum.FontWeight.Heavy, if okStyle then style else nil) or heading
		end
		overrides.font = {
			body = body,
			heading = heading,
			display = display,
			mono = clean.font.mono,
		}
	end

	local commonBackground = pick(backgroundCounts)
	if commonBackground ~= nil then
		local dark = isDark(commonBackground)
		local alt = mix(
			commonBackground,
			if dark then Color3.new(1, 1, 1) else Color3.new(0, 0, 0),
			if dark then 0.08 else 0.06
		)
		overrides.color = {
			surface = commonBackground,
			surfaceAlt = alt,
			surfaceSunken = shade(commonBackground, -0.12),
			border = shade(commonBackground, -0.35),
			shadow = shade(commonBackground, -0.65),
		}
	end

	local commonText = pick(textCounts)
	if commonText ~= nil then
		overrides.color = overrides.color or {}
		overrides.color.text = commonText
		local surface = if commonBackground ~= nil then commonBackground else clean.color.surface
		overrides.color.textMuted = mix(commonText, surface, 0.3)
	end

	local commonRadius = pick(radiusCounts)
	if type(commonRadius) == "number" then
		local md = math.max(0, math.floor(commonRadius + 0.5))
		overrides.radius = {
			sm = math.max(0, math.floor(md * 0.5 + 0.5)),
			md = md,
			lg = math.max(md, math.floor(md * 1.35 + 0.5)),
			pill = 999,
		}
	end

	local theme = Themes.make(clean, overrides)
	-- A game's GUI can be low contrast (or mix our text with its surfaces). Nudge text toward
	-- white or black, keeping its hue, until it reads on every surface answers use.
	local color = theme.color :: any
	for _, background in { color.surfaceAlt, color.surfaceSunken, color.surface } do
		color.text = Contrast.ensure(color.text, background, 4.5)
	end
	for _, background in { color.surfaceAlt, color.surface } do
		color.textMuted = Contrast.ensure(color.textMuted, background, 4.5)
	end
	return theme
end

return Themes
