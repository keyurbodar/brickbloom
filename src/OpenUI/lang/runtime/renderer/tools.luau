--!strict
-- Ported from react-lang 1.2.0 Renderer.tsx.

local Js = require("../../js")
local Mcp = require("../mcp")
local ToolProvider = require("../toolProvider")

-- What an app passes as a message's tool provider:
-- - a function map: `{ tool_name: async (args) => result }`
-- - an MCP client: any object with `callTool({ name, arguments })`
-- - null or undefined: no tools
export type ToolProviderInput = any

-- One tool provider per message: its identity never changes, so the query manager keeps its cached
-- results. Each call reads the app's provider through `read`, so a function map updated in place, a
-- new closure or a different provider object is used by the next fetch without a refetch.
local function createToolProvider(read: () -> any): any
	return {
		callTool = function(toolName: string, args: { [string]: any }): any
			local input = read()
			if Js.isNullish(input) then
				error(Js.Error("[openui] toolProvider is null"), 0)
			end
			-- MCP client — has callTool({ name, arguments }) returning MCP envelope
			local callTool = if type(input) == "table" then input.callTool else nil
			if type(callTool) == "function" then
				local result = callTool({ name = toolName, arguments = args })
				return Mcp.extractToolResult(result)
			end
			-- Function map — plain object of async functions
			local map = input
			local fn = if type(map) == "table" then map[toolName] else nil
			if not Js.truthy(fn) then
				error(ToolProvider.ToolNotFoundError(toolName, Js.keys(map)), 0)
			end
			return fn(args)
		end,
	}
end

return {
	createToolProvider = createToolProvider,
}
