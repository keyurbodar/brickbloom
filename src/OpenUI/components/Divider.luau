--!strict
-- Divider: horizontal rule separating groups of content.

local P = require("./primitives")

local function component(_props: any, ctx: any): any
	return P.divider(ctx.theme)
end

return {
	name = "Divider",
	description = "Thin horizontal divider separating groups of content.",
	props = {},
	component = component,
}
