--!strict
-- Ported from react-lang 1.2.0 responseBundle.ts.

local Js = require("../../js")
local Json = require("../../json")
local Message = require("../../message")

-- OpenUI Cloud writes its scripts after the program: `]]>openui:scripts {"count":1}`, then
-- `[{"name":"sales_total","code":"async ({ tools }) => …"}]`. This file cuts that section out;
-- parseMessage reads the rest (content, attributes, end).
local SCRIPTS = "]]>openui:scripts"
local CONTENT_PREFIX = "]]>openui:content"
local MESSAGE_PREFIX = "]]>openui:"

export type Scripts = {
	names: { [string]: boolean },
	revision: string,
}

export type ResponseBundle = {
	program: string,
	scripts: { [string]: boolean },
	complete: boolean,
	isBundle: boolean,
	error: string?,
	scriptRevision: string?,
}

local function stripTrailingNewline(s: string): string
	if string.sub(s, -1) ~= "\n" then
		return s
	end
	if string.sub(s, -2, -2) == "\r" then
		return string.sub(s, 1, -3)
	end
	return string.sub(s, 1, -2)
end

-- CONTENT_LINE = /^\]\]>openui:content(?:\?.*)?\r?$(\n?)/m
-- Returns the capture group ("\n" or "") for the first matching line, or nil when none matches.
local function contentLineNewline(text: string): string?
	local n = #text
	local i = 1
	while i <= n do
		local prefixEnd = i + #CONTENT_PREFIX - 1
		if prefixEnd <= n and string.sub(text, i, prefixEnd) == CONTENT_PREFIX then
			local after = prefixEnd + 1
			local newline = string.find(text, "\n", after, true)
			local lineEnd = if newline ~= nil then newline - 1 else n
			local rest = string.sub(text, after, lineEnd)
			local valid = string.sub(rest, 1, 1) == "?" or rest == "" or rest == "\r"
			if valid then
				return if newline ~= nil then "\n" else ""
			end
		end
		local newline = string.find(text, "\n", i, true)
		if newline == nil then
			break
		end
		i = newline + 1
	end
	return nil
end

-- BARE_SCRIPTS = /^\]\]>openui:scripts(?=\?|\r?$)/gm -> "$& "
-- A scripts line without its JSON would read as a message marker; keep it in the content.
local function replaceBareScripts(text: string): string
	local out: { string } = {}
	local last = 1
	local i = 1
	local n = #text
	while i <= n do
		local prefixEnd = i + #SCRIPTS - 1
		if prefixEnd <= n and string.sub(text, i, prefixEnd) == SCRIPTS then
			local after = prefixEnd + 1
			local matched = false
			if string.sub(text, after, after) == "?" then
				matched = true
			else
				local newline = string.find(text, "\n", after, true)
				local lineEnd = if newline ~= nil then newline - 1 else n
				local rest = string.sub(text, after, lineEnd)
				matched = rest == "" or rest == "\r"
			end
			if matched then
				table.insert(out, string.sub(text, last, prefixEnd))
				table.insert(out, " ")
				last = prefixEnd + 1
			end
		end
		local newline = string.find(text, "\n", i, true)
		if newline == nil then
			break
		end
		i = newline + 1
	end
	table.insert(out, string.sub(text, last))
	return table.concat(out)
end

-- Markers inside DSL/JSON strings are ordinary content.
local function markerIndex(text: string): number?
	if string.find(text, "]]>", 1, true) == nil then
		return nil -- plain DSL: skip the character walk
	end
	local quote = ""
	local escaped = false
	local i = 1
	local n = #text
	while i <= n do
		local c = string.sub(text, i, i)
		if quote ~= "" then
			if escaped then
				escaped = false
			elseif c == "\\" then
				escaped = true
			elseif c == quote then
				quote = ""
			end
		elseif c == "#" or (c == "/" and string.sub(text, i + 1, i + 1) == "/") then
			local newline = string.find(text, "\n", i, true)
			if newline == nil then
				return nil
			end
			i = newline
		elseif c == '"' or c == "'" then
			quote = c
		elseif string.sub(text, i, i + 2) == "]]>" then
			return i
		end
		i += 1
	end
	return nil
end

local function isSafeInteger(value: any): boolean
	return type(value) == "number" and Js.isInteger(value) and math.abs(value) <= 9007199254740991
end

