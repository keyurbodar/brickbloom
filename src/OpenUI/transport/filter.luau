--!strict
-- Server-side text filtering for OpenUI Lang.
--
-- Roblox requires player-visible text from outside sources to pass through
-- TextService:FilterStringAsync. Filtering the raw program would corrupt its
-- syntax, so this module filters the decoded string literals and re-encodes
-- them as valid OpenUI string literals, leaving everything else byte-identical.
--
-- Which literals are filtered:
--   * Filtered: ordinary string literal values used by component props,
--     numbers/booleans/state/action arguments, query/mutation argument and
--     default values, @ToAssistant messages, @Set values, custom action args.
--   * Not filtered:
--       - the first string argument of Query(...) and Mutation(...) (tool names);
--       - object keys (`{ "key": ... }`), member-access field names (`a."key"`),
--         and direct string keys in index brackets (`o["key"]`);
--       - @Each's loop variable name, @Filter's field/operator, and @Sort's
--         field/direction, which the runtime needs verbatim;
--       - the URL argument of @OpenUrl(...): an open_url event carries structured
--         host configuration, not player-visible display text, and filtering it
--         would corrupt the URL (e.g. insert "###") and break navigation;
--       - identifiers, component names, state names ($x), action names (@Name),
--         numbers, punctuation, comments, prose and code fences, which are not
--         string literal tokens at all.
--
-- The actual Roblox TextService call is injected as `filterBatch`:
--   Filter.program(text, filterBatch) -> string
--   Filter.stream(filterBatch) -> streamer (:push(chunk) -> string, :finish() -> string)
--   Filter.roblox(player, textService?, audience?) -> filterBatch

local Lexer = require("../lang/parser/lexer")
local Tokens = require("../lang/parser/tokens")
local T = Tokens.T

export type FilterBatch = (values: { string }) -> { string }
export type Streamer = {
	push: (self: Streamer, chunk: string) -> string,
	finish: (self: Streamer) -> string,
}

local PLACEHOLDER = "###"

local function encodeString(value: string): string
	local escapes: { [string]: string } = {
		['"'] = '\\"',
		["\\"] = "\\\\",
		["\b"] = "\\b",
		["\f"] = "\\f",
		["\n"] = "\\n",
		["\r"] = "\\r",
		["\t"] = "\\t",
	}
	return '"'
		.. string.gsub(value, '[%c"\\]', function(c: string): string
			local escaped = escapes[c]
			if escaped ~= nil then
				return escaped
			end
			return string.format("\\u%04x", string.byte(c))
		end)
		.. '"'
end

-- Find the exact source span of every string literal in `text`, in the same
-- order the lexer emits T.Str tokens. Spans are 0-based `{ start, stop }`, with
-- `stop` exclusive (so the literal source is string.sub(text, start + 1, stop)).
local function scanStringSpans(text: string): { { start: number, stop: number } }
	local spans: { { start: number, stop: number } } = {}
	local n = #text
	local i = 0
	while i < n do
		local c = string.sub(text, i + 1, i + 1)
		if c == '"' then
			local start = i
			i += 1
			while i < n do
				local cc = string.sub(text, i + 1, i + 1)
				if cc == "\\" then
					i += 2
				elseif cc == '"' then
					i += 1
					break
				else
					i += 1
				end
			end
			local stop = math.min(i, n)
			table.insert(spans, { start = start, stop = stop })
			i = stop
		elseif c == "'" then
			local start = i
			i += 1
			while i < n do
				local cc = string.sub(text, i + 1, i + 1)
				if cc == "\\" then
					i += 1
					if i < n then
						i += 1
					end
				elseif cc == "'" then
					i += 1
					break
				else
					i += 1
				end
			end
			local stop = math.min(i, n)
			table.insert(spans, { start = start, stop = stop })
			i = stop
		elseif c == "#" then
			while i < n and string.sub(text, i + 1, i + 1) ~= "\n" do
				i += 1
			end
		elseif c == "/" and i + 1 < n and string.sub(text, i + 2, i + 2) == "/" then
			while i < n and string.sub(text, i + 1, i + 1) ~= "\n" do
				i += 1
			end
		else
			i += 1
		end
	end
	return spans
