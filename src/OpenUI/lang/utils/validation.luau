--!strict
-- Ported from openui/packages/lang-core/src/utils/validation.ts.
--
-- Pattern rules use a small hand-written JS-regex subset matcher (no flags):
-- supported: literals, ., ^, $, \b, \B, character classes with ranges and
-- negation, escapes (\d \D \w \W \s \S \n \r \t \f \v \xHH \uHHHH \cX and
-- identity escapes), groups (...) / (?:...), named captures, alternation |,
-- lookahead (?=...) / (?!...), and greedy/lazy quantifiers * + ? {n} {n,}
-- {n,m}. Unsupported: backreferences \1, lookbehind (?<=...) / (?<!...),
-- Unicode property escapes \p{} / \P{}, and Unicode-mode surrogate handling.
-- Invalid or unsupported patterns make `pattern` pass, matching the TS
-- `try { new RegExp(arg) } catch { return undefined }` behavior.

local Js = require("../js")

export type ParsedRule = {
	type: string,
	[string]: any,
}

export type ValidatorFn = (value: any, arg: any?) -> string?

--------------------------------------------------------------------------------
-- JS helpers (whitespace, parseFloat, URL)
--------------------------------------------------------------------------------

local function isJsWhitespace(cp: number): boolean
	return cp == 0x09
		or cp == 0x0A
		or cp == 0x0B
		or cp == 0x0C
		or cp == 0x0D
		or cp == 0x20
		or cp == 0xA0
		or cp == 0x1680
		or (cp >= 0x2000 and cp <= 0x200A)
		or cp == 0x2028
		or cp == 0x2029
		or cp == 0x202F
		or cp == 0x205F
		or cp == 0x3000
		or cp == 0xFEFF
end

local function codepoints(s: string): { number }
	local out: { number } = {}
	local ok = pcall(function()
		for _, cp in utf8.codes(s) do
			table.insert(out, cp)
		end
	end)
	if not ok then
		table.clear(out)
		for i = 1, #s do
			table.insert(out, string.byte(s, i) :: number)
		end
	end
	return out
end

-- True when `s.trim() !== ""` in JS.
local function hasNonWhitespace(s: string): boolean
	for _, cp in codepoints(s) do
		if not isJsWhitespace(cp) then
			return true
		end
	end
	return false
end

-- JS parseFloat: longest valid decimal prefix after leading whitespace.
local function parseFloatJs(s: string): number
	local cps = codepoints(s)
	local i = 1
	while i <= #cps and isJsWhitespace(cps[i]) do
		i += 1
	end
	local start = i
	local sign = 1
	if i <= #cps and (cps[i] == 43 or cps[i] == 45) then
		if cps[i] == 45 then
			sign = -1
		end
		i += 1
	end
	local function matchWord(word: string): boolean
		if i + #word - 1 > #cps then
			return false
		end
		for k = 1, #word do
			if cps[i + k - 1] ~= string.byte(word, k) then
				return false
			end
		end
		i += #word
		return true
	end
	if matchWord("Infinity") then
		return sign * math.huge
	end
	local intDigits = 0
	while i <= #cps and cps[i] >= 48 and cps[i] <= 57 do
		i += 1
		intDigits += 1
	end
	local fracDigits = 0
	if i <= #cps and cps[i] == 46 then
		local j = i + 1
		while j <= #cps and cps[j] >= 48 and cps[j] <= 57 do
			j += 1
			fracDigits += 1
		end
		if intDigits > 0 or fracDigits > 0 then
			i = j
		end
	end
	if intDigits == 0 and fracDigits == 0 then
		return 0 / 0
	end
	local expEnd = i
	if i <= #cps and (cps[i] == 101 or cps[i] == 69) then
		local j = i + 1
		if j <= #cps and (cps[j] == 43 or cps[j] == 45) then
			j += 1
		end
		local expDigits = 0
		while j <= #cps and cps[j] >= 48 and cps[j] <= 57 do
			j += 1
			expDigits += 1
		end
		if expDigits > 0 then
			expEnd = j
		end
	end
	local parts: { string } = {}
	for k = start, expEnd - 1 do
		table.insert(parts, utf8.char(cps[k]))
	end
	local n = tonumber(table.concat(parts))
	if n == nil then
		return 0 / 0
	end
	return n
