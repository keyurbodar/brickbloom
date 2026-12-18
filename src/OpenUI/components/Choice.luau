--!strict
-- Choice: one reply button in a Dialogue, with a tone accent bar beside the label.

local Js = require("../lang/js")
local P = require("./primitives")

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local label = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local action = props.action
	if action == Js.null then
		action = nil
	end
	local disabled = ctx.isStreaming == true
	local height = if touch then 48 else 44
	local barWidth = theme.space.xs
	local gap = theme.space.sm

	local accent = P.panel(theme, {
		name = "ChoiceAccent",
		fill = theme.tone.primary.fill,
		stroke = theme.tone.primary.stroke,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.sm,
		padding = 0,
		size = UDim2.fromOffset(barWidth, height),
		automaticSize = Enum.AutomaticSize.None,
		gradient = false,
		shadow = false,
		zIndex = 2,
	})

	local button = P.button(theme, ctx, {
		actionKey = label,
		name = "ChoiceButton",
		label = label,
		variant = "secondary",
		disabled = disabled,
		width = UDim2.new(1, -(barWidth + gap), 0, height),
		zIndex = 2,
		onPress = function()
			ctx.trigger(label, action)
		end,
	})

	return P.stack(theme, {
		name = "Choice",
		direction = "horizontal",
		gap = gap,
		align = "center",
		animated = false,
	}, {
		accent,
		button,
	})
end

return {
	name = "Choice",
	description = "One reply button in a Dialogue; action decides what happens next.",
	props = {
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Short reply label.",
		},
		{
			"action",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			required = true,
			description = "Action run when the player picks this reply, usually @ToAssistant.",
		},
	},
	component = component,
}
