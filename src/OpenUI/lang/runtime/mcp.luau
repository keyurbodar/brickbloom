--!strict
-- MCP utilities — type definitions and result extraction for MCP client integration.
--
-- The Renderer accepts an MCP client directly as `toolProvider`.
-- It detects the MCP client shape (has `callTool({ name, arguments })`) and
-- wraps responses with `extractToolResult` automatically.

local Js = require("../js")
local Json = require("../json")

-- Error thrown when an MCP tool call returns `isError: true`.
-- Preserves the raw error content from the MCP response for structured handling.
export type McpToolError = {
	name: string,
	message: string,
	toolErrorText: string?,
	[string]: any,
}

local McpToolError = {}
McpToolError.__index = McpToolError
McpToolError.__name = "McpToolError"
McpToolError.__tostring = function(self: any): string
	return self.message
end

function McpToolError.new(errorText: string?): any
	local text = if Js.truthy(errorText) then errorText else "Unknown error"
	local self = setmetatable({
		name = "McpToolError",
		message = "MCP tool error: " .. Js.String(text),
		toolErrorText = errorText,
	}, McpToolError)
	return self
end

setmetatable(McpToolError, {
	__call = function(_, errorText: string?): any
		return McpToolError.new(errorText)
	end,
})

-- `err instanceof McpToolError`
function McpToolError.is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == McpToolError
end

-- Minimal shape of an MCP Client — matches @modelcontextprotocol/sdk Client
-- without requiring it as a hard import. Users can pass any object that
-- implements these methods.
export type McpClientLike = {
	callTool: (params: { name: string, arguments: { [string]: any }? }, options: any?) -> any,
	close: (() -> any)?,
}

-- Extract the actual data from an MCP callTool result.
-- Prefers structuredContent (machine-readable JSON), falls back to parsing text content.
local function extractToolResult(result: any): any
	if Js.truthy(result.isError) then
		local content = result.content
		local parts = {}
		if not Js.isNullish(content) then
			for _, c in content do
				if Js.strictEquals(c.type, "text") then
					local text = c.text
					table.insert(parts, if Js.isNullish(text) then "" else Js.String(text))
				end
			end
		end
		local errorText = table.concat(parts, "\n")
		local finalText = if Js.truthy(errorText) then errorText else "Unknown error"
		error(McpToolError.new(finalText), 0)
	end

	-- Prefer structuredContent (JSON data, no parsing needed)
	if not Js.isNullish(result.structuredContent) then
		return result.structuredContent
	end

	-- Fall back to text content — try to parse as JSON
	local content = result.content
	local textParts: { string }? = nil
	if not Js.isNullish(content) then
		textParts = {}
		for _, c in content do
			if Js.strictEquals(c.type, "text") then
				local text = c.text
				table.insert(textParts :: { string }, if Js.isNullish(text) then "" else Js.String(text))
			end
		end
	end
	if textParts ~= nil and #textParts > 0 then
		local text = table.concat(textParts, "")
		local ok, parsed = pcall(Json.decode, text)
		if ok then
			return parsed
		end
		return text
	end

	return Js.null
end

return {
	McpToolError = McpToolError,
	extractToolResult = extractToolResult,
}