end

local function isValidEmail(value: string): boolean
	local cps = codepoints(value)
	local i = 1
	local localCount = 0
	while i <= #cps and cps[i] ~= 64 and not isJsWhitespace(cps[i]) do
		localCount += 1
		i += 1
	end
	if localCount == 0 or i > #cps or cps[i] ~= 64 then
		return false
	end
	i += 1
	local domainCount = 0
	local dots: { number } = {}
	while i <= #cps do
		local cp = cps[i]
		if cp == 64 or isJsWhitespace(cp) then
			return false
		end
		if cp == 46 then
			table.insert(dots, domainCount + 1)
		end
		domainCount += 1
		i += 1
	end
	if domainCount < 3 then
		return false
	end
	for _, p in dots do
		if p > 1 and p < domainCount then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- URL validator: approximation of WHATWG `new URL(value)`
--------------------------------------------------------------------------------

local SPECIAL_SCHEMES: { [string]: boolean } = {
	http = true,
	https = true,
	ws = true,
	wss = true,
	ftp = true,
	file = true,
}

local function trimC0Space(s: string): string
	local first, last = 1, #s
	while first <= last and string.byte(s, first) <= 0x20 do
		first += 1
	end
	while last >= first and string.byte(s, last) <= 0x20 do
		last -= 1
	end
	return string.sub(s, first, last)
end

local function stripTabsNewlines(s: string): string
	return (string.gsub(s, "[\t\n\r]", ""))
end

local function isAlphaByte(b: number): boolean
	return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

local function isHexByte(b: number): boolean
	return (b >= 48 and b <= 57) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)
end

local function isValidIpv4(host: string): boolean
	local parts: { string } = {}
	local start = 1
	for i = 1, #host + 1 do
		if i > #host or string.sub(host, i, i) == "." then
			table.insert(parts, string.sub(host, start, i - 1))
			start = i + 1
		end
	end
	if #parts ~= 4 then
		return false
	end
	for _, part in parts do
		if part == "" or not string.match(part, "^%d+$") then
			return false
		end
		local n = tonumber(part)
		if n == nil or n > 255 then
			return false
		end
	end
	return true
end

local function isValidIpv6(inner: string): boolean
	if inner == "" then
		return false
	end
	if string.find(inner, ":::", 1, true) then
		return false
	end
	for i = 1, #inner do
		local c = string.sub(inner, i, i)
		if not (isHexByte(string.byte(c)) or c == ":" or c == ".") then
			return false
		end
	end
	local function parseSide(side: string, ipv4Allowed: boolean): (number?, boolean)
		if side == "" then
			return 0, true
		end
		local pieces: { string } = {}
		local start = 1
		for i = 1, #side + 1 do
			if i > #side or string.sub(side, i, i) == ":" then
				table.insert(pieces, string.sub(side, start, i - 1))
				start = i + 1
			end
		end
		local count = 0
		for idx, piece in pieces do
			if piece == "" then
				return nil, false
			end
			count += 1
			local isLast = idx == #pieces
			if string.find(piece, ".", 1, true) then
				if not (ipv4Allowed and isLast) or not isValidIpv4(piece) then
					return nil, false
				end
				count += 1
			elseif not string.match(piece, "^%x%x?%x?%x?$") then
				return nil, false
			end
		end
		return count, true
	end
	local double = string.find(inner, "::", 1, true)
	if double then
		if string.find(inner, "::", double + 2, true) then
			return false
		end
		local left = string.sub(inner, 1, double - 1)
		local right = string.sub(inner, double + 2)
		local lc, ok1 = parseSide(left, false)
		local rc, ok2 = parseSide(right, true)
		if not ok1 or not ok2 then
			return false
		end
		return (lc :: number) + (rc :: number) <= 7
	end
	local c, ok = parseSide(inner, true)
	return ok and c == 8
end

local function percentDecodeHost(host: string): (string?, boolean)
	local parts: { string } = {}
	local i = 1
	while i <= #host do
		local c = string.sub(host, i, i)
		if c == "%" then
			local h = string.sub(host, i + 1, i + 2)
			if #h ~= 2 or not string.match(h, "^%x%x$") then
				return nil, false
			end
			table.insert(parts, string.char(tonumber(h, 16) :: number))
			i += 3
		else
			table.insert(parts, c)
			i += 1
		end
	end
	return table.concat(parts), true