end

local function nextNonNewline(tokens: { any }, from: number): number?
	local j = from
	while j <= #tokens do
		if tokens[j].t ~= T.Newline then
			return j
		end
		j += 1
	end
	return nil
end

local function prevNonNewline(tokens: { any }, from: number): number?
	local j = from
	while j >= 1 do
		if tokens[j].t ~= T.Newline then
			return j
		end
		j -= 1
	end
	return nil
end

local function endsValue(tt: number): boolean
	return tt == T.Ident
		or tt == T.Type
		or tt == T.StateVar
		or tt == T.Str
		or tt == T.Num
		or tt == T.True
		or tt == T.False
		or tt == T.Null
		or tt == T.RParen
		or tt == T.RBrack
		or tt == T.RBrace
		or tt == T.BuiltinCall
end

-- Mark string literals that are direct leading arguments at the given 0-based
-- argument positions of a call starting at token `callIndex`.
local function markLeadingStringArgs(
	tokens: { any },
	callIndex: number,
	wantedArgs: { [number]: boolean },
	verbatim: { [number]: boolean }
)
	local paren = nextNonNewline(tokens, callIndex + 1)
	if paren == nil or tokens[paren].t ~= T.LParen then
		return
	end
	local stack: { string } = { "paren" }
	local argIndex = 0
	local expectStart = true
	local j = paren + 1
	while j <= #tokens do
		local tt = tokens[j].t
		if tt == T.EOF then
			break
		end
		if tt == T.Newline then
			j += 1
			continue
		end
		if #stack == 1 then
			if tt == T.RParen then
				break
			end
			if tt == T.Comma then
				argIndex += 1
				expectStart = true
				j += 1
				continue
			end
			if expectStart then
				if wantedArgs[argIndex] and tt == T.Str then
					verbatim[j] = true
				end
				expectStart = false
			end
		end
		if tt == T.LParen then
			table.insert(stack, "paren")
		elseif tt == T.LBrack then
			table.insert(stack, "brack")
		elseif tt == T.LBrace then
			table.insert(stack, "brace")
		elseif tt == T.RParen or tt == T.RBrack or tt == T.RBrace then
			if #stack > 1 then
				table.remove(stack)
			end
		end
		j += 1
	end
end

