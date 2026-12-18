--!strict
-- Stack: vertical or horizontal flow layout for child components.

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

local function component(props: any, ctx: any): any
	local direction = "column"
	if not Js.isNullish(props.direction) then
		local raw = tostring(props.direction)
		if raw == "row" or raw == "horizontal" then
			direction = "row"
		end
	end
	return P.stack(ctx.theme, {
		name = "Stack",
		direction = direction,
		gap = ctx.theme.space.md,
	}, ctx.renderList(props.children, ctx.scope))
end

return {
	name = "Stack",
	description = "Lays out children vertically or horizontally.",
	props = {
		{
			"children",
			{
				type = "array",
				items = { anyOf = Js.array(childUnion()) },
			},
			required = true,
			description = "Components to lay out in order.",
		},
		{
			"direction",
			Js.ordered({ type = "string", enum = Js.array({ "row", "column" }) }, { "type", "enum" }),
			description = "Stack direction: column (default) or row.",
		},
	},
	component = component,
}
