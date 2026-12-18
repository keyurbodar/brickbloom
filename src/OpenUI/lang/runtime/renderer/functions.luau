--!strict
-- Ported from react-lang 1.2.0 hooks/useOpenUIState.ts.

local Js = require("../../js")

export type RuntimeFunction = {
	description: string?,
	params: any,
	returns: any?,
	fn: (args: any) -> any,
}

-- Library functions: the schema's entries plus each `fn`, for the evaluator.
local function libraryFunctions(schema: any, functions: any): { [string]: any }
	local schemaFunctions = Js.coalesce(schema.functions, Js.object({}))
	local entries: { { any } } = Js.array({}) :: any
	for _, pair in Js.entries(schemaFunctions) do
		local name = pair[1]
		local s = pair[2]
		-- A hand-built library may list a function in its schema without an implementation
		local fn = nil
		if Js.truthy(functions) then
			local implementation = functions[name]
			if type(implementation) == "table" then
				fn = implementation.fn
			end
		end
		if Js.truthy(fn) then
			local merged = Js.clone(s)
			Js.set(merged, "fn", fn)
			table.insert(entries, Js.array({ name, merged }))
		end
	end
	return Js.fromEntries(entries)
end

return {
	libraryFunctions = libraryFunctions,
}
