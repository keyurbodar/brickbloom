--!strict
-- JavaScript value semantics for the lang-core port.
--
-- Representation:
--   undefined  -> nil
--   null       -> Js.null (a unique sentinel)
--   array      -> a table made by Js.array(...) (marked), or a non-empty sequence
--   object     -> a table made by Js.object(...) (marked), or any other table
--   number/string/boolean -> Luau number/string/boolean
-- Arrays never hold nil: a JS null element is Js.null, so `#arr` is the length.

local Js = {}

export type Array<T> = { T }
export type Object = { [string]: any }

local NULL = setmetatable({}, {
	__tostring = function()
		return "null"
	end,
	__name = "null",
})
Js.null = NULL

local ARRAY_MT = { __name = "array" }
local OBJECT_MT = { __name = "object" }

-- Insertion order of objects decoded from JSON or built with Js.ordered.
local orderOf: { [any]: { string } } = setmetatable({}, { __mode = "k" }) :: any

function Js.array<T>(t: { T }?): { T }
	return setmetatable(t or {}, ARRAY_MT) :: any
end

function Js.object(t: { [string]: any }?): { [string]: any }
	return setmetatable(t or {}, OBJECT_MT) :: any
end

-- An object whose Js.keys order is `keys` (then any keys added later, sorted).
function Js.ordered(t: { [string]: any }, keys: { string }): { [string]: any }
	local o = Js.object(t)
	orderOf[o] = table.clone(keys)
	return o
end

function Js.isNull(v: any): boolean
	return v == NULL
end

-- `v == null` in JS: null or undefined.
function Js.isNullish(v: any): boolean
	return v == nil or v == NULL
end

-- `v ?? fallback`
function Js.coalesce(v: any, fallback: any): any
	if v == nil or v == NULL then
		return fallback
	end
	return v
end

-- Array.isArray
function Js.isArray(v: any): boolean
	if type(v) ~= "table" or v == NULL then
		return false
	end
	local mt = getmetatable(v)
	if mt == ARRAY_MT then
		return true
	end
	if mt ~= nil then
		return false
	end
	local n = #v
	return n > 0 and next(v, n) == nil
end

-- typeof v === "object" && v !== null && !Array.isArray(v)
function Js.isObject(v: any): boolean
	if type(v) ~= "table" or v == NULL then
		return false
	end
	return not Js.isArray(v)
end

-- JS typeof
function Js.typeof(v: any): string
	local t = type(v)
	if t == "nil" then
		return "undefined"
	elseif t == "table" then
		return "object"
	end
	return t -- "number", "string", "boolean", "function"
end

-- JS truthiness
function Js.truthy(v: any): boolean
	if v == nil or v == NULL or v == false or v == "" then
		return false
	end
	if type(v) == "number" then
		return v == v and v ~= 0
	end
	return true
end

-- ===
function Js.strictEquals(a: any, b: any): boolean
	if a == nil and b == nil then
		return true
	end
	return a == b -- NaN ~= NaN in Luau as in JS; tables compare by reference
end

-- == (loose): null and undefined are equal; otherwise strict, plus number/string/boolean coercion.
function Js.looseEquals(a: any, b: any): boolean
	if Js.isNullish(a) or Js.isNullish(b) then
		return Js.isNullish(a) and Js.isNullish(b)
	end
	local ta, tb = type(a), type(b)
	if ta == tb then
		return a == b
	end
	if ta == "table" or tb == "table" then
		return false
	end
	return Js.Number(a) == Js.Number(b)
end

-- Object.keys: ordered when known (JSON decode / Js.ordered), else sorted for determinism.
-- Integer-like keys come first in ascending order, as in JS.
-- JS orders own keys that are array indices ("0", "2", not "02") first, ascending.
local function isIndexKey(k: string): boolean
	return (k == "0" or string.match(k, "^[1-9]%d*$") ~= nil)
		and #k <= 10
		and (tonumber(k) :: number) < 4294967295
end

local function integerKeysFirst(keys: { string }): { string }
	local indices, others = {}, {}
	for _, k in keys do
		table.insert(if isIndexKey(k) then indices else others, k)
	end
	if #indices == 0 then
		return keys
	end
	table.sort(indices, function(a, b)
		return (tonumber(a) :: number) < (tonumber(b) :: number)
	end)
	local out = Js.array({}) :: { string }
	for _, k in indices do
		table.insert(out, k)
	end
	for _, k in others do
		table.insert(out, k)
	end
	return out
end

