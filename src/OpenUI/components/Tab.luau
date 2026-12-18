--!strict
-- Tab: one labelled page inside Tabs; standalone it renders its children as a column.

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
	local theme = ctx.theme
	return P.stack(theme, {
		name = "Tab",
		direction = "column",
		gap = theme.space.md,
	}, ctx.renderList(props.children, ctx.scope))
end

return {
	name = "Tab",
	description = "One labelled page inside Tabs.",
	props = {
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Tab button text.",
		},
		{
			"children",
			{
				type = "array",
				items = { anyOf = Js.array(childUnion()) },
			},
			required = true,
			description = "Components shown when this tab is active.",
		},
	},
	component = component,
}