-- Token indices whose T.Str token must stay verbatim.
local function computeVerbatimStrings(tokens: { any }): { [number]: boolean }
	local verbatim: { [number]: boolean } = {}

	-- Tool names and structured call metadata.
	local builtinMetadata: { [string]: { [number]: boolean } } = {
		OpenUrl = { [0] = true },
		Each = { [1] = true }, -- varName
		Sort = { [1] = true, [2] = true }, -- field, direction
		Filter = { [1] = true, [2] = true }, -- field, operator
	}
	for i, tok in ipairs(tokens) do
		if tok.t == T.Type and (tok.v == "Query" or tok.v == "Mutation") then
			local paren = nextNonNewline(tokens, i + 1)
			if paren ~= nil and tokens[paren].t == T.LParen then
				local arg = nextNonNewline(tokens, paren + 1)
				if arg ~= nil and tokens[arg].t == T.Str then
					verbatim[arg] = true
				end
			end
		elseif tok.t == T.BuiltinCall then
			local wanted = builtinMetadata[tok.v]
			if wanted ~= nil then
				markLeadingStringArgs(tokens, i, wanted, verbatim)
			end
		end
	end

	-- Member-access field names: a string literal after `.`.
	for i, tok in ipairs(tokens) do
		if tok.t == T.Dot then
			local field = nextNonNewline(tokens, i + 1)
			if field ~= nil and tokens[field].t == T.Str then
				verbatim[field] = true
			end
		end
	end

	-- Object keys (`"key": value`) and string keys in index brackets (`o["key"]`).
	local stack: { { kind: string, ternary: number } } = { { kind = "root", ternary = 0 } }
	for i, tok in ipairs(tokens) do
		local tt = tok.t
		if tt == T.LParen then
			table.insert(stack, { kind = "paren", ternary = 0 })
		elseif tt == T.LBrack then
			local prev = prevNonNewline(tokens, i - 1)
			local isIndex = prev ~= nil and endsValue(tokens[prev].t)
			table.insert(stack, { kind = if isIndex then "index" else "brack", ternary = 0 })
		elseif tt == T.LBrace then
			table.insert(stack, { kind = "brace", ternary = 0 })
		elseif tt == T.RParen or tt == T.RBrack or tt == T.RBrace then
			local want = if tt == T.RParen then "paren" elseif tt == T.RBrack then "brack" else "brace"
			if #stack > 1 then
				local kind = stack[#stack].kind
				if kind == want or (tt == T.RBrack and kind == "index") then
					table.remove(stack)
				end
			end
		elseif tt == T.Question then
			stack[#stack].ternary += 1
		elseif tt == T.Colon then
			local top = stack[#stack]
			if top.ternary > 0 then
				top.ternary -= 1
			end
		elseif tt == T.Str then
			local top = stack[#stack]
			if top.kind == "index" then
				verbatim[i] = true
			elseif top.kind == "brace" and top.ternary == 0 then
				local after = nextNonNewline(tokens, i + 1)
				if after ~= nil and tokens[after].t == T.Colon then
					verbatim[i] = true
				end
			end
		end
	end

	return verbatim
end

local function program(text: string, filterBatch: FilterBatch): string
	local tokens = Lexer.tokenize(text)
	local spans = scanStringSpans(text)
	local verbatim = computeVerbatimStrings(tokens)

	local values: { string } = {}
	local placements: { { span: { start: number, stop: number }, valueIndex: number } } = {}
	local spanIndex = 0
	for i, tok in ipairs(tokens) do
		if tok.t == T.Str then
			spanIndex += 1
			local span = spans[spanIndex]
			if span ~= nil and not verbatim[i] then
				local value = tok.v
				local decoded = if type(value) == "string" then value else tostring(value)
				table.insert(values, decoded)
				table.insert(placements, { span = span, valueIndex = #values })
			end
		end
	end

	local filtered = filterBatch(values)
	if type(filtered) ~= "table" then
		filtered = {} :: any
	end
	local count = #filtered
	local safe = count == #values
	if safe then
		for i = 1, #values do
			if type(filtered[i]) ~= "string" then
				safe = false
				break
			end
		end
	end
	if not safe then
		local placeholders: { string } = {}
		for i = 1, #values do
			placeholders[i] = PLACEHOLDER
		end
		filtered = placeholders :: any
	end

	if #placements == 0 then
		return text
	end

	local out: { string } = {}
	local pos = 1
	for _, placement in placements do
		local span = placement.span
		table.insert(out, string.sub(text, pos, span.start))
		table.insert(out, encodeString(filtered[placement.valueIndex] :: string))
		pos = span.stop + 1
	end
	table.insert(out, string.sub(text, pos))
	return table.concat(out)
end

local function charAt(text: string, index: number): string
	return string.sub(text, index + 1, index + 1)
end

-- Return the length in bytes of the longest prefix that ends at a completed
-- statement boundary. Statement completion follows section 1.4: a newline at
-- bracket depth 0 outside a string/comment ends a statement unless a ternary is
-- open or the next line's first non-whitespace character is `?` (and that
-- character must have arrived). Fence lines are ordinary depth-0 lines.
local function completedPrefixLength(buffer: string): number
	local n = #buffer
	local i = 0
	local depth = 0
	local ternary = 0
	local inString: string? = nil
	local lastBoundary = 0

	while i < n do
		if inString ~= nil then
			local c = charAt(buffer, i)
			if c == "\\" then
				i += 2
			elseif c == inString then
				inString = nil
				i += 1
			else
				i += 1
			end
			continue
		end

		local c = charAt(buffer, i)
		if c == " " or c == "\t" or c == "\r" then
			i += 1
		elseif c == '"' or c == "'" then
			inString = c
			i += 1
		elseif c == "#" then
			while i < n and charAt(buffer, i) ~= "\n" do
				i += 1
			end
		elseif c == "/" and charAt(buffer, i + 1) == "/" then
			while i < n and charAt(buffer, i) ~= "\n" do
				i += 1
			end
		elseif c == "\n" then
			if depth == 0 and ternary == 0 then
				local j = i + 1
				while j < n do
					local nextC = charAt(buffer, j)
					if nextC == " " or nextC == "\t" or nextC == "\r" or nextC == "\n" then
						j += 1
					else
						break
					end
				end
				if j < n and charAt(buffer, j) ~= "?" then
					lastBoundary = i + 1
				end
			end
			i += 1
		elseif c == "(" or c == "[" or c == "{" then
			depth += 1
			i += 1
		elseif c == ")" or c == "]" or c == "}" then
			if depth > 0 then
				depth -= 1
			end
			i += 1
		elseif c == "?" then
			if depth == 0 then
				ternary += 1
			end
			i += 1
		elseif c == ":" then
			if depth == 0 and ternary > 0 then
				ternary -= 1
			end
			i += 1
		else
			i += 1
		end
	end

	return lastBoundary
end

local function stream(filterBatch: FilterBatch): Streamer
	local buffer = ""

	local function push(_self: Streamer, chunk: string): string
		buffer ..= chunk
		local boundary = completedPrefixLength(buffer)
		if boundary <= 0 then
			return ""
		end
		local complete = string.sub(buffer, 1, boundary)
		buffer = string.sub(buffer, boundary + 1)
		return program(complete, filterBatch)
	end

	local function finish(_self: Streamer): string
		if buffer == "" then
			return ""
		end
		local rest = buffer
		buffer = ""
		return program(rest, filterBatch)
	end

	local streamer: Streamer = {
		push = push,
		finish = finish,
	}
	return streamer
end

local function getTextService(textService: any?): any
	if textService ~= nil then
		return textService
	end
	local env = getfenv() :: any
	local gameInstance: any = env.game
	if gameInstance == nil then
		gameInstance = (_G :: any).game
	end
	return gameInstance:GetService("TextService")
end

local SEPARATOR = "\n\u{1F}\n"

local function splitJoined(value: string, separator: string): { string }
	local parts: { string } = {}
	local pos = 1
	while true do
		local first, last = string.find(value, separator, pos, true)
		if first == nil then
			table.insert(parts, string.sub(value, pos))
			break
		end
		table.insert(parts, string.sub(value, pos, first - 1))
		pos = (last :: number) + 1
	end
	return parts
end

-- `audience`: "user" (default) for text only this player sees, such as their answer panel;
-- "broadcast" for text other players can see, such as a sign in the world (stricter).
local function roblox(player: any, textService: any?, audience: string?): FilterBatch
	local function filterOne(text: string): string?
		local ok, filtered = pcall(function()
			local service = getTextService(textService)
			local result = service:FilterStringAsync(text, player.UserId)
			if audience == "broadcast" then
				return result:GetNonChatStringForBroadcastAsync()
			end
			return result:GetNonChatStringForUserAsync(player.UserId)
		end)
		return if ok and type(filtered) == "string" then filtered else nil
	end

	return function(values: { string }): { string }
		local count = #values
		if count == 0 then
			return {}
		end

		-- One call for the whole statement when the separator survives filtering.
		local joined = filterOne(table.concat(values, SEPARATOR))
		if joined ~= nil then
			local parts = splitJoined(joined, SEPARATOR)
			if #parts == count then
				return parts
			end
		end

		-- Otherwise filter each value on its own; never fall back to unfiltered text.
		local out: { string } = {}
		for i, value in values do
			out[i] = filterOne(value) or PLACEHOLDER
		end
		return out
	end
end

return {
	program = program,
	stream = stream,
	roblox = roblox,
}
