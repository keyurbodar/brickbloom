--!strict
-- Reward: a tinted chip showing a reward glyph, amount and optional label.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")

local function stringProp(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

local function formatNumber(value: number): string
	if value == math.floor(value) and math.abs(value) < 1e15 then
		return string.format("%d", value)
	end
	return tostring(value)
end

local function toneFor(theme: any, icon: string, label: string): any
	local hint = string.lower(icon .. " " .. label)
	local toneName = "neutral"
	if
		string.find(hint, "🪙", 1, true) ~= nil
		or string.find(hint, "💰", 1, true) ~= nil
		or string.find(hint, "coin", 1, true) ~= nil
		or string.find(hint, "gold", 1, true) ~= nil
	then
		toneName = "coins"
	elseif
		string.find(hint, "💎", 1, true) ~= nil
		or string.find(hint, "gem", 1, true) ~= nil
		or string.find(hint, "diamond", 1, true) ~= nil
		or string.find(hint, "crystal", 1, true) ~= nil
	then
		toneName = "gems"
	end
	return theme.tone[toneName] or theme.tone.neutral or theme.tone.common
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local icon = stringProp(props.icon)
	local label = stringProp(props.label)
	local amount = 0
	local parsedAmount = tonumber(props.amount)
	if parsedAmount ~= nil and parsedAmount == parsedAmount then
		amount = parsedAmount
	end
	local tone = toneFor(theme, icon, label)
	local amountText = formatNumber(amount)

	local viewportWidth = 390
	local viewport = if ctx ~= nil and ctx.platform ~= nil then ctx.platform.viewport else nil
	if viewport ~= nil then
		local ok, x = pcall(function()
			return viewport.X
		end)
		if ok and type(x) == "number" and x > 0 then
			viewportWidth = x
		end
	end
	local maxChipWidth = math.max(theme.text.md * 8, viewportWidth - theme.space.lg * 2)
	local amountWidth =
		math.max(theme.text.md * 2, math.ceil(#amountText * theme.text.md * 0.62) + theme.space.xs)
	local fixedWidth = theme.text.lg + theme.space.md * 2 + theme.space.xs * 2 + amountWidth
	local labelMaxWidth = math.max(theme.text.sm * 4, maxChipWidth - fixedWidth)
	local labelWidth = math.min(labelMaxWidth, math.ceil(#label * theme.text.sm * 0.7) + theme.space.xs)

	local amountNode = P.text(theme, {
		name = "Amount",
		text = amountText,
		role = "heading",
		weight = "bold",
		size = "md",
		color = tone.text,
		wrap = false,
		layoutSize = UDim2.fromOffset(0, 0),
		automaticSize = Enum.AutomaticSize.XY,
	})

	local children: { any } = {
		P.icon(theme, {
			name = "Icon",
			glyph = icon,
			size = theme.text.lg,
			color = tone.text,
		}),
		amountNode,
	}
	if label ~= "" then
		table.insert(
			children,
			P.text(theme, {
				name = "Label",
				text = label,
				role = "body",
				size = "sm",
				color = tone.text,
				wrap = true,
				layoutSize = UDim2.fromOffset(labelWidth, 0),
				automaticSize = Enum.AutomaticSize.Y,
			})
		)
	end

	local content = P.stack(theme, {
		name = "RewardContent",
		direction = "horizontal",
		gap = theme.space.xs,
		align = "center",
		size = UDim2.fromOffset(0, 0),
		automaticSize = Enum.AutomaticSize.XY,
	}, children)

	return V.h("Frame", {
		Name = "Reward",
		BackgroundColor3 = tone.fill,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		Active = false,
		Enter = P.enter(theme).Enter,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(0, theme.radius.pill) }),
		V.h("UIStroke", {
			Color = tone.stroke,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		V.h("UIPadding", {
			PaddingTop = UDim.new(0, theme.space.xs),
			PaddingBottom = UDim.new(0, theme.space.xs),
			PaddingLeft = UDim.new(0, theme.space.md),
			PaddingRight = UDim.new(0, theme.space.md),
		}),
		content,
	})
end

return {
	name = "Reward",
	description = "One quest reward shown as icon plus amount and optional label.",
	props = {
		{
			"icon",
			{ type = "string" },
			required = true,
			description = "Emoji or glyph for the reward (e.g. 🪙, ⭐).",
		},
		{
			"amount",
			{ type = "number" },
			required = true,
			description = "Reward quantity.",
		},
		{
			"label",
			{ type = "string" },
			description = "Optional reward name such as Coins or XP.",
		},
	},
	component = component,
}
