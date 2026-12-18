--!strict
-- Card: inset titled container that groups related game information.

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
	local title = if not Js.isNullish(props.title) then tostring(props.title) else ""
	local renderedChildren = ctx.renderList(props.children, ctx.scope)

	local nodes: { any } = {
		P.text(theme, {
			name = "CardTitle",
			text = title,
			role = "heading",
			size = "md",
			color = theme.color.text,
		}),
	}
	if #renderedChildren > 0 then
		table.insert(nodes, P.divider(theme))
		table.insert(
			nodes,
			P.stack(theme, {
				name = "CardBody",
				direction = "column",
				gap = theme.space.sm,
			}, renderedChildren)
		)
	end

	return P.panel(
		theme,
		{
			name = "Card",
			fill = theme.color.surfaceAlt,
			stroke = theme.color.border,
			strokeThickness = theme.stroke.thin,
			radius = theme.radius.md,
			padding = theme.space.md,
			shadow = false,
		},
		P.stack(theme, {
			name = "CardContent",
			direction = "column",
			gap = theme.space.sm,
		}, nodes)
	)
end

return {
	name = "Card",
	description = "Titled inset container that groups related game information.",
	props = {
		{
			"title",
			{ type = "string" },
			required = true,
			description = "Card heading.",
		},
		{
			"children",
			{
				type = "array",
				items = { anyOf = Js.array(childUnion()) },
			},
			description = "Components shown inside the card.",
		},
	},
	component = component,
}
