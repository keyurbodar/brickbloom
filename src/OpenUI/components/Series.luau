--!strict
-- Series: one named data series for BarChart and LineChart. Renders nothing on its own.

local function component(_props: any, _ctx: any): any
	return nil
end

return {
	name = "Series",
	description = "One named data series for BarChart or LineChart.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Series legend name.",
		},
		{
			"values",
			{
				type = "array",
				items = { type = "number" },
			},
			required = true,
			description = "Numbers aligned with the chart labels.",
		},
	},
	component = component,
}