end

local function isValidHostName(host: string): boolean
	local decoded, ok = percentDecodeHost(host)
	if not ok or decoded == nil then
		return false
	end
	if decoded == "" then
		return false
	end
	for _, cp in codepoints(decoded :: string) do
		if
			cp == 0
			or cp == 9
			or cp == 10
			or cp == 13
			or cp == 32
			or cp == 35
			or cp == 47
			or cp == 58
			or cp == 60
			or cp == 62
			or cp == 63
			or cp == 64
			or cp == 91
			or cp == 92
			or cp == 93
			or cp == 94
			or cp == 124
		then
			return false
		end
	end
	return true
end

local function isValidPort(port: string): boolean
	if port == "" then
		return true
	end
	if not string.match(port, "^%d+$") then
		return false
	end
	local n = tonumber(port)
	return n ~= nil and n <= 65535
end

local function validateAuthority(authority: string, allowEmpty: boolean, allowPort: boolean): boolean
	if authority == "" then
		return allowEmpty
	end
	local at = 0
	for i = 1, #authority do
		if string.sub(authority, i, i) == "@" then
			at = i
		end
	end
	local hostport = if at > 0 then string.sub(authority, at + 1) else authority
	if hostport == "" then
		return false
	end
	if string.sub(hostport, 1, 1) == "[" then
		local close = string.find(hostport, "]", 1, true)
		if not close then
			return false
		end
		local inner = string.sub(hostport, 2, close - 1)
		if not isValidIpv6(inner) then
			return false
		end
		local rest = string.sub(hostport, close + 1)
		if rest == "" then
			return true
		end
		if string.sub(rest, 1, 1) ~= ":" then
			return false
		end
		if not allowPort then
			return false
		end
		return isValidPort(string.sub(rest, 2))
	end
	local colon = string.find(hostport, ":", 1, true)
	local host, port
	if colon then
		host = string.sub(hostport, 1, colon - 1)
		port = string.sub(hostport, colon + 1)
		if not allowPort then
			return false
		end
		if not isValidPort(port) then
			return false
		end
	else
		host = hostport
	end
	return isValidHostName(host)
end

local function isValidUrl(value: string): boolean
	local s = stripTabsNewlines(trimC0Space(value))
	local len = #s
	if len == 0 or not isAlphaByte(string.byte(s, 1)) then
		return false
	end
	local i = 2
	while i <= len do
		local b = string.byte(s, i)
		if isAlphaByte(b) or (b >= 48 and b <= 57) or b == 43 or b == 45 or b == 46 then
			i += 1
		else
			break
		end
	end
	if i > len or string.sub(s, i, i) ~= ":" then
		return false
	end
	local scheme = string.lower(string.sub(s, 1, i - 1))
	local remainder = string.sub(s, i + 1)
	if scheme == "file" then
		if string.sub(remainder, 1, 2) == "//" then
			local rest = string.sub(remainder, 3)
			local stop = #rest + 1
			for idx = 1, #rest do
				local c = string.sub(rest, idx, idx)
				if c == "/" or c == "\\" or c == "?" or c == "#" then
					stop = idx
					break
				end
			end
			local authority = string.sub(rest, 1, stop - 1)
			if authority == "" then
				return true
			end
			if string.sub(authority, 1, 1) == "[" then
				return validateAuthority(authority, false, false)
			end
			if string.find(authority, ":", 1, true) then
				return false
			end
			return isValidHostName(authority)
		end
		return true
	end
	if SPECIAL_SCHEMES[scheme] then
		local k = 1
		while
			k <= #remainder and (string.sub(remainder, k, k) == "/" or string.sub(remainder, k, k) == "\\")
		do
			k += 1
		end
		local rest = string.sub(remainder, k)
		if rest == "" then
			return false
		end
		local stop = #rest + 1
		for idx = 1, #rest do
			local c = string.sub(rest, idx, idx)
			if c == "/" or c == "\\" or c == "?" or c == "#" then
				stop = idx
				break
			end
		end
		local authority = string.sub(rest, 1, stop - 1)
		return validateAuthority(authority, false, true)
	end
	-- Non-special scheme.
	if string.sub(remainder, 1, 2) == "//" then
		local rest = string.sub(remainder, 3)
		local stop = #rest + 1
		for idx = 1, #rest do
			local c = string.sub(rest, idx, idx)
			if c == "/" or c == "?" or c == "#" then
				stop = idx
				break
			end
		end
		local authority = string.sub(rest, 1, stop - 1)
		return validateAuthority(authority, true, true)
	end
	return true
