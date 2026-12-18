--!strict
-- The OpenUI message protocol (spec section 7): marker lines around a stored response,
-- e.g. `]]>openui:content?library=x`, `]]>openui:context`, `]]>openui:end`.

local Js = require("./js")
local Json = require("./json")

local PREFIX = "]]>openui:"
local CONTENT_PREFIX = PREFIX .. "content"

local function stripTrailingCr(s: string): string
	if string.sub(s, -1) == "\r" then
		return string.sub(s, 1, -2)
	end
	return s
end

local function startsWith(s: string, prefix: string): boolean
	return #s >= #prefix and string.sub(s, 1, #prefix) == prefix
end

-- Same bytes as URLSearchParams, which React Native only partly implements.
local function encodeURIComponent(s: string): string
	local parts: { string } = {}
	for i = 1, #s do
		local b = string.byte(s, i) :: number
		local unreserved = (b >= 48 and b <= 57) -- 0-9
			or (b >= 65 and b <= 90) -- A-Z
			or (b >= 97 and b <= 122) -- a-z
			or b == 45 -- -
			or b == 95 -- _
			or b == 46 -- .
			or b == 42 -- *
		if unreserved then
			table.insert(parts, string.sub(s, i, i))
		elseif b == 32 then
			table.insert(parts, "+")
		else
			-- !'()~ are not escaped by encodeURIComponent, but URLSearchParams escapes them.
			table.insert(parts, string.format("%%%02X", b))
		end
	end
	return table.concat(parts)
end

local function hexValue(c: string): number?
	if c >= "0" and c <= "9" then
		return string.byte(c) - 48
	elseif c >= "a" and c <= "f" then
		return string.byte(c) - 87
	elseif c >= "A" and c <= "F" then
		return string.byte(c) - 55
	end
	return nil
end

local function decodeURIComponent(s: string): string?
	local out: { string } = {}
	local i = 1
	local n = #s
	while i <= n do
		local c = string.sub(s, i, i)
		if c == "%" then
			local hi = hexValue(string.sub(s, i + 1, i + 1))
			local lo = hexValue(string.sub(s, i + 2, i + 2))
			if hi == nil or lo == nil then
				return nil
			end
			table.insert(out, string.char(hi * 16 + lo))
			i += 3
		else
			table.insert(out, c)
			i += 1
		end
	end
	local result = table.concat(out)
	if utf8.len(result) == nil then
		return nil
	end
	return result
end

local function decode(s: string): string
	local replaced = string.gsub(s, "%+", " ")
	local decoded = decodeURIComponent(replaced)
	return if decoded ~= nil then decoded else s
end

local function readAttributes(query: string?): Js.Object
	local out = Js.object({})
	local q = query or ""
	local start = 1
	while true do
		local amp = string.find(q, "&", start, true)
		local pair = if amp then string.sub(q, start, amp - 1) else string.sub(q, start)
		local eq = string.find(pair, "=", 1, true)
		local key: string
		local value: string
		if eq then
			key = decode(string.sub(pair, 1, eq - 1))
			value = decode(string.sub(pair, eq + 1))
		else
			key = decode(pair)
			value = ""
		end
		if Js.truthy(key) then
			Js.set(out, key, value)
		end
		if not amp then
			break
		end
		start = amp + 1
	end
	return out
end

local function splitLines(text: string): { any }
	local lines: { any } = Js.array({})
	local start = 1
	while true do
		local nl = string.find(text, "\n", start, true)
		if not nl then
			table.insert(lines, string.sub(text, start))
			break
		end
		table.insert(lines, string.sub(text, start, nl - 1))
		start = nl + 1
	end
	return lines
end

-- raw.replace(RETRY, "$1\n"), RETRY = /([^\n])(?=\]\]>openui:content(?:\?|\r?\n|$))/g
local function insertRetryNewlines(raw: string): string
	local parts: { string } = {}
	local i = 1
	local n = #raw
	while i <= n do
		local c = string.sub(raw, i, i)
		if c ~= "\n" and string.sub(raw, i + 1, i + #CONTENT_PREFIX) == CONTENT_PREFIX then
			local afterPos = i + 1 + #CONTENT_PREFIX
			local after = string.sub(raw, afterPos, afterPos)
			local followed = after == ""
				or after == "?"
				or after == "\n"
				or (after == "\r" and string.sub(raw, afterPos + 1, afterPos + 1) == "\n")
			if followed then
				table.insert(parts, c)
				table.insert(parts, "\n")
				i += 1
				continue
			end
		end
		table.insert(parts, c)
		i += 1
	end
	return table.concat(parts)
end

-- RETRY_CUT = /[^\n](\]\]>[a-z:]*)$/ -> { index: 0-based index of the char, group: "]]>..." }
local function matchRetryCut(text: string): { index: number, group: string }?
	local n = #text
	for p = 1, n do
		local c = string.sub(text, p, p)
		if c ~= "\n" and string.sub(text, p + 1, p + 3) == "]]>" then
			local suffix = string.sub(text, p + 4)
			if string.match(suffix, "^[a-z:]*$") then
				return { index = p - 1, group = string.sub(text, p + 1) }
			end
		end
	end
	return nil
