--!strict
-- Standard error thrown when a tool name is not found in a function-map ToolProvider.
-- Used by Renderer's inline normalization to give clear error messages.

local Js = require("../js")

export type ToolNotFoundError = {
	name: string,
	message: string,
	toolName: string,
	availableTools: { string },
	[string]: any,
}

local ToolNotFoundError = {}
ToolNotFoundError.__index = ToolNotFoundError
ToolNotFoundError.__name = "ToolNotFoundError"
ToolNotFoundError.__tostring = function(self: any): string
	return self.message
end

function ToolNotFoundError.new(toolName: string, availableTools: { string }?): any
	local tools: any = availableTools
	if Js.isNullish(tools) then
		tools = Js.array({})
	end
	local joined = table.concat(tools :: { string }, ", ")
	local available = if Js.truthy(joined) then joined else "(none)"
	local self = setmetatable({
		name = "ToolNotFoundError",
		message = '[openui] No handler for tool "' .. Js.String(toolName) .. '". Available: ' .. available,
		toolName = toolName,
		availableTools = tools,
	}, ToolNotFoundError)
	return self
end

setmetatable(ToolNotFoundError, {
	__call = function(_, toolName: string, availableTools: { string }?): any
		return ToolNotFoundError.new(toolName, availableTools)
	end,
})

-- `err instanceof ToolNotFoundError`
function ToolNotFoundError.is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == ToolNotFoundError
end

return {
	ToolNotFoundError = ToolNotFoundError,
}