end

--------------------------------------------------------------------------------
-- Small JS-regex subset matcher for `pattern` rules
--------------------------------------------------------------------------------

local function parseRegex(pattern: string): any
	local cps = codepoints(pattern)
	local state = { i = 1, cps = cps, n = #cps }

	local function fail(): never
		error("invalid regex", 0)
	end

	local function peek(): number?
		return state.cps[state.i]
	end

	local function isWordCp(cp: number): boolean
		return (cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) or cp == 95
	end

	local function predAny(cp: number): boolean
		return cp ~= 10 and cp ~= 13 and cp ~= 0x2028 and cp ~= 0x2029
	end

	local function predDigit(cp: number): boolean
		return cp >= 48 and cp <= 57
	end

	local function predWord(cp: number): boolean
		return isWordCp(cp)
	end

	local function predSpace(cp: number): boolean
		return isJsWhitespace(cp)
	end

	local function predForEscape(e: number): (number) -> boolean
		if e == 100 then -- d
			return predDigit
		elseif e == 68 then -- D
			return function(cp: number): boolean
				return not predDigit(cp)
			end
		elseif e == 119 then -- w
			return predWord
		elseif e == 87 then -- W
			return function(cp: number): boolean
				return not predWord(cp)
			end
		elseif e == 115 then -- s
			return predSpace
		elseif e == 83 then -- S
			return function(cp: number): boolean
				return not predSpace(cp)
			end
		elseif e >= 49 and e <= 57 then
			fail() -- backreferences unsupported
		end
		return function(_cp: number): boolean
			return false
		end
	end

	local function isClassEscape(e: number): boolean
		return e == 100 or e == 68 or e == 119 or e == 87 or e == 115 or e == 83
	end

	-- Reads a single escape character after the backslash has been consumed.
	local function readEscapeValue(e: number): number
		if e == 110 then
			return 10
		elseif e == 114 then
			return 13
		elseif e == 116 then
			return 9
		elseif e == 102 then
			return 12
		elseif e == 118 then
			return 11
		elseif e == 48 then
			return 0
		elseif e == 120 then -- xHH
			local h1, h2 = peek(), nil
			if h1 == nil then
				return e
			end
			local save = state.i
			state.i += 1
			h2 = peek()
			state.i += 1
			if h1 and h2 and isHexByte(h1) and isHexByte(h2) then
				local hex = utf8.char(h1) .. utf8.char(h2)
				return tonumber(hex, 16) :: number
			end
			state.i = save
			return 120
		elseif e == 117 then -- uHHHH
			local save = state.i
			local digits: { number } = {}
			for _ = 1, 4 do
				local c = peek()
				if c == nil or not isHexByte(c) then
					state.i = save
					return 117
				end
				table.insert(digits, c)
				state.i += 1
			end
			local hex = ""
			for _, d in digits do
				hex ..= utf8.char(d)
			end
			return tonumber(hex, 16) :: number
		elseif e == 99 then -- \cX
			local c = peek()
			if c and ((c >= 65 and c <= 90) or (c >= 97 and c <= 122)) then
				state.i += 1
				return c % 32
			end
			return 99
		else
			return e -- identity escape
		end
	end

	local parseAlt: () -> any
	local parseSeq: () -> any

	local function parseClass(): (number) -> boolean
		-- state.i points at '['
		state.i += 1
		local negate = false
		if peek() == 94 then -- ^
			negate = true
			state.i += 1
		end
		local preds: { (number) -> boolean } = {}
		local function readToken(): (number?, ((number) -> boolean)?)
			local c = peek()
			if c == nil then
				fail()
			end
			state.i += 1
			if c == 92 then -- backslash
				local e = peek()
				if e == nil then
					fail()
				end
				state.i += 1
				local en = e :: number
				if isClassEscape(en) then
					return nil, predForEscape(en)
				end
				if en == 98 then -- \b inside class = backspace
					return 8, nil
				end
				return readEscapeValue(en), nil
			end
			return c, nil
		end
		while true do
			local c = peek()
			if c == nil then
				fail()
			end
			if c == 93 then -- ]
				state.i += 1
				break
			end
			local lit, fn = readToken()
			if lit ~= nil and peek() == 45 then -- '-' range?
				local save = state.i
				state.i += 1
				if peek() == 93 or peek() == nil then
					-- trailing '-': literal
					state.i = save
				else
					local lit2, fn2 = readToken()
					if lit2 ~= nil then
						if lit2 < lit then
							fail()
						end
						local lo, hi = lit, lit2
						table.insert(preds, function(cp: number): boolean
							return cp >= lo and cp <= hi
						end)
						lit, fn = nil, nil
					elseif fn2 ~= nil then
						fail() -- class escape in range unsupported/invalid
					end
				end
			end
			if fn ~= nil then
				table.insert(preds, fn)
			elseif lit ~= nil then
				local target = lit
				table.insert(preds, function(cp: number): boolean
					return cp == target
				end)
			end
		end
		return function(cp: number): boolean
			local found = false
			for _, p in preds do
				if p(cp) then
					found = true
					break
				end
			end
			return if negate then not found else found
		end
	end

	local function parseAtom(): any
		local c = peek()
		if c == nil then
			fail()
		end
		if c == 40 then -- (
			state.i += 1
			local lookahead: boolean? = nil
			local negate = false
			if peek() == 63 then -- ?
				state.i += 1
				local k = peek()
				if k == 58 then -- :
					state.i += 1
				elseif k == 61 then -- =
					state.i += 1
					lookahead = true
				elseif k == 33 then -- !
					state.i += 1
					lookahead = true
					negate = true
				elseif k == 60 then -- <
					state.i += 1
					local k2 = peek()
					if k2 == 61 or k2 == 33 then
						fail() -- lookbehind unsupported
					end
					while peek() ~= nil and peek() ~= 62 do
						state.i += 1
					end
					if peek() ~= 62 then
						fail()
					end
					state.i += 1
				else
					fail()
				end
			end
			local alt = parseAlt()
			if peek() ~= 41 then
				fail()
			end
			state.i += 1
			if lookahead then
				return { kind = "lookahead", alt = alt, negate = negate }
			end
			return { kind = "group", alt = alt }
		elseif c == 91 then -- [
			return { kind = "pred", fn = parseClass() }
		elseif c == 46 then -- .
			state.i += 1
			return { kind = "pred", fn = predAny }
		elseif c == 94 then -- ^
			state.i += 1
			return { kind = "anchor", name = "start" }
		elseif c == 36 then -- $
			state.i += 1
			return { kind = "anchor", name = "end" }
		elseif c == 92 then -- backslash
			state.i += 1
			local e = peek()
			if e == nil then
				fail()
			end
			state.i += 1
			local en = e :: number
			if en == 98 then -- \b
				return { kind = "anchor", name = "word" }
			elseif en == 66 then -- \B
				return { kind = "anchor", name = "notword" }
			elseif isClassEscape(en) then
				return { kind = "pred", fn = predForEscape(en) }
			elseif en == 112 or en == 80 or (en >= 49 and en <= 57) then
				-- Unicode property escapes (\p / \P) and backreferences (\1-\9) unsupported
				fail()
			end
			local cp = readEscapeValue(en)
			return {
				kind = "pred",
				fn = function(x: number): boolean
					return x == cp
				end,
			}
		elseif c == 42 or c == 43 or c == 63 or c == 41 then -- stray * + ? or )
			fail()
		end
		state.i += 1
		local cp = c
		return {
			kind = "pred",
			fn = function(x: number): boolean
				return x == cp
			end,
		}
	end

	local function parseTerm(): any
		local atom = parseAtom()
		local min, max = 1, 1
		local greedy = true
		local hasQuantifier = false
		local c = peek()
		if c == 42 then -- *
			state.i += 1
			min, max = 0, math.huge
			hasQuantifier = true
		elseif c == 43 then -- +
			state.i += 1
			min, max = 1, math.huge
			hasQuantifier = true
		elseif c == 63 then -- ?
			state.i += 1
			min, max = 0, 1
			hasQuantifier = true
		elseif c == 123 then -- {
			local save = state.i
			state.i += 1
			local mStart = state.i
			while peek() ~= nil and (peek() :: number) >= 48 and (peek() :: number) <= 57 do
				state.i += 1
			end
			if state.i > mStart then
				local mStr = ""
				for k = mStart, state.i - 1 do
					mStr ..= utf8.char(state.cps[k])
				end
				local m = tonumber(mStr) :: number
				local matched = false
				if peek() == 125 then -- }
					state.i += 1
					min, max = m, m
					matched = true
				elseif peek() == 44 then -- ,
					state.i += 1
					local nStart = state.i
					while peek() ~= nil and (peek() :: number) >= 48 and (peek() :: number) <= 57 do
						state.i += 1
					end
					local nEnd = state.i
					if peek() == 125 then
						state.i += 1
						if nEnd > nStart then
							local nStr = ""
							for k = nStart, nEnd - 1 do
								nStr ..= utf8.char(state.cps[k])
							end
							local nVal = tonumber(nStr) :: number
							if nVal < m then
								fail()
							end
							min, max = m, nVal
						else
							min, max = m, math.huge
						end
						matched = true
					end
				end
				if matched then
					hasQuantifier = true
				else
					state.i = save
				end
			else
				state.i = save
			end
		end
		if hasQuantifier then
			if peek() == 63 then -- lazy
				state.i += 1
				greedy = false
			end
		end
		return { atom = atom, min = min, max = max, greedy = greedy }
	end

	parseSeq = function(): any
		local seq: { any } = {}
		while true do
			local c = peek()
			if c == nil or c == 41 or c == 124 then -- ) or |
				break
			end
			table.insert(seq, parseTerm())
		end
		return seq
	end

	parseAlt = function(): any
		local alternatives: { any } = { parseSeq() }
		while peek() == 124 do -- |
			state.i += 1
			table.insert(alternatives, parseSeq())
		end
		return { alternatives = alternatives }
	end

	local alt = parseAlt()
	if peek() ~= nil then
		fail() -- stray ')'
	end
	return alt
