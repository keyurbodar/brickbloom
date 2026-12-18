--!strict
-- StatBar: labelled horizontal stat bar with a chunky tone fill and a width tween.

local Js = require("../lang/js")
local taskLib = require("../lang/task")
local V = require("../render/vnode")
local P = require("./primitives")
local TextUtil = require("./text-util")

local COMPONENT_ENUM = {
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
}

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

local function formatNumber(value: number): string
	if value == math.floor(value) and math.abs(value) < 1e15 then
		return string.format("%d", value)
	end
	return tostring(value)
end

local function mix(a: any, b: any, t: number): any
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

local function resolveTone(theme: any, raw: any): any
	if type(raw) == "string" and raw ~= "" and theme.tone[raw] ~= nil then
		return theme.tone[raw]
	end
	return theme.tone.primary or theme.tone.neutral
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local label = stringProp(props.label)
	local icon = stringProp(props.icon)
	local value = numberProp(props.value, 0)
	local max = numberProp(props.max, 0)
	local fraction = 0
	if max > 0 then
		local ratio = value / max
		if ratio == ratio then
			fraction = math.clamp(ratio, 0, 1)
		end
	end
	local tone = resolveTone(theme, props.tone)

	local valueText = formatNumber(value) .. "/" .. formatNumber(max)
	local gap = theme.space.sm
	local valueWidth =
		math.max(theme.text.md * 2, math.ceil(#valueText * theme.text.sm * 0.62) + theme.space.xs)

	local headerChildren: { any } = {}
	if icon ~= "" then
		table.insert(
			headerChildren,
			P.icon(theme, {
				name = "Icon",
				glyph = icon,
				size = theme.text.md,
				color = theme.color.text,
			})
		)
	end
	-- The label takes whatever the icon and value leave, wrapping instead of pushing the value out.
	local labelNode = P.text(theme, {
		name = "Label",
		text = label,
		role = "heading",
		size = "sm",
		color = theme.color.text,
		wrap = true,
		layoutSize = UDim2.new(0, 0, 0, 0),
		automaticSize = Enum.AutomaticSize.Y,
	})
	labelNode.children = { V.h("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }) }
	table.insert(headerChildren, labelNode)
	table.insert(
		headerChildren,
		P.text(theme, {
			name = "Value",
			text = valueText,
			role = "body",
			size = "sm",
			color = theme.color.textMuted,
			align = "right",
			wrap = false,
			layoutSize = UDim2.fromOffset(valueWidth, 0),
			automaticSize = Enum.AutomaticSize.Y,
		})
	)

	local header = P.stack(theme, {
		name = "Header",
		direction = "horizontal",
		gap = gap,
		align = "center",
		size = UDim2.new(1, 0, 0, 0),
	}, headerChildren)

	local targetSize = UDim2.new(fraction, 0, 1, 0)
	local meta = ctx.state("stat-bar", { fraction = fraction, instance = nil })
	local previous = meta.fraction
	local changed = meta.instance ~= nil and previous ~= fraction
	meta.fraction = fraction

	if changed and meta.instance ~= nil then
		local previousSize = UDim2.new(previous, 0, 1, 0)
		local info = theme.motion.base
		local function animate()
			local inst = meta.instance
			if inst == nil or inst.Parent == nil then
				return
			end
			local okService, tweenService = pcall(function()
				return game:GetService("TweenService")
			end)
			if not okService or tweenService == nil then
				inst.Size = targetSize
				return
			end
			inst.Size = previousSize
			local okTween, tween = pcall(function()
				return tweenService:Create(inst, info, { Size = targetSize })
			end)
			if okTween and tween ~= nil then
				tween:Play()
			end
		end
		taskLib.defer(animate)
	end

	local sheen = tone.glow or mix(tone.fill, theme.color.text, 0.35)
	local fill = V.h("Frame", {
		Name = "Fill",
		BackgroundColor3 = tone.fill,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = targetSize,
		Active = false,
		ClipsDescendants = true,
		ZIndex = 3,
		Bind = function(inst: any)
			meta.instance = inst
		end,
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
		name = "StatBar",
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
	name = "StatBar",
	description = "Labelled horizontal stat bar showing value out of max.",
	props = {
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Stat name.",
		},
		{
			"value",
			{ type = "number" },
			required = true,
			description = "Current stat value.",
		},
		{
			"max",
			{ type = "number" },
			required = true,
			description = "Maximum stat value.",
		},
		{
			"tone",
			Js.ordered({ type = "string", enum = Js.array(COMPONENT_ENUM) }, { "type", "enum" }),
			description = "Semantic tone for the filled bar.",
		},
		{
			"icon",
			{ type = "string" },
			description = "Optional emoji or glyph shown beside the label.",
		},
	},
	component = component,
}
