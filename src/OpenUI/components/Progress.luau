--!strict
-- Progress: a labelled progress bar with a percentage readout.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local TextUtil = require("./text-util")

local function stringProp(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

local function numberProp(value: any, fallback: number): number
	if value == nil or value == Js.null then
		return fallback
	end
	local n = TextUtil.finiteNumber(value)
	if n == nil then
		return fallback
	end
	return n
end

local function mix(a: any, b: any, t: number): any
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local label = stringProp(props.label)
	local value = numberProp(props.value, 0)
	local max = numberProp(props.max, 0)
	local fraction = 0
	if max > 0 then
		local ratio = value / max
		if ratio == ratio then
			fraction = math.clamp(ratio, 0, 1)
		end
	end
	local percentText = string.format("%d%%", math.floor(fraction * 100 + 0.5))

	local gap = theme.space.sm
	local percentWidth =
		math.max(theme.text.md * 2, math.ceil(#percentText * theme.text.sm * 0.62) + theme.space.xs)

	local headerChildren: { any } = {}
	if label ~= "" then
		table.insert(
			headerChildren,
			P.text(theme, {
				name = "Label",
				text = label,
				role = "heading",
				size = "sm",
				color = theme.color.text,
				wrap = true,
				layoutSize = UDim2.new(1, -(percentWidth + gap), 0, 0),
				automaticSize = Enum.AutomaticSize.Y,
			})
		)
		table.insert(
			headerChildren,
			P.text(theme, {
				name = "Percent",
				text = percentText,
				role = "heading",
				size = "sm",
				color = theme.color.textMuted,
				align = "right",
				wrap = false,
				layoutSize = UDim2.fromOffset(percentWidth, 0),
				automaticSize = Enum.AutomaticSize.Y,
			})
		)
	else
		table.insert(
			headerChildren,
			P.text(theme, {
				name = "Percent",
				text = percentText,
				role = "heading",
				size = "sm",
				color = theme.color.textMuted,
				align = "right",
				wrap = false,
				layoutSize = UDim2.new(1, 0, 0, 0),
				automaticSize = Enum.AutomaticSize.Y,
			})
		)
	end

	local header = P.stack(theme, {
		name = "Header",
		direction = "horizontal",
		gap = gap,
		align = "center",
		size = UDim2.new(1, 0, 0, 0),
	}, headerChildren)

	local tone = theme.tone.primary or theme.tone.success or theme.tone.neutral
	local sheen = tone.glow or mix(tone.fill, theme.color.text, 0.35)

	local fill = V.h("Frame", {
		Name = "Fill",
		BackgroundColor3 = tone.fill,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = UDim2.new(fraction, 0, 1, 0),
		Active = false,
		ClipsDescendants = true,
		ZIndex = 3,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
		V.h("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, sheen),
				ColorSequenceKeypoint.new(1, tone.fill),
			}),
			Rotation = 90,
		}),
	})

	local track = V.h("Frame", {
		Name = "Track",
		BackgroundColor3 = theme.color.surfaceSunken,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, theme.space.lg),
		Active = false,
		ClipsDescendants = true,
		Enter = P.enter(theme).Enter,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
		V.h("UIStroke", {
			Color = theme.color.border,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		fill,
	})

	local root = P.stack(theme, {
		name = "Progress",
		direction = "column",
		gap = theme.space.xs,
		size = UDim2.new(1, 0, 0, 0),
	}, {
		header,
		track,
	})
	root.props = root.props or {}
	root.props.Enter = P.enter(theme).Enter
	return root
end

return {
	name = "Progress",
	description = "Progress bar with value, max and optional label.",
	props = {
		{
			"value",
			{ type = "number" },
			required = true,
			description = "Current progress value.",
		},
		{
			"max",
			{ type = "number" },
			required = true,
			description = "Target value that fills the bar.",
		},
		{
			"label",
			{ type = "string" },
			description = "Optional label above the bar.",
		},
	},
	component = component,
}
