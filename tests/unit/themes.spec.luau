--!nonstrict
--!nolint DeprecatedApi
-- Theme presets, contrast, deep-merge, fromGui and primitive vnode trees.

local T = require("../t")

-- Use the shared Roblox mock if it is available; otherwise install Lune's datatypes.
local okMock, mock = pcall(require, "../mock/roblox")
local rb = require("@lune/roblox")
local source = if okMock and type(mock) == "table" then mock else rb
local globalEnv = getfenv(0) or getfenv()
local function install(name: string, value: any)
	if value == nil then
		return
	end
	local current = globalEnv[name]
	if current == nil then
		rawset(globalEnv, name, value)
	end
end
install("Color3", source.Color3 or rb.Color3)
install("Font", source.Font or rb.Font)
install("Enum", source.Enum or rb.Enum)
install("UDim2", source.UDim2 or rb.UDim2)
install("UDim", source.UDim or rb.UDim)
install("Vector2", source.Vector2 or rb.Vector2)
install("ColorSequence", source.ColorSequence or rb.ColorSequence)
install("ColorSequenceKeypoint", source.ColorSequenceKeypoint or rb.ColorSequenceKeypoint)
install("Rect", source.Rect or rb.Rect)
install("TweenInfo", source.TweenInfo or {
	new = function(time: number, easingStyle: any, easingDirection: any)
		return { Time = time, EasingStyle = easingStyle, EasingDirection = easingDirection }
	end,
})

local Themes = require("../../src/OpenUI/themes")
local P = require("../../src/OpenUI/components/primitives")

local PRESETS = { "clean", "fantasy", "scifi", "cartoon" }
local TONES = {
	"neutral",
	"primary",
	"success",
	"warning",
	"danger",
	"info",
	"common",
	"uncommon",
	"rare",
	"epic",
	"legendary",
	"mythic",
	"coins",
	"gems",
}

local function channel(value: number): number
	if value <= 0.04045 then
		return value / 12.92
	end
	return ((value + 0.055) / 1.055) ^ 2.4
end

local function luminance(color: Color3): number
	return 0.2126 * channel(color.R) + 0.7152 * channel(color.G) + 0.0722 * channel(color.B)
end

local function contrast(a: Color3, b: Color3): number
	local la, lb = luminance(a), luminance(b)
	local lighter = math.max(la, lb)
	local darker = math.min(la, lb)
	return (lighter + 0.05) / (darker + 0.05)
end

local function find(node: any, class: string, name: string?): any
	if node == nil then
		return nil
	end
	if node.kind == "host" and node.class == class and (name == nil or node.props.Name == name) then
		return node
	end
	for _, child in node.children or {} do
		local found = find(child, class, name)
		if found ~= nil then
			return found
		end
	end
	return nil
end

local function all(node: any, class: string, out: { any }): { any }
	out = out or {}
	if node == nil then
		return out
	end
	if node.kind == "host" and node.class == class then
		table.insert(out, node)
	end
	for _, child in node.children or {} do
		all(child, class, out)
	end
	return out
end

local function expectColor3(value: any, label: string)
	T.ok(type(value) == "userdata" or type(value) == "table", label .. " is a Color3")
	T.ok(value ~= nil and value.R ~= nil and value.G ~= nil and value.B ~= nil, label .. " has RGB")
end

local function fakeGui(descendants: { any })
	return {
		ClassName = "ScreenGui",
		Name = "GameGui",
		GetDescendants = function()
			return descendants
		end,
	}
end

