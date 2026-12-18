--!strict
-- Form: groups inputs under a form name, with an optional submit action.

local Js = require("../lang/js")
local P = require("./primitives")

local CHILD_COMPONENTS = {
	"Panel",
	"Stack",
	"Card",
	"Grid",
	"Tabs",
	"Tab",
	"Divider",
	"Text",
	"Title",
	"Tag",
	"Callout",
	"Metric",
	"ItemTile",
	"Shop",
	"Dialogue",
	"Choice",
	"Quest",
	"Objective",
	"Reward",
	"StatBar",
	"Leaderboard",
	"Confirm",
	"Countdown",
	"Button",
	"Buttons",
	"Form",
	"Input",
	"Select",
	"SelectItem",
	"Toggle",
	"Slider",
	"Stepper",
	"Table",
	"Col",
	"BarChart",
	"LineChart",
	"Series",
	"Progress",
}

local function childUnion(): any
	local options = {}
	for _, name in CHILD_COMPONENTS do
		table.insert(options, { ["$ref"] = "#/$defs/" .. name })
	end
	return options
end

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
	local name = if props.name ~= nil and props.name ~= Js.null then tostring(props.name) else ""
	local children = { ctx.renderList(props.children, { formName = name }) }
	local submit = props.submit
	if submit ~= nil and submit ~= Js.null then
		local disabled = ctx.isStreaming == true
		local button = P.button(ctx.theme, ctx, {
			name = "FormSubmit",
			label = "Submit",
			variant = "primary",
			disabled = disabled,
			onPress = function()
				if disabled then
					return
				end
				ctx.trigger("Submit", submit)
			end,
		})
		table.insert(children, focusRing(ctx.theme, button, disabled))
	end
	return P.stack(ctx.theme, {
		name = "Form",
		direction = "column",
		gap = ctx.theme.space.sm,
	}, children)
end

return {
	name = "Form",
	description = "Groups inputs and submit button under a form name; field values travel with actions.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Form name used to scope field values.",
		},
		{
			"children",
			Js.ordered({
				type = "array",
				items = { anyOf = Js.array(childUnion()) },
			}, { "type", "items" }),
			required = true,
			description = "Inputs, toggles, sliders and submit controls in the form.",
		},
		{
			"submit",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			description = "Optional action run on submit, usually @ToAssistant.",
		},
	},
	component = component,
}