local function readScripts(header: string, payload: string): Scripts?
	local ok, result = pcall(function(): Scripts?
		local headerValue = Json.decode(header)
		local count = if type(headerValue) == "table" and headerValue ~= Js.null
			then headerValue.count
			else nil
		local values = Json.decode(payload)
		if not Js.isArray(values) or not isSafeInteger(count) or count ~= #values then
			return nil
		end
		local names: { [string]: boolean } = {}
		for _, script in ipairs(values) do
			if not Js.truthy(script) then
				return nil
			end
			local name = if type(script) == "table" then script.name else nil
			local code = if type(script) == "table" then script.code else nil
			if
				not Js.strictEquals(Js.typeof(name), "string")
				or not Js.truthy(name)
				or not Js.strictEquals(Js.typeof(code), "string")
				or names[name] ~= nil
			then
				return nil
			end
			names[name] = true
		end
		local mapped: { any } = Js.array({}) :: any
		for _, script in ipairs(values) do
			table.insert(mapped, Js.ordered({ name = script.name, code = script.code }, { "name", "code" }))
		end
		table.sort(mapped, function(a: any, b: any): boolean
			return Js.localeCompare(a.name, b.name) < 0
		end)
		local revision = Json.encode(mapped)
		return { names = names, revision = revision }
	end)
	if not ok then
		return nil
	end
	return result
end

-- Reads an OpenUI Cloud response: a stored message (see parseMessage) plus its scripts section.
local function parseResponseBundle(response: string?, streaming: boolean): ResponseBundle
	local text = Js.coalesce(response, "")
	-- Streaming optimization: without a `]]>` marker the text is plain content with no
	-- content/scripts/end sections (the same result the full scan below returns), unless a
	-- still-streaming final line is an unfinished `]]>openui:` marker that parseMessage holds back.
	if string.find(text, "]]>", 1, true) == nil then
		local safe = true
		if Js.truthy(streaming) and #text > 0 then
			local n = #text
			local start = math.max(1, n - #MESSAGE_PREFIX + 1)
			local nl = string.find(text, "\n", start, true)
			local last: string? = nil
			if nl ~= nil then
				last = string.sub(text, nl + 1)
			elseif n < #MESSAGE_PREFIX then
				last = text
			else
				last = nil
			end
			if
				last ~= nil
				and last ~= ""
				and #last < #MESSAGE_PREFIX
				and string.sub(MESSAGE_PREFIX, 1, #last) == last
			then
				safe = false
			end
		end
		if safe then
			return {
				program = text,
				scripts = {},
				complete = true,
				isBundle = false,
			}
		end
	end
	-- Framed once a content line is in. A line still streaming does not count yet.
	local line = contentLineNewline(text)
	local framed = line ~= nil and (not Js.truthy(streaming) or line == "\n")
	local parsed = Message.parseMessage(replaceBareScripts(text), { streaming = streaming })
	local content = parsed.content
	local endFlag = Js.truthy(parsed["end"])
	local program = content
	-- The scripts section is the first marker in the winning content, as Cloud writes it.
	local section = false
	local scripts: Scripts? = nil
	local at = markerIndex(program)
	if at ~= nil and string.sub(program, at, at + #SCRIPTS - 1) == SCRIPTS then
		section = true
		local newline = string.find(program, "\n", at, true)
		-- `to` is the 0-based exclusive end of the payload, which is also a Lua inclusive end index.
		local to = #program
		if newline ~= nil then
			local nextMarker = markerIndex(string.sub(program, newline + 1))
			if nextMarker ~= nil then
				to = newline + nextMarker - 1
			end
			scripts = readScripts(
				string.sub(program, at + #SCRIPTS, newline - 1),
				string.sub(program, newline + 1, to)
			)
		end
		-- The newline before the section belongs to its marker (spec 7.2), unless the program is empty.
		local before = if at > 1 then stripTrailingNewline(string.sub(program, 1, at - 1)) else ""
		local after = string.sub(program, to + 1)
		program = if after ~= "" then before .. "\n" .. after else before
	end

	if not framed and not section and not endFlag then
		local errorValue: string? = nil
		return {
			program = program,
			scripts = {},
			complete = true,
			isBundle = false,
			error = errorValue,
		}
	end
	local errorValue: string? = if section and scripts == nil then "Invalid scripts bundle" else nil
	return {
		program = program,
		scripts = if scripts ~= nil then scripts.names else {},
		-- The end line only says the response is finished, so a stored message renders without one.
		-- While streaming, a framed response is complete at its end line.
		complete = errorValue == nil and (endFlag or not Js.truthy(streaming) or not framed),
		isBundle = true,
		error = if Js.truthy(streaming) then nil else errorValue,
		scriptRevision = if scripts ~= nil and next(scripts.names) ~= nil then scripts.revision else nil,
	}
end

return {
	parseResponseBundle = parseResponseBundle,
}