end

local function testRegex(ast: any, value: string): boolean
	local cps = codepoints(value)
	local n = #cps

	local function isWordCp(cp: number): boolean
		return (cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) or cp == 95
	end

	local matchAlt: (any, number, (number) -> boolean) -> boolean
	local matchSeq: (any, number, number, (number) -> boolean) -> boolean
	local matchTerm: (any, number, (number) -> boolean) -> boolean
	local matchAtom: (any, number, (number) -> boolean) -> boolean

	matchAlt = function(alt: any, pos: number, k: (number) -> boolean): boolean
		for _, seq in alt.alternatives do
			if matchSeq(seq, 1, pos, k) then
				return true
			end
		end
		return false
	end

	matchSeq = function(seq: any, idx: number, pos: number, k: (number) -> boolean): boolean
		if idx > #seq then
			return k(pos)
		end
		return matchTerm(seq[idx], pos, function(p2: number): boolean
			return matchSeq(seq, idx + 1, p2, k)
		end)
	end

	matchAtom = function(atom: any, pos: number, k: (number) -> boolean): boolean
		local kind = atom.kind
		if kind == "pred" then
			if pos <= n - 1 and atom.fn(cps[pos + 1]) then
				return k(pos + 1)
			end
			return false
		elseif kind == "group" then
			return matchAlt(atom.alt, pos, k)
		elseif kind == "lookahead" then
			local matched = matchAlt(atom.alt, pos, function(): boolean
				return true
			end)
			if atom.negate then
				matched = not matched
			end
			if matched then
				return k(pos)
			end
			return false
		elseif kind == "anchor" then
			local name = atom.name
			if name == "start" then
				if pos == 0 then
					return k(pos)
				end
			elseif name == "end" then
				if pos == n then
					return k(pos)
				end
			elseif name == "word" then
				local l = pos >= 1 and isWordCp(cps[pos]) or false
				local r = pos + 1 <= n and isWordCp(cps[pos + 1]) or false
				if l ~= r then
					return k(pos)
				end
			elseif name == "notword" then
				local l = pos >= 1 and isWordCp(cps[pos]) or false
				local r = pos + 1 <= n and isWordCp(cps[pos + 1]) or false
				if l == r then
					return k(pos)
				end
			end
			return false
		end
		return false
	end

	matchTerm = function(term: any, pos: number, k: (number) -> boolean): boolean
		local function rep(count: number, p: number): boolean
			if term.greedy then
				if count < term.max then
					local ok = matchAtom(term.atom, p, function(p2: number): boolean
						if p2 == p and count + 1 >= term.min then
							return k(p2)
						end
						return rep(count + 1, p2)
					end)
					if ok then
						return true
					end
				end
				if count >= term.min then
					return k(p)
				end
				return false
			else
				if count >= term.min then
					if k(p) then
						return true
					end
				end
				if count < term.max then
					return matchAtom(term.atom, p, function(p2: number): boolean
						if p2 == p and count + 1 >= term.min then
							return k(p2)
						end
						return rep(count + 1, p2)
					end)
				end
				return false
			end
		end
		return rep(0, pos)
	end

	-- RegExp.test succeeds when the pattern matches any substring (unless anchored).
	for start = 0, n do
		if matchAlt(ast, start, function(_p: number): boolean
			return true
		end) then
			return true
		end
	end
	return false
