--!strict
-- Button: tall pressable button with semantic variants.

local Js = require("../lang/js")
local P = require("./primitives")

local function component(props: any, ctx: any): any
	local label = if props.label ~= nil and props.label ~= Js.null then tostring(props.label) else ""
	local variant = if props.variant ~= nil and props.variant ~= Js.null
		then tostring(props.variant)
		else "primary"
	local disabled = ctx.isStreaming == true
	local action = props.action
	if action == nil or action == Js.null then
		action = props.share
	end
	if action == Js.null then
		action = nil
	end
	local node = P.button(ctx.theme, ctx, {
		name = "Button",
		label = label,
		variant = variant,
		disabled = disabled,
		actionKey = label,
		onPress = function()
			if disabled then
				return
			end
			ctx.trigger(label, action)
		end,
	})
	return node
end

return {
	name = "Button",
	description = "Tall pressable button; primary for main actions, ghost/secondary for minor, danger for destructive actions.",
	props = {
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Button text.",
		},
		{
			"action",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			description = "Action run on press, usually @ToAssistant; a button with no action sends its label.",
		},
		{
			"variant",
			Js.ordered({ type = "string", enum = Js.array({ "primary", "secondary", "ghost", "danger" }) }, {
				"type",
				"enum",
			}),
			description = "Button style: primary, secondary, ghost or danger.",
		},
		{
			"share",
			{
				anyOf = Js.array({
					{ ["$ref"] = "#/$defs/OpenUrl" },
					{ ["$ref"] = "#/$defs/CopyToClipboard" },
				}),
			},
			description = "Optional restricted share action: @CopyToClipboard or @OpenUrl.",
		},
	},
	component = component,
}