function Js.keys(o: any): { string }
	local out = Js.array({}) :: { string }
	if type(o) ~= "table" or o == NULL then
		return out
	end
	if Js.isArray(o) then
		for i = 1, #o do
			table.insert(out, tostring(i - 1))
		end
		return out
	end
	local seen: { [string]: boolean } = {}
	local order = orderOf[o]
	if order then
		for _, k in order do
			if o[k] ~= nil and not seen[k] then
				seen[k] = true
				table.insert(out, k)
			end
		end
	end
	local rest: { string } = {}
	for k in o do
		if type(k) == "string" and not seen[k] then
			table.insert(rest, k)
		end
	end
	table.sort(rest)
	for _, k in rest do
		table.insert(out, k)
	end
	return integerKeysFirst(out)
end

-- Object.entries
function Js.entries(o: any): { { any } }
	local out: { { any } } = Js.array({}) :: any
	if Js.isArray(o) then
		for i, v in o do
			table.insert(out, Js.array({ tostring(i - 1), v }))
		end
		return out
	end
	for _, k in Js.keys(o) do
		table.insert(out, Js.array({ k, o[k] }))
	end
	return out
end

-- Own keys including ones declared through Js.ordered whose value is undefined
-- (`{ context: undefined }` in JS). Only serializers that print undefined care.
function Js.ownKeys(o: any): { string }
	local out = Js.keys(o)
	local order = if type(o) == "table" then orderOf[o] else nil
	if order == nil or Js.isArray(o) then
		return out
	end
	local result = Js.array({}) :: { string }
	local present: { [string]: boolean } = {}
	for _, k in out do
		present[k] = true
	end
	local seen: { [string]: boolean } = {}
	for _, k in order do
		if not seen[k] then
			seen[k] = true
			table.insert(result, k)
		end
	end
	for _, k in out do
		if not seen[k] then
			table.insert(result, k)
		end
	end
	return integerKeysFirst(result)
end

-- Object.fromEntries
function Js.fromEntries(entries: { { any } }): Object
	local o = Js.object({})
	local order = {}
	for _, e in entries do
		local k = e[1]
		if o[k] == nil then
			table.insert(order, k)
		end
		o[k] = e[2]
	end
	orderOf[o] = order
	return o
end

-- Record a key's insertion for an object built step by step (keeps Js.keys order).
function Js.set(o: Object, key: string, value: any)
	if o[key] == nil and value ~= nil then
		local order = orderOf[o]
		if not order then
			order = {}
			for _, k in Js.keys(o) do
				table.insert(order, k)
			end
			orderOf[o] = order
		end
		table.insert(order, key)
	end
	o[key] = value
end

-- Shallow copy that keeps the array/object mark and key order ({...o} / [...a]).
function Js.clone<T>(t: T): T
	local c = table.clone(t :: any)
	local mt = getmetatable(t :: any)
	if mt == ARRAY_MT or mt == OBJECT_MT then
		setmetatable(c, mt)
	end
	local order = orderOf[t]
	if order then
		orderOf[c] = table.clone(order)
	end
	return c :: any
end

--------------------------------------------------------------------------------
-- Numbers
--------------------------------------------------------------------------------

-- JS whitespace beyond ASCII, as whole UTF-8 sequences. A Lua character class like
-- "[\u{A0}]" would match single bytes and eat the tail of other characters (🌿 ends in BF).
local UNICODE_SPACES = { "\u{FEFF}", "\u{A0}", "\u{2028}", "\u{2029}" }

