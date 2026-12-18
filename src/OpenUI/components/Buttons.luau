--!strict
-- Buttons: a wrapping row of Button components.

local Js = require("../lang/js")
local P = require("./primitives")

local function component(props: any, ctx: any): any
	local children = ctx.renderList(props.buttons)
	return P.stack(ctx.theme, {
		name = "Buttons",
		direction = "row",
		gap = ctx.theme.space.sm,
		align = "center",
		wrap = true,
	}, children)
end

return {
	name = "Buttons",
	description = "Horizontal row of buttons for quick actions or choices.",
	props = {
		{
			"buttons",
			Js.ordered({
				type = "array",
				items = { ["$ref"] = "#/$defs/Button" },
			}, { "type", "items" }),
			required = true,
			description = "Buttons to show in the row.",
		},
	},
	component = component,
}
