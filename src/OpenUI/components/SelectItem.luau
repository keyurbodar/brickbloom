--!strict
-- SelectItem: one option in a Select (value stored, label shown).

local Js = require("../lang/js")
local P = require("./primitives")

local function component(props: any, ctx: any): any
	local label = props.label
	if label == nil or label == Js.null then
		label = props.value
	end
	if label == nil or label == Js.null then
		label = ""
	end
	return P.text(ctx.theme, {
		name = "SelectItem",
		text = tostring(label),
		role = "body",
		size = "sm",
	})
end

return {
	name = "SelectItem",
	description = "One option in a Select: machine value plus shown label.",
	props = {
		{
			"value",
			{ type = "string" },
			required = true,
			description = "Option value stored in the field.",
		},
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Text shown to the player.",
		},
	},
	component = component,
}
