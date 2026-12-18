--!strict
-- Col: one column descriptor for Table. Renders nothing on its own.

local function component(_props: any, _ctx: any): any
	return nil
end

return {
	name = "Col",
	description = "One table column: header label, inline cell data, or a row key.",
	props = {
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Column header text.",
		},
		{
			"data",
			{ type = "array" },
			description = "Cell values for this column when Table rows are not used.",
		},
		{
			"key",
			{ type = "string" },
			description = "Row object field name used when Table rows are supplied.",
		},
	},
	component = component,
}
