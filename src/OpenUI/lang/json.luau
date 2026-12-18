--!strict
-- JSON.parse / JSON.stringify with JS semantics: null -> Js.null, arrays and objects marked,
-- object key order kept for Js.keys. Works in Lune and Roblox (no HttpService needed).

local Js = require("./js")

local Json = {}

--------------------------------------------------------------------------------
-- Decode
--------------------------------------------------------------------------------

local function decodeError(s: string, i: number, msg: string): never
	error(string.format("JSON.parse: %s at position %d near %q", msg, i - 1, string.sub(s, i, i + 10)), 0)
end

local function skipWs(s: string, i: number): number
	local _, e = string.find(s, "^[ \t\r\n]*", i)
	return (e :: number) + 1
end

local function utf8char(cp: number): string
	return utf8.char(cp)
end

local ESCAPES: { [string]: string } = {
	['"'] = '"',
	["\\"] = "\\",
	["/"] = "/",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
}

local decodeValue: (s: string, i: number) -> (any, number)

local function decodeString(s: string, i: number): (string, number)
	-- s[i] == '"'
	local parts = {}
	local j = i + 1
	while true do
		local a, b = string.find(s, '^[^"\\]+', j)
		if a then
			table.insert(parts, string.sub(s, a, b :: number))
			j = (b :: number) + 1
		end
		local c = string.sub(s, j, j)
		if c == '"' then
			return table.concat(parts), j + 1
		elseif c == "\\" then
			local e = string.sub(s, j + 1, j + 1)
			if e == "u" then
				local hex = string.sub(s, j + 2, j + 5)
				if not string.match(hex, "^%x%x%x%x$") then
					decodeError(s, j, "bad unicode escape")
				end
				local cp = tonumber(hex, 16) :: number
				j += 6
				if cp >= 0xD800 and cp <= 0xDBFF and string.sub(s, j, j + 1) == "\\u" then
					local lo = tonumber(string.sub(s, j + 2, j + 5), 16)
					if lo and lo >= 0xDC00 and lo <= 0xDFFF then
						cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
						j += 6
					end
				end
				table.insert(parts, utf8char(cp))
			else
				local r = ESCAPES[e]
				if not r then
					decodeError(s, j, "bad escape")
				end
				table.insert(parts, r)
				j += 2
			end
		elseif c == "" then
			decodeError(s, j, "unterminated string")
		else
			decodeError(s, j, "control character in string")
		end
	end
end

function decodeValue(s: string, i: number): (any, number)
	i = skipWs(s, i)
	local c = string.sub(s, i, i)
	if c == "{" then
		local obj = Js.object({})
		local order = {}
		i = skipWs(s, i + 1)
		if string.sub(s, i, i) == "}" then
			return Js.ordered(obj, order), i + 1
		end
		while true do
			i = skipWs(s, i)
			if string.sub(s, i, i) ~= '"' then
				decodeError(s, i, "expected key")
			end
			local key
			key, i = decodeString(s, i)
			i = skipWs(s, i)
			if string.sub(s, i, i) ~= ":" then
				decodeError(s, i, "expected ':'")
			end
			local v
			v, i = decodeValue(s, i + 1)
			if obj[key] == nil then
				table.insert(order, key)
			end
			obj[key] = v
			i = skipWs(s, i)
			local d = string.sub(s, i, i)
			if d == "," then
				i += 1
			elseif d == "}" then
				return Js.ordered(obj, order), i + 1
			else
				decodeError(s, i, "expected ',' or '}'")
			end
		end
	elseif c == "[" then
		local arr = Js.array({})
		i = skipWs(s, i + 1)
		if string.sub(s, i, i) == "]" then
			return arr, i + 1
		end
		while true do
			local v
			v, i = decodeValue(s, i)
			table.insert(arr, v)
			i = skipWs(s, i)
			local d = string.sub(s, i, i)
			if d == "," then
				i += 1
			elseif d == "]" then
				return arr, i + 1
			else
				decodeError(s, i, "expected ',' or ']'")
			end
		end
	elseif c == '"' then
		return decodeString(s, i)
	elseif string.sub(s, i, i + 3) == "true" then
		return true, i + 4
	elseif string.sub(s, i, i + 4) == "false" then
		return false, i + 5
	elseif string.sub(s, i, i + 3) == "null" then
		return Js.null, i + 4
	else
		local a, b = string.find(s, "^-?%d+%.?%d*[eE]?[+-]?%d*", i)
		if not a then
			decodeError(s, i, "unexpected character")
		end
		local n = tonumber(string.sub(s, a :: number, b :: number))
		if n == nil then
			decodeError(s, i, "bad number")
		end
		return n, (b :: number) + 1
	end