return function(it)
	it("every preset defines every token and meets WCAG AA contrast", function()
		for _, presetName in PRESETS do
			local theme = Themes[presetName]
			T.ok(theme ~= nil, presetName .. " exists")
			T.eq(theme.name, presetName)

			for _, role in { "display", "heading", "body", "mono" } do
				local font = theme.font[role]
				T.ok(font ~= nil, presetName .. " font." .. role)
				T.ok(type(font.Family) == "string", presetName .. " font." .. role .. " family")
				T.ok(
					string.find(font.Family, "rbxasset://fonts/families/", 1, true) == 1,
					presetName .. " font." .. role .. " is a Roblox font family"
				)
				T.ok(font.Weight ~= nil, presetName .. " font." .. role .. " weight")
			end

			for _, key in { "xs", "sm", "md", "lg", "xl", "xxl" } do
				T.ok(type(theme.text[key]) == "number" and theme.text[key] > 0, presetName .. " text." .. key)
			end
			T.ok(theme.text.md >= 16, presetName .. " body size >= 16")
			T.ok(theme.text.xs >= 14, presetName .. " label size >= 14")
			for _, key in { "xs", "sm", "md", "lg", "xl" } do
				T.ok(
					type(theme.space[key]) == "number" and theme.space[key] >= 0,
					presetName .. " space." .. key
				)
			end
			for _, key in { "sm", "md", "lg", "pill" } do
				T.ok(
					type(theme.radius[key]) == "number" and theme.radius[key] >= 0,
					presetName .. " radius." .. key
				)
			end
			T.ok(theme.radius.md >= 12 and theme.radius.md <= 16, presetName .. " panel radius 12-16")
			for _, key in { "thin", "thick" } do
				T.ok(
					type(theme.stroke[key]) == "number" and theme.stroke[key] >= 2,
					presetName .. " stroke." .. key
				)
			end

			for _, key in
				{
					"backdrop",
					"surface",
					"surfaceAlt",
					"surfaceSunken",
					"border",
					"shadow",
					"text",
					"textMuted",
					"textOnAccent",
				}
			do
				expectColor3(theme.color[key], presetName .. " color." .. key)
			end

			T.ok(type(theme.gradient) == "table", presetName .. " gradient table")
			for _, key in { "fast", "base", "pop" } do
				T.ok(theme.motion[key] ~= nil, presetName .. " motion." .. key)
			end
			T.ok(type(theme.sound) == "table", presetName .. " sound table")
			T.ok(type(theme.sound.click) == "string", presetName .. " sound.click")
			for _, key in { "click", "open", "success", "error" } do
				local id = theme.sound[key]
				T.ok(id == nil or type(id) == "string", presetName .. " sound." .. key .. " is a string")
			end

			for _, toneName in TONES do
				local tone = theme.tone[toneName]
				T.ok(tone ~= nil, presetName .. " has tone " .. toneName)
				expectColor3(tone.fill, presetName .. "." .. toneName .. ".fill")
				expectColor3(tone.text, presetName .. "." .. toneName .. ".text")
				expectColor3(tone.stroke, presetName .. "." .. toneName .. ".stroke")
				if tone.glow ~= nil then
					expectColor3(tone.glow, presetName .. "." .. toneName .. ".glow")
				end
				local ratio = contrast(tone.text, tone.fill)
				T.ok(
					ratio >= 4.5,
					string.format("%s tone %s contrast %.2f < 4.5", presetName, toneName, ratio)
				)
			end

			for _, surfaceKey in { "surface", "surfaceAlt", "surfaceSunken" } do
				local ratio = contrast(theme.color.text, theme.color[surfaceKey])
				T.ok(
					ratio >= 4.5,
					string.format("%s text on %s contrast %.2f < 4.5", presetName, surfaceKey, ratio)
				)
			end
		end
	end)

	it("presets have distinct identities and expected design signatures", function()
		T.eq(Themes.clean.radius.md, 14)
		T.ok(tostring(Themes.fantasy.color.surface) ~= tostring(Themes.clean.color.surface))
		T.ok(string.find(Themes.fantasy.font.display.Family, "Merriweather", 1, true) ~= nil)
		T.ok(string.find(Themes.scifi.font.mono.Family, "RobotoMono", 1, true) ~= nil)
		T.ok(string.find(Themes.scifi.font.display.Family, "Michroma", 1, true) ~= nil)
		T.ok(string.find(Themes.cartoon.font.display.Family, "FredokaOne", 1, true) ~= nil)
		T.ok(Themes.cartoon.stroke.thin > Themes.clean.stroke.thin)
		T.ok(string.find(Themes.clean.font.display.Family, "BuilderSans", 1, true) ~= nil)
		T.ok(string.find(Themes.clean.font.heading.Family, "GothamSSm", 1, true) ~= nil)
	end)

	it("make() deep-merges overrides without mutating the base", function()
		local base = Themes.clean
		local originalSurface = base.color.surface
		local originalPrimaryFill = base.tone.primary.fill
		local originalMd = base.text.md
		local originalSpaceMd = base.space.md

		local merged = Themes.make(base, {
			name = "custom",
			color = { surface = Color3.fromRGB(1, 2, 3) },
			tone = { primary = { fill = Color3.fromRGB(4, 5, 6) } },
			text = { md = 20 },
		})

		T.ok(merged ~= base)
		T.ok(merged.tone ~= base.tone)
		T.ok(merged.tone.primary ~= base.tone.primary)
		T.ok(merged.color ~= base.color)
		T.eq(merged.name, "custom")
		T.ok(merged.color.surface == Color3.fromRGB(1, 2, 3))
		T.ok(merged.color.surfaceAlt == base.color.surfaceAlt)
		T.ok(merged.tone.primary.fill == Color3.fromRGB(4, 5, 6))
		T.ok(merged.tone.primary.text == base.tone.primary.text)
		T.ok(merged.tone.primary.stroke == base.tone.primary.stroke)
		T.eq(merged.text.md, 20)
		T.eq(merged.text.lg, base.text.lg)

		-- Base is untouched.
		T.ok(base.name == "clean")
		T.ok(base.color.surface == originalSurface)
		T.ok(base.tone.primary.fill == originalPrimaryFill)
		T.eq(base.text.md, originalMd)
		T.eq(base.space.md, originalSpaceMd)

		-- Returned tables are new, so editing them does not reach the base.
		merged.space.md = 999
		T.eq(base.space.md, originalSpaceMd)

		local cloned = Themes.make(base, {})
		T.ok(cloned ~= base)
		T.ok(cloned.color ~= base.color)
		T.ok(cloned.tone ~= base.tone)
		T.ok(cloned.color.surface == base.color.surface)
	end)

	it("fromGui() derives fonts, colours and radius from the most common values", function()
		local commonFont = Font.new(
			"rbxasset://fonts/families/BuilderSans.json",
			Enum.FontWeight.Medium,
			Enum.FontStyle.Normal
		)
		local otherFont = Font.new(
			"rbxasset://fonts/families/Merriweather.json",
			Enum.FontWeight.Bold,
			Enum.FontStyle.Normal
		)
		local background = Color3.fromRGB(240, 230, 200)
		local textColor = Color3.fromRGB(30, 20, 10)
		local gui = fakeGui({
			{ ClassName = "Frame", BackgroundColor3 = background, BackgroundTransparency = 0 },
			{ ClassName = "Frame", BackgroundColor3 = background },
			{ ClassName = "Frame", BackgroundColor3 = Color3.fromRGB(1, 2, 3) },
			{ ClassName = "Frame", BackgroundColor3 = Color3.fromRGB(9, 9, 9), BackgroundTransparency = 1 },
			{
				ClassName = "TextLabel",
				FontFace = commonFont,
				Text = "Hello",
				TextColor3 = textColor,
			},
			{
				ClassName = "TextLabel",
				FontFace = commonFont,
				Text = "World",
				TextColor3 = textColor,
			},
			{
				ClassName = "TextLabel",
				FontFace = otherFont,
				Text = "Other",
				TextColor3 = Color3.fromRGB(255, 0, 0),
			},
			{ ClassName = "UICorner", CornerRadius = UDim.new(0, 10) },
			{ ClassName = "UICorner", CornerRadius = UDim.new(0, 10) },
			{ ClassName = "UICorner", CornerRadius = UDim.new(0, 4) },
		})

		local derived = Themes.fromGui(gui :: any)
		T.eq(derived.name, "custom")
		T.ok(derived.color.surface == background)
		T.ok(derived.color.text == textColor)
		T.eq(derived.radius.md, 10)
		T.eq(derived.radius.sm, 5)
		T.eq(derived.radius.lg, 14)
		T.eq(derived.font.body, commonFont)
		T.ok(derived.font.heading ~= nil and derived.font.heading.Family == commonFont.Family)
		T.ok(derived.font.display ~= nil and derived.font.display.Family == commonFont.Family)
		T.ok(derived.font.mono == Themes.clean.font.mono)
		T.ok(derived.color.surfaceAlt ~= background)
		for _, toneName in TONES do
			T.ok(derived.tone[toneName] ~= nil, "derived retains tone " .. toneName)
		end
	end)

	it("fromGui() falls back to clean when nothing is found", function()
		local derived = Themes.fromGui(fakeGui({}) :: any)
		T.ok(derived.color.surface == Themes.clean.color.surface)
		T.ok(derived.color.text == Themes.clean.color.text)
		T.eq(derived.radius.md, Themes.clean.radius.md)
		T.eq(derived.font.body, Themes.clean.font.body)
		T.eq(derived.font.heading, Themes.clean.font.heading)
	end)

	it("P.enter returns the standard 0.18s Quad Out enter tween props", function()
		local theme = Themes.clean
		local enter = P.enter(theme)
		T.ok(type(enter) == "table" and enter.Enter ~= nil)
		T.ok(enter.Enter.info == theme.motion.base)
		-- TweenInfo.Time is a float32 in the engine.
		T.ok(math.abs(enter.Enter.info.Time - 0.18) < 1e-6, "enter time is 0.18s")
		T.eq(enter.Enter.from.BackgroundTransparency, 1)
		T.ok(enter.Enter.from.Position ~= nil)
		T.eq(enter.Enter.from.Position.Y.Offset, theme.space.sm)
	end)

	it("P.panel builds surface fill, stroke, corner, gradient, padding and shadow", function()
		local theme = Themes.fantasy
		local content = P.text(theme, { text = "Hello" })
		local panel = P.panel(theme, { padding = theme.space.md }, { content })
		T.eq(panel.kind, "host")
		T.eq(panel.class, "Frame")
		T.eq(panel.props.Name, "Panel")
		T.eq(panel.props.BackgroundTransparency, 1)

		local surface = find(panel, "Frame", "Surface")
		T.ok(surface ~= nil, "panel surface frame")
		T.ok(surface.props.BackgroundColor3 == theme.color.surface)
		T.eq(surface.props.BorderSizePixel, 0)
		local stroke = find(surface, "UIStroke")
		T.ok(stroke ~= nil, "panel stroke")
		T.ok(stroke.props.Color == theme.color.border)
		T.eq(stroke.props.Thickness, theme.stroke.thin)
		local corner = find(surface, "UICorner")
		T.ok(corner ~= nil, "panel corner")
		T.eq(corner.props.CornerRadius.Offset, theme.radius.md)
		local gradient = find(surface, "UIGradient")
		T.ok(gradient ~= nil, "panel gradient")
		T.ok(gradient.props.Color == theme.gradient.surface)
		local padding = find(surface, "UIPadding")
		T.ok(padding ~= nil, "panel padding")
		T.eq(padding.props.PaddingLeft.Offset, theme.space.md)

		local shadow = find(panel, "Frame", "Shadow")
		T.ok(shadow ~= nil, "panel shadow")
		T.ok(shadow.props.BackgroundColor3 == theme.color.shadow)
		T.ok(find(surface, "TextLabel", "Text") ~= nil, "panel children present")
		T.ok(surface.props.Enter ~= nil, "panel animates on mount")
	end)

	it("P.stack lays out with UIListLayout and optional padding", function()
		local theme = Themes.scifi
		local stack = P.stack(theme, {
			direction = "horizontal",
			gap = theme.space.md,
			align = "center",
			wrap = true,
			padding = theme.space.sm,
		}, { P.icon(theme, { glyph = "★" }) })
		T.eq(stack.class, "Frame")
		T.eq(stack.props.BackgroundTransparency, 1)
		local layout = find(stack, "UIListLayout")
		T.ok(layout ~= nil)
		T.eq(layout.props.FillDirection, Enum.FillDirection.Horizontal)
		T.eq(layout.props.Padding.Offset, theme.space.md)
		T.eq(layout.props.VerticalAlignment, Enum.VerticalAlignment.Center)
		T.eq(layout.props.Wraps, true)
		local padding = find(stack, "UIPadding")
		T.ok(padding ~= nil)
		T.eq(padding.props.PaddingTop.Offset, theme.space.sm)
		local icon = find(stack, "TextLabel", "Icon")
		T.ok(icon ~= nil)

		local vertical = P.stack(theme, { direction = "vertical", align = "center" }, {})
		local vLayout = find(vertical, "UIListLayout")
		T.eq(vLayout.props.FillDirection, Enum.FillDirection.Vertical)
		T.eq(vLayout.props.HorizontalAlignment, Enum.HorizontalAlignment.Center)
	end)

	it("P.text uses role fonts, theme sizes, colours and Enter", function()
		local theme = Themes.clean
		local display = P.text(theme, { text = "Title", role = "display" })
		T.eq(display.class, "TextLabel")
		T.eq(display.props.Text, "Title")
		T.eq(display.props.FontFace, theme.font.display)
		T.eq(display.props.TextSize, theme.text.xl)
		T.ok(display.props.TextColor3 == theme.color.text)
		T.ok(display.props.BackgroundTransparency == 1)
		T.ok(display.props.Enter ~= nil)

		local heading = P.text(theme, { text = "Heading", role = "heading", size = "xxl" })
		T.eq(heading.props.FontFace, theme.font.heading)
		T.eq(heading.props.TextSize, theme.text.xxl)

		local mono = P.text(theme, { text = "LABEL", role = "mono" })
		T.eq(mono.props.FontFace, theme.font.mono)
		T.eq(mono.props.TextSize, theme.text.sm)

		local body = P.text(theme, {
			text = "Body",
			role = "body",
			size = 20,
			align = "center",
			rich = true,
			stroke = true,
		})
		T.eq(body.props.FontFace, theme.font.body)
		T.eq(body.props.TextSize, 20)
		T.eq(body.props.RichText, true)
		T.eq(body.props.TextXAlignment, Enum.TextXAlignment.Center)
		T.eq(body.props.TextStrokeTransparency, 0.6)

		local bold = P.text(theme, { text = "Bold", weight = "bold" })
		T.eq(bold.props.FontFace.Weight, Enum.FontWeight.Bold)
	end)

	it("P.button is chunky, variants from tones, presses and disables while streaming", function()
		local theme = Themes.clean
		local ctx = {
			theme = theme,
			platform = { viewport = Vector2.new(390, 844), touch = false, gamepad = false },
			isStreaming = false,
		}
		local pressed = 0
		local button = P.button(theme, ctx, {
			label = "Buy",
			icon = "🪙",
			onPress = function()
				pressed += 1
			end,
		})
		T.eq(button.class, "TextButton")
		T.eq(button.props.Text, "🪙  Buy")
		T.eq(button.props.Size.Y.Offset, 44)
		T.ok(button.props.BackgroundColor3 == theme.tone.primary.fill)
		T.ok(button.props.TextColor3 == theme.tone.primary.text)
		T.eq(button.props.FontFace, theme.font.heading)
		T.eq(button.props.Active, true)
		T.eq(button.props.AutoButtonColor, false)
		T.ok(button.props.Ref ~= nil)
		T.ok(button.props["@Activated"] ~= nil)
		T.ok(button.props.Enter ~= nil)

		local stroke = find(button, "UIStroke")
		T.ok(stroke.props.Color == theme.tone.primary.stroke)
		T.eq(stroke.props.Thickness, theme.stroke.thin)
		local corner = find(button, "UICorner")
		T.eq(corner.props.CornerRadius.Offset, theme.radius.md)
		local scale = find(button, "UIScale")
		T.ok(scale ~= nil)
		T.eq(scale.props.Scale, 1)
		local sound = find(button, "Sound")
		T.ok(sound ~= nil)
		T.eq(sound.props.SoundId, theme.sound.click)
		T.ok(find(button, "UIGradient") ~= nil)

		button.props["@Activated"]()
		T.eq(pressed, 1)

		local touch = P.button(theme, {
			platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
			isStreaming = false,
		}, { label = "Tap" })
		T.eq(touch.props.Size.Y.Offset, 48)

		local danger = P.button(theme, ctx, { label = "Delete", variant = "danger" })
		T.ok(danger.props.BackgroundColor3 == theme.tone.danger.fill)
		local secondary = P.button(theme, ctx, { label = "Cancel", variant = "secondary" })
		T.ok(secondary.props.BackgroundColor3 == theme.color.surfaceAlt)
		local ghost = P.button(theme, ctx, { label = "Back", variant = "ghost" })
		T.eq(ghost.props.BackgroundTransparency, 0.35)

		local streamingCtx = {
			theme = theme,
			platform = { viewport = Vector2.new(390, 844), touch = false, gamepad = false },
			isStreaming = true,
		}
		local blocked = 0
		local streaming = P.button(theme, streamingCtx, {
			label = "Wait",
			onPress = function()
				blocked += 1
			end,
		})
		T.eq(streaming.props.Active, false)
		T.eq(streaming.props.Selectable, false)
		streaming.props["@Activated"]()
		T.eq(blocked, 0)
		local overlay = find(streaming, "Frame", "DisabledOverlay")
		T.ok(overlay ~= nil)
		T.eq(overlay.props.Visible, true)
		T.eq(overlay.props.BackgroundTransparency, 0.45)

		local disabled = P.button(theme, ctx, { label = "Nope", disabled = true, onPress = function() end })
		T.eq(disabled.props.Active, false)

		local large = P.button(theme, ctx, { label = "Big", size = "lg" })
		T.ok(large.props.Size.Y.Offset > 44)
	end)

	it("P.badge is a chunky pill using the requested tone", function()
		local theme = Themes.cartoon
		local badge = P.badge(theme, { text = "Legendary", tone = "legendary" })
		T.eq(badge.class, "Frame")
		T.eq(badge.props.Name, "Badge")
		T.ok(badge.props.BackgroundColor3 == theme.tone.legendary.fill)
		T.eq(badge.props.AutomaticSize, Enum.AutomaticSize.XY)
		local corner = find(badge, "UICorner")
		T.eq(corner.props.CornerRadius.Offset, theme.radius.pill)
		local stroke = find(badge, "UIStroke")
		T.ok(stroke.props.Color == theme.tone.legendary.stroke)
		T.eq(stroke.props.Thickness, theme.stroke.thin)
		local padding = find(badge, "UIPadding")
		T.ok(padding ~= nil)
		T.eq(padding.props.PaddingLeft.Offset, theme.space.md)
		local label = find(badge, "TextLabel", "Label")
		T.ok(label ~= nil)
		T.eq(label.props.Text, "Legendary")
		T.ok(label.props.TextColor3 == theme.tone.legendary.text)
		T.eq(label.props.FontFace, theme.font.heading)
		T.eq(label.props.TextSize, theme.text.sm)
		T.eq(label.props.TextStrokeTransparency, 0.6)

		local fallback = P.badge(theme, { text = "Plain" })
		T.ok(fallback.props.BackgroundColor3 == theme.tone.neutral.fill)
	end)

	it("P.icon, P.divider and P.shadow use theme sizes and colours", function()
		local theme = Themes.scifi
		local icon = P.icon(theme, { glyph = "⚡", size = "lg" })
		T.eq(icon.class, "TextLabel")
		T.eq(icon.props.Text, "⚡")
		T.eq(icon.props.TextSize, theme.text.lg)
		T.eq(icon.props.BackgroundTransparency, 1)
		-- A fixed square that long glyph text scales down into.
		local side = math.ceil(theme.text.lg * 1.2)
		T.eq(icon.props.Size, UDim2.fromOffset(side, side))
		T.eq(icon.props.TextScaled, true)
		T.eq(icon.children[1].class, "UITextSizeConstraint")
		T.eq(icon.children[1].props.MaxTextSize, theme.text.lg)
		local defaultIcon = P.icon(theme, { glyph = "★" })
		T.eq(defaultIcon.props.TextSize, theme.text.xl)

		local divider = P.divider(theme)
		T.eq(divider.class, "Frame")
		T.eq(divider.props.Name, "Divider")
		T.ok(divider.props.BackgroundColor3 == theme.color.border)
		T.eq(divider.props.Size.Y.Offset, theme.stroke.thin)
		T.ok(find(divider, "UICorner") ~= nil)

		local shadow = P.shadow(theme)
		T.eq(shadow.class, "Frame")
		T.eq(shadow.props.Name, "Shadow")
		T.ok(shadow.props.BackgroundColor3 == theme.color.shadow)
		T.eq(shadow.props.BackgroundTransparency, 0.5)
		T.eq(shadow.props.Position.Y.Offset, theme.space.xs)
		local corner = find(shadow, "UICorner")
		T.eq(corner.props.CornerRadius.Offset, theme.radius.md)
	end)

	it("all primitives mount with mobile-safe defaults on every preset", function()
		for _, presetName in PRESETS do
			local theme = Themes[presetName]
			local ctx = {
				theme = theme,
				platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
				isStreaming = false,
			}
			local button = P.button(theme, ctx, { label = "OK" })
			T.ok(button.props.Size.Y.Offset >= 48, presetName .. " touch button >= 48px")
			local panel = P.panel(theme, {}, { P.text(theme, { text = "Body" }) })
			local surface = find(panel, "Frame", "Surface")
			T.ok(surface.props.BackgroundColor3 == theme.color.surface)
			local textNode = find(surface, "TextLabel", "Text")
			T.ok(textNode.props.TextSize >= 16, presetName .. " body text >= 16px")
			local allNodes = all(panel, "UIStroke", {})
			T.eq(#allNodes, 1)
			T.ok(allNodes[1].props.Thickness >= 2, presetName .. " panel stroke >= 2px")
		end
	end)
end