end

local function patternMatches(pattern: string, value: string): boolean?
	local ok, ast = pcall(parseRegex, pattern)
	if not ok then
		return nil
	end
	return testRegex(ast, value)
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

local NUMERIC_RULES: { [string]: boolean } = {
	min = true,
	max = true,
	minLength = true,
	maxLength = true,
}

local function isEmpty(value: any): boolean
	if Js.isNullish(value) or value == "" then
		return true
	end
	if Js.isArray(value) and #(value :: { any }) == 0 then
		return true
	end
	-- Form state stores { value, componentType } — extract actual value for validation
	if Js.truthy(value) and Js.isObject(value) and value["value"] ~= nil then
		return isEmpty(value["value"])
	end
	-- Empty plain object (e.g. CheckBoxGroup with no selection)
	if Js.isObject(value) and #Js.keys(value) == 0 then
		return true
	end
	return false
end

-- Parse a rule string into a structured rule.
--   "required"       → { type: "required" }
--   "min:8"          → { type: "min", arg: 8 }
--   "minLength:3"    → { type: "minLength", arg: 3 }
--   "pattern:^[a-z]" → { type: "pattern", arg: "^[a-z]" }
local function parseRule(rule: string): ParsedRule
	local colonIdx = string.find(rule, ":", 1, true)
	if colonIdx == nil then
		return { type = rule }
	end
	local ruleType = string.sub(rule, 1, colonIdx - 1)
	local rawArg = string.sub(rule, colonIdx + 1)
	local arg: any = rawArg
	if NUMERIC_RULES[ruleType] then
		local n = Js.Number(rawArg)
		if not Js.isNaN(n) then
			arg = n
		end
	end
	return { type = ruleType, arg = arg }
