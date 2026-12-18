--!strict
-- Callout: tone-tinted highlighted box with an icon and optional title.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local Contrast = require("../themes/contrast")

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

-- Vector icon per tone: the message's meaning, not decoration.
local TONE_ICONS: { [string]: string } = {
	neutral = "info",
	primary = "info",
	info = "info",
	success = "check",
	warning = "warning",
	danger = "warning",
	common = "star",
	uncommon = "star",
	rare = "star",
	epic = "star",
	legendary = "star",
	mythic = "star",
}

local function resolveTone(theme: any, raw: any): (string, any)
	if type(raw) == "string" and raw ~= "" then
		local tone = theme.tone[raw]
		if tone ~= nil then
			return tostring(raw), tone
		end
	end
	return "info", theme.tone.info or theme.tone.neutral
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local text = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local title = if not Js.isNullish(props.title) then tostring(props.title) else ""
	local toneName, tone = resolveTone(theme, props.tone)
	local iconName = TONE_ICONS[toneName] or "info"

	local textNodes: { any } = {}
	if title ~= "" then
		table.insert(
			textNodes,
			P.text(theme, {
				name = "CalloutTitle",
				text = title,
				role = "heading",
				size = "md",
				color = theme.color.text,
			})
		)
	end
	table.insert(
		textNodes,
		P.text(theme, {
			name = "CalloutText",
			text = text,
			role = "body",
			size = "md",
			color = theme.color.text,
			wrap = true,
		})
	)
	local textStack = P.stack(theme, {
		name = "CalloutBody",
		direction = "column",
		gap = theme.space.xs,
		size = UDim2.new(0, 0, 0, 0),
		automaticSize = Enum.AutomaticSize.Y,
	}, textNodes)
	table.insert(textStack.children, V.h("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }))

	local content = P.stack(theme, {
		name = "CalloutContent",
		direction = "horizontal",
		gap = theme.space.md,
		align = "top",
	}, {
		P.icon(theme, {
			name = "CalloutIcon",
			icon = iconName,
			size = "lg",
			color = P.ink(theme, tone, Contrast.over(tone.fill, 0.18, theme.color.surface), true),
		}),
		textStack,
	})

	return P.panel(theme, {
		name = "Callout",
		fill = tone.fill,
		stroke = tone.stroke,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.md,
		padding = theme.space.md,
		transparency = 0.82,
		shadow = false,
	}, content)
end

return {
	name = "Callout",
	description = "Highlighted message box for tips, warnings or important game notices.",
	props = {
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Message shown inside the callout.",
		},
		{
			"tone",
			Js.ordered({ type = "string", enum = Js.array(COMPONENT_ENUM) }, { "type", "enum" }),
			description = "Semantic tone for the callout style.",
		},
		{
			"title",
			{ type = "string" },
			description = "Optional bold title above the callout text.",
		},
	},
	component = component,
}