local function trimStart(s: string): string
	local i = 1
	local n = #s
	while i <= n do
		if string.find(s, "^%s", i) ~= nil then
			i += 1
		else
			local matched = false
			for _, space in UNICODE_SPACES do
				if string.sub(s, i, i + #space - 1) == space then
					i += #space
					matched = true
					break
				end
			end
			if not matched then
				break
			end
		end
	end
	return string.sub(s, i)
end

local function trimEnd(s: string): string
	local j = #s
	while j >= 1 do
		if string.find(string.sub(s, j, j), "^%s") ~= nil then
			j -= 1
		else
			local matched = false
			for _, space in UNICODE_SPACES do
				if j - #space + 1 >= 1 and string.sub(s, j - #space + 1, j) == space then
					j -= #space
					matched = true
					break
				end
			end
			if not matched then
				break
			end
		end
	end
	return string.sub(s, 1, j)
end

local function trim(s: string): string
	return trimEnd(trimStart(s))
end

-- String.prototype.trim / trimStart / trimEnd.
Js.trim = trim
Js.trimStart = trimStart
Js.trimEnd = trimEnd

local function stringToNumber(s: string): number
	local t = trim(s)
	if t == "" then
		return 0
	end
	if t == "Infinity" or t == "+Infinity" then
		return math.huge
	elseif t == "-Infinity" then
		return -math.huge
	end
	local hex = string.match(t, "^0[xX](%x+)$")
	if hex then
		return tonumber(hex, 16) :: number
	end
	local bin = string.match(t, "^0[bB]([01]+)$")
	if bin then
		return tonumber(bin, 2) :: number
	end
	local oct = string.match(t, "^0[oO]([0-7]+)$")
	if oct then
		return tonumber(oct, 8) :: number
	end
	-- Decimal literal: digits, optional fraction, optional exponent. No hex floats, no "nan"/"inf".
	if
		string.match(t, "^[+-]?%d+%.?%d*[eE][+-]?%d+$")
		or string.match(t, "^[+-]?%.%d+[eE][+-]?%d+$")
		or string.match(t, "^[+-]?%d+%.?%d*$")
		or string.match(t, "^[+-]?%.%d+$")
	then
		return tonumber(t) :: number
	end
	return 0 / 0
end

-- JS Number(v)
function Js.Number(v: any): number
	local t = type(v)
	if t == "number" then
		return v
	elseif t == "nil" then
		return 0 / 0
	elseif v == NULL then
		return 0
	elseif t == "boolean" then
		return if v then 1 else 0
	elseif t == "string" then
		return stringToNumber(v)
	elseif Js.isArray(v) then
		if #v == 0 then
			return 0
		elseif #v == 1 then
			return Js.Number(Js.String(v[1]))
		end
		return 0 / 0
	end
	return 0 / 0
end

function Js.isNaN(n: any): boolean
	return type(n) == "number" and n ~= n
end

function Js.isFinite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- Number.isInteger
function Js.isInteger(n: any): boolean
	return Js.isFinite(n) and math.floor(n) == n
end

-- Number.prototype.toString(): shortest round-trip digits, JS exponent rules.
function Js.numberToString(n: number): string
	if n ~= n then
		return "NaN"
	elseif n == math.huge then
		return "Infinity"
	elseif n == -math.huge then
		return "-Infinity"
	elseif n == 0 then
		return "0" -- also -0
	end
	local neg = n < 0
	local a = if neg then -n else n
	-- Shortest %.Ne representation that round-trips.
	local digits, exp
	for p = 1, 17 do
		local s = string.format("%." .. (p - 1) .. "e", a)
		if tonumber(s) == a then
			local mant, e = string.match(s, "^([%d%.]+)e([+-]%d+)$")
			digits = string.gsub(mant :: string, "%.", "")
			exp = tonumber(e) :: number
			break
		end
	end
	assert(digits and exp, "numberToString failed")
	digits = string.gsub(digits, "0+$", "")
	if digits == "" then
		digits = "0"
	end
	local k = #digits
	local nexp = exp + 1 -- position of the decimal point relative to digits
	local out: string
	if k <= nexp and nexp <= 21 then
		out = digits .. string.rep("0", nexp - k)
	elseif 0 < nexp and nexp <= 21 then
		out = string.sub(digits, 1, nexp) .. "." .. string.sub(digits, nexp + 1)
	elseif -6 < nexp and nexp <= 0 then
		out = "0." .. string.rep("0", -nexp) .. digits
	else
		local e = nexp - 1
		local sign = if e < 0 then "-" else "+"
		local m = if k == 1 then digits else string.sub(digits, 1, 1) .. "." .. string.sub(digits, 2)
		out = m .. "e" .. sign .. tostring(math.abs(e))
	end
	return if neg then "-" .. out else out
end

--------------------------------------------------------------------------------
-- Strings
--------------------------------------------------------------------------------

-- JS String(v)
function Js.String(v: any): string
	local t = type(v)
	if t == "string" then
		return v
	elseif t == "number" then
		return Js.numberToString(v)
	elseif t == "boolean" then
		return if v then "true" else "false"
	elseif t == "nil" then
		return "undefined"
	elseif v == NULL then
		return "null"
	elseif Js.isArray(v) then
		local parts = table.create(#v)
		for i, x in v do
			parts[i] = if Js.isNullish(x) then "" else Js.String(x)
		end
		return table.concat(parts, ",")
	elseif t == "table" then
		return "[object Object]"
	elseif t == "function" then
		return "function"
	end
	return tostring(v)
end

-- Template literal / `+` with a string operand.
Js.toString = Js.String

-- Latin letters with diacritics -> base letter, for collation's primary level.
local FOLD: { [number]: string } = {}
do
	local groups: { [string]: string } = {
		a = "àáâãäåāăą",
		A = "ÀÁÂÃÄÅĀĂĄ",
		c = "çćĉċč",
		C = "ÇĆĈĊČ",
		d = "ďđ",
		D = "ĎĐ",
		e = "èéêëēĕėęě",
		E = "ÈÉÊËĒĔĖĘĚ",
		g = "ĝğġģ",
		G = "ĜĞĠĢ",
		i = "ìíîïĩīĭįı",
		I = "ÌÍÎÏĨĪĬĮİ",
		n = "ñńņňŉ",
		N = "ÑŃŅŇ",
		o = "òóôõöøōŏő",
		O = "ÒÓÔÕÖØŌŎŐ",
		s = "śŝşšß",
		S = "ŚŜŞŠ",
		u = "ùúûüũūŭůűų",
		U = "ÙÚÛÜŨŪŬŮŰŲ",
		y = "ýÿŷ",
		Y = "ÝŶŸ",
		z = "źżž",
		Z = "ŹŻŽ",
	}
	for base, chars in groups do
		for _, code in utf8.codes(chars) do
			FOLD[code] = base
		end
	end
end

-- Collation keys for the three ICU levels: base letters, accents, case.
local function collationKeys(s: string): (string, string, string)
	local primary, accents, cases = {}, {}, {}
	local ok = pcall(function()
		for _, code in utf8.codes(s) do
			local ch = utf8.char(code)
			local base = FOLD[code]
			table.insert(accents, if base then "1" else "0")
			base = base or ch
			table.insert(primary, string.lower(base))
			-- Lower case sorts before upper case.
			table.insert(cases, if string.lower(base) == base then "0" else "1")
		end
	end)
	if not ok then
		return string.lower(s), "", s
	end
	return table.concat(primary), table.concat(accents), table.concat(cases)
end

local function compareStrings(a: string, b: string): number
	if a == b then
		return 0
	end
	return if a < b then -1 else 1
end

-- String.prototype.localeCompare, approximated for "en" (ICU root collation) on Latin text:
-- base letters first, then unaccented before accented, then lower case before upper case.
-- Returns -1, 0 or 1.
function Js.localeCompare(a: string, b: string): number
	if a == b then
		return 0
	end
	local pa, aa, ca = collationKeys(a)
	local pb, ab, cb = collationKeys(b)
	local r = compareStrings(pa, pb)
	if r == 0 then
		r = compareStrings(aa, ab)
	end
	if r == 0 then
		r = compareStrings(ca, cb)
	end
	if r == 0 then
		r = compareStrings(a, b)
	end
	return r
end

--------------------------------------------------------------------------------
-- Errors
--------------------------------------------------------------------------------

export type Error = { name: string, message: string, [string]: any }

-- `new Error(message)`: a table so callers can attach fields; tostring gives the message.
local ERROR_MT = {
	__tostring = function(self: any)
		return self.message
	end,
}
function Js.Error(message: string, name: string?): Error
	return setmetatable({ name = name or "Error", message = message }, ERROR_MT) :: any
end

-- `e instanceof Error ? e.message : String(e)` for a value caught by pcall.
function Js.errorMessage(e: any): string
	if type(e) == "table" and type(e.message) == "string" then
		return e.message
	end
	if type(e) == "string" then
		-- Strip the "file:line: " prefix Luau adds to error(string).
		return (string.gsub(e, "^[^:]*:%d+: ", ""))
	end
	return Js.String(e)
end

--------------------------------------------------------------------------------
-- Deep equality (isDeepStrictEqual after a JSON round-trip)
--------------------------------------------------------------------------------

function Js.deepEqual(a: any, b: any): boolean
	if Js.isNullish(a) and Js.isNullish(b) then
		return true
	end
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		if type(a) == "number" and a ~= a then
			return b ~= b
		end
		return a == b
	end
	if a == NULL or b == NULL then
		return a == b
	end
	local aa, ba = Js.isArray(a), Js.isArray(b)
	local ae = next(a) == nil
	local be = next(b) == nil
	if ae and be then
		return true -- [] vs {} after JSON round-trip of an unmarked empty table: treat as equal
	end
	if aa ~= ba then
		return false
	end
	if aa then
		if #a ~= #b then
			return false
		end
		for i = 1, #a do
			if not Js.deepEqual(a[i], b[i]) then
				return false
			end
		end
		return true
	end
	for k, v in a do
		if b[k] == nil or not Js.deepEqual(v, b[k]) then
			return false
		end
	end
	for k, v in b do
		if v ~= nil and a[k] == nil then
			return false
		end
	end
	return true
end

return Js