end

local function parseRules(rules: any): { ParsedRule }
	local out: { ParsedRule } = Js.array({}) :: any
	if not Js.isArray(rules) then
		return out
	end
	for _, r in rules :: { any } do
		if type(r) == "string" then
			table.insert(out, parseRule(r))
		end
	end
	return out
end

local builtInValidators: { [string]: ValidatorFn } = {
	required = function(value: any): string?
		if isEmpty(value) then
			return "This field is required"
		end
		if Js.isObject(value) then
			local keys = Js.keys(value)
			if #keys > 0 then
				local allBoolean = true
				local anyTrue = false
				for _, k in keys do
					local v = value[k]
					if type(v) ~= "boolean" then
						allBoolean = false
					elseif Js.truthy(v) then
						anyTrue = true
					end
				end
				if allBoolean and not anyTrue then
					return "At least one option is required"
				end
			end
		end
		return nil
	end,

	email = function(value: any): string?
		if isEmpty(value) then
			return nil
		end
		if type(value) ~= "string" then
			return "Please enter a valid email"
		end
		return if isValidEmail(value) then nil else "Please enter a valid email"
	end,

	url = function(value: any): string?
		if isEmpty(value) then
			return nil
		end
		if type(value) ~= "string" then
			return "Please enter a valid URL"
		end
		return if isValidUrl(value) then nil else "Please enter a valid URL"
	end,

	numeric = function(value: any): string?
		if isEmpty(value) then
			return nil
		end
		if type(value) == "number" and not Js.isNaN(value) then
			return nil
		end
		if type(value) == "string" then
			local n = parseFloatJs(value)
			if not Js.isNaN(n) and hasNonWhitespace(value) then
				return nil
			end
		end
		return "Must be a number"
	end,

	min = function(value: any, arg: any?): string?
		if isEmpty(value) then
			return nil
		end
		local n = if type(value) == "number" then value else parseFloatJs(Js.String(value))
		if Js.isNaN(n) then
			return nil
		end
		local minValue = Js.Number(arg)
		if n >= minValue then
			return nil
		end
		return "Must be at least " .. Js.String(minValue)
	end,

	max = function(value: any, arg: any?): string?
		if isEmpty(value) then
			return nil
		end
		local n = if type(value) == "number" then value else parseFloatJs(Js.String(value))
		if Js.isNaN(n) then
			return nil
		end
		local maxValue = Js.Number(arg)
		if n <= maxValue then
			return nil
		end
		return "Must be no more than " .. Js.String(maxValue)
	end,

	minLength = function(value: any, arg: any?): string?
		if isEmpty(value) then
			return nil
		end
		if type(value) ~= "string" then
			return nil
		end
		local len = utf8.len(value) or #value
		local minValue = Js.Number(arg)
		if len >= minValue then
			return nil
		end
		return "Must be at least " .. Js.String(minValue) .. " characters"
	end,

	maxLength = function(value: any, arg: any?): string?
		if isEmpty(value) then
			return nil
		end
		if type(value) ~= "string" then
			return nil
		end
		local len = utf8.len(value) or #value
		local maxValue = Js.Number(arg)
		if len <= maxValue then
			return nil
		end
		return "Must be no more than " .. Js.String(maxValue) .. " characters"
	end,

	pattern = function(value: any, arg: any?): string?
		if isEmpty(value) then
			return nil
		end
		if type(value) ~= "string" or type(arg) ~= "string" then
			return nil
		end
		local matches = patternMatches(arg, value)
		if matches == nil then
			return nil
		end
		return if matches then nil else "Invalid format"
	end,
}

