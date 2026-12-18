--!strict
-- Button: tall pressable button with semantic variants.

local Js = require("../lang/js")
local P = require("./primitives")

local function focusRing(theme: any, node: any, disabled: boolean)
	if disabled then
		return node
	end
	local strokeInst: any = nil
	local originalColor: any = nil
	local originalThickness: any = nil
	for _, child in node.children or {} do
		if child.kind == "host" and child.class == "UIStroke" then
			local childProps = child.props or {}
			originalColor = childProps.Color
			originalThickness = childProps.Thickness
			local oldRef = childProps.Ref
			childProps.Ref = function(inst: any)
				strokeInst = inst
				if oldRef ~= nil then
					oldRef(inst)
				end
			end
			break
		end
	end
	node.props.Selectable = true
	node.props["@SelectionGained"] = function()
		if strokeInst == nil then
			return
		end
		local glow = theme.tone.primary and theme.tone.primary.glow
		strokeInst.Color = if glow ~= nil then glow else theme.color.text
		strokeInst.Thickness = theme.stroke.thick
	end
	node.props["@SelectionLost"] = function()
		if strokeInst == nil then
			return
		end
		if originalColor ~= nil then
			strokeInst.Color = originalColor
		end
		if originalThickness ~= nil then
			strokeInst.Thickness = originalThickness
		end
	end
	return node
end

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
	return focusRing(ctx.theme, node, disabled)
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
