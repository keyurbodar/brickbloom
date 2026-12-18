--!strict
-- Metric: compact labelled number for balances, stats and counters.

local Js = require("../lang/js")
local P = require("./primitives")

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

local function formatValue(value: any): string
	if type(value) == "number" then
		if value ~= value then
			return "0"
		end
		if math.floor(value) == value and math.abs(value) < 1e15 then
			return string.format("%d", value)
		end
		return tostring(value)
	elseif not Js.isNullish(value) then
		return tostring(value)
	end
	return "0"
end

local function resolveTone(theme: any, raw: any): (string, any)
	if type(raw) == "string" and raw ~= "" then
		local tone = theme.tone[raw]
		if tone ~= nil then
			return tostring(raw), tone
		end
	end
	return "neutral", theme.tone.neutral
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local label = if not Js.isNullish(props.label) then tostring(props.label) else ""
	local valueText = formatValue(props.value)
	local toneName, tone = resolveTone(theme, props.tone)
	local valueColor = if toneName ~= "neutral"
			and tone ~= nil
			and (tone.glow or tone.fill) ~= nil
		then (tone.glow or tone.fill)
		else theme.color.text

	local content = P.stack(theme, {
		name = "MetricContent",
		direction = "column",
		gap = theme.space.xs,
	}, {
		P.text(theme, {
			name = "MetricValue",
			text = valueText,
			role = "display",
			size = "xxl",
			color = valueColor,
			align = "center",
		}),
		P.text(theme, {
			name = "MetricLabel",
			text = label,
			role = "body",
			size = "sm",
			color = theme.color.textMuted,
			align = "center",
		}),
	})

	return P.panel(theme, {
		name = "Metric",
		fill = theme.color.surfaceAlt,
		stroke = theme.color.border,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.md,
		padding = theme.space.md,
		shadow = false,
	}, content)
end

return {
	name = "Metric",
	description = "Compact labelled number for balances, stats and counters.",
	props = {
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Short metric label.",
		},
		{
			"value",
			{ type = "number" },
			required = true,
			description = "Numeric value shown large.",
		},
		{
			"tone",
			Js.ordered({ type = "string", enum = Js.array(COMPONENT_ENUM) }, { "type", "enum" }),
			description = "Semantic tone for the value or accent.",
		},
	},
	component = component,
}