end

-- JSON.parse. Throws (error with a string) on malformed input, like JS.
function Json.decode(s: string): any
	local v, i = decodeValue(s, 1)
	i = skipWs(s, i)
	if i <= #s then
		decodeError(s, i, "trailing characters")
	end
	return v
end

--------------------------------------------------------------------------------
-- Encode
--------------------------------------------------------------------------------

local ESCAPE_OUT: { [string]: string } = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local function encodeString(s: string): string
	return '"'
		.. string.gsub(s, '[%c"\\]', function(c: string)
			return ESCAPE_OUT[c] or string.format("\\u%04x", string.byte(c))
		end)
		.. '"'
end

local function encodeValue(v: any, indent: string?, depth: number, out: { string })
	if v == nil or v == Js.null then
		table.insert(out, "null")
		return
	end
	local t = type(v)
	if t == "boolean" then
		table.insert(out, if v then "true" else "false")
	elseif t == "number" then
		table.insert(out, if Js.isFinite(v) then Js.numberToString(v) else "null")
	elseif t == "string" then
		table.insert(out, encodeString(v))
	elseif t == "table" then
		local nl, pad, padIn, sep = "", "", "", ":"
		if indent then
			nl = "\n"
			pad = string.rep(indent, depth)
			padIn = string.rep(indent, depth + 1)
			sep = ": "
		end
		if Js.isArray(v) then
			if #v == 0 then
				table.insert(out, "[]")
				return
			end
			table.insert(out, "[" .. nl)
			for i, x in v do
				table.insert(out, padIn)
				-- JSON.stringify writes undefined and functions inside arrays as null
				encodeValue(if type(x) == "function" then nil else x, indent, depth + 1, out)
				table.insert(out, (if i < #v then "," else "") .. nl)
			end
			table.insert(out, pad .. "]")
		else
			local keys = Js.keys(v)
			local items = {}
			for _, k in keys do
				local x = v[k]
				if x ~= nil and type(x) ~= "function" then
					table.insert(items, k)
				end
			end
			if #items == 0 then
				table.insert(out, "{}")
				return
			end
			table.insert(out, "{" .. nl)
			for i, k in items do
				table.insert(out, padIn .. encodeString(k) .. sep)
				encodeValue(v[k], indent, depth + 1, out)
				table.insert(out, (if i < #items then "," else "") .. nl)
			end
			table.insert(out, pad .. "}")
		end
	else
		table.insert(out, "null")
	end
end

-- JSON.stringify(v, null, indent). Returns nil for undefined/functions at the top level, as JS does.
function Json.encode(v: any, indent: (string | number)?): string
	local ind: string? = nil
	if type(indent) == "number" then
		ind = string.rep(" ", indent)
	elseif type(indent) == "string" then
		ind = indent
	end
	local out = {}
	encodeValue(v, ind, 0, out)
	return table.concat(out)
end

-- JSON.parse(JSON.stringify(v)): drops undefined and functions, keeps marks.
function Json.roundtrip(v: any): any
	if v == nil then
		return nil
	end
	return Json.decode(Json.encode(v))
end

return Json
