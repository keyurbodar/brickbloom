--!strict
-- Title: large display heading with an optional supporting subtitle.

local Js = require("../lang/js")
local P = require("./primitives")

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local text = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local subtitle = if not Js.isNullish(props.subtitle) then tostring(props.subtitle) else ""

	local nodes: { any } = {
		P.text(theme, {
			name = "Title",
			text = text,
			role = "display",
			size = "xxl",
			color = theme.color.text,
		}),
	}
	if subtitle ~= "" then
		table.insert(
			nodes,
			P.text(theme, {
				name = "TitleSubtitle",
				text = subtitle,
				role = "body",
				size = "md",
				color = theme.color.textMuted,
			})
		)
	end

	return P.stack(theme, {
		name = "TitleBlock",
		direction = "column",
		gap = theme.space.xs,
	}, nodes)
end

return {
	name = "Title",
	description = "Large display heading for the top of a panel or section, with optional subtitle.",
	props = {
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Heading text.",
		},
		{
			"subtitle",
			{ type = "string" },
			description = "Short supporting line under the heading.",
		},
	},
	component = component,
}