end

local function matchMarker(line: string): (string?, string?)
	local clean = stripTrailingCr(line)
	if string.sub(clean, 1, #PREFIX) ~= PREFIX then
		return nil, nil
	end
	local rest = string.sub(clean, #PREFIX + 1)
	local q = string.find(rest, "?", 1, true)
	local kind: string
	local query: string
	if q then
		kind = string.sub(rest, 1, q - 1)
		query = string.sub(rest, q + 1)
	else
		kind = rest
		query = ""
	end
	if not string.match(kind, "^[a-z]+$") then
		return nil, nil
	end
	return kind, query
end

local function message(content: string, context: any, attributes: Js.Object, ended: boolean): any
	return Js.ordered({
		content = content,
		context = context,
		attributes = attributes,
		["end"] = ended,
	}, { "content", "context", "attributes", "end" })
end

-- Splits a stored message into its content, context, attributes and end flag.
local function parseMessage(raw: string, options: { streaming: boolean }?): any
	local streaming = options ~= nil and Js.truthy(options.streaming)
	-- No marker: all content, except a streaming last line that may still become one
	if not string.find(raw, "]]>", 1, true) then
		local nlPos = string.find(raw, "\n[^\n]*$")
		local nl = if nlPos then nlPos - 1 else -1 -- JS lastIndexOf, 0-based
		local last = string.sub(raw, nl + 2)
		local held = streaming and last ~= "" and startsWith(PREFIX, last)
		local content = raw
		if held then
			local endIndex = math.max(nl, 0) -- JS slice(0, endIndex) length
			content = stripTrailingCr(string.sub(raw, 1, endIndex))
		end
		return message(content, Js.null, Js.object({}), false)
	end
	local text = insertRetryNewlines(raw)
	if streaming then
		local cut = matchRetryCut(text)
		if cut and startsWith(CONTENT_PREFIX, cut.group) then
			text = string.sub(text, 1, cut.index + 1)
		end
	end
	local lines = splitLines(text)
	local last = lines[#lines]
	local held = streaming and last ~= "" and (startsWith(last, PREFIX) or startsWith(PREFIX, last))
	if held then
		table.remove(lines)
	end

	local sections: { any } = {
		{ kind = nil, attributes = Js.object({}), lines = Js.array({}) },
	}
	-- The newline (and its `\r`) before a marker is not part of the body.
	local function close()
		local body = sections[#sections].lines
		if #body > 0 then
			body[#body] = stripTrailingCr(body[#body])
		end
	end
	local endAt = 0 -- 1-based index of the last section, 0 when no end marker
	for i, line in lines do
		local kind, query = matchMarker(line)
		if kind == nil then
			table.insert(sections[#sections].lines, line)
			continue
		end
		close()
		if kind == "end" then
			endAt = #sections
			if i == #lines - 1 and lines[i + 1] == "" then
				break
			end
			continue
		end
		table.insert(sections, {
			kind = kind,
			attributes = readAttributes(query),
			lines = Js.array({}),
		})
	end
	if held then
		close()
	end

	-- Last content wins; text before the first marker is content only when there is none.
	local win = 1
	for i, section in sections do
		if section.kind == "content" then
			win = i
		end
	end
	local ctx = 0
	for i, section in sections do
		if section.kind == "context" then
			ctx = i
		end
	end
	local context: any = Js.null
	if ctx > win then
		context = table.concat(sections[ctx].lines, "\n")
	end
	if type(context) == "string" then
		local ok, parsed = pcall(Json.decode, context)
		if ok then
			context = parsed
		end
	end
	local winner = sections[win]
	-- Like context, an `end` before the winning content belongs to an earlier attempt.
	local ended = endAt >= win
	return message(table.concat(winner.lines, "\n"), context, winner.attributes, ended)
end

-- Writes a stored message with its marker lines.
local function buildMessage(
	input: { content: string, context: any?, attributes: Js.Object?, ["end"]: boolean? }
): string
	local content = input.content
	local context = input.context
	local endFlag = input["end"]
	local attributes = input.attributes
	if Js.isNullish(attributes) then
		attributes = Js.object({})
	end
	local pairsList: { string } = {}
	for _, entry in Js.entries(attributes) do
		local key = Js.String(entry[1])
		local value = Js.String(entry[2])
		table.insert(pairsList, encodeURIComponent(key) .. "=" .. encodeURIComponent(value))
	end
	local query = table.concat(pairsList, "&")
	local out = PREFIX .. "content" .. (if Js.truthy(query) then "?" .. query else "") .. "\n" .. content
	if not Js.isNullish(context) then
		local contextText = if type(context) == "string" then context else Json.encode(context)
		out = out .. "\n" .. PREFIX .. "context\n" .. contextText
	end
	return if Js.truthy(endFlag) then out .. "\n" .. PREFIX .. "end" else out
end

return {
	parseMessage = parseMessage,
	buildMessage = buildMessage,
}