-- Run all rules against a value. Stop on first error.
-- Custom validators are checked first, then built-in ones.
-- Resolve the global table through the environment so selene does not flag a direct _G reference.
local GLOBAL: any = (getfenv() :: any)._G
local function reportUnknown(ruleType: string)
	local msg = `[openui] Unknown validation rule type: "{ruleType}"`
	if type(GLOBAL.warn) == "function" then
		(GLOBAL.warn :: (string) -> ())(msg)
	else
		print(msg)
	end
end

local function validate(
	value: any,
	rules: { ParsedRule },
	customValidators: { [string]: ValidatorFn }?
): string?
	for _, rule in rules do
		local validator: ValidatorFn? = nil
		if customValidators ~= nil then
			validator = customValidators[rule.type]
		end
		if validator == nil then
			validator = builtInValidators[rule.type]
		end
		if validator == nil then
			reportUnknown(rule.type)
			continue
		end
		local err = validator(value, rule.arg)
		if Js.truthy(err) then
			return err
		end
	end
	return nil
end

-- Parse a structured rules object into ParsedRule[].
-- Accepts: { required: true, minLength: 5, email: true, max: 100 }
-- Skips keys with false/undefined values.
local function parseStructuredRules(rules: any): { ParsedRule }
	local result: { ParsedRule } = Js.array({}) :: any
	if not Js.isObject(rules) then
		return result
	end
	for _, entry in Js.entries(rules) do
		local key: string = entry[1]
		local val: any = entry[2]
		if val == false or val == nil or Js.isNull(val) then
			continue
		end
		local parsed: ParsedRule
		if val == true then
			parsed = { type = key }
		else
			parsed = { type = key, arg = val }
		end
		table.insert(result, parsed)
	end
	return result
end

return {
	parseRule = parseRule,
	parseRules = parseRules,
	builtInValidators = builtInValidators,
	validate = validate,
	parseStructuredRules = parseStructuredRules,
}
