--!strict
-- Lexer for openui-lang

local Js = require("../js")
local Json = require("../json")
local Tokens = require("./tokens")
local T = Tokens.T

local function ch(s: string, index: number): string
	-- 0-based index into a byte string.
	return string.sub(s, index + 1, index + 1)
end

local function tok(t: number, v: any?, start: number?): any
	local o = Js.object({ t = t })
	if v ~= nil then
		o.v = v
	end
	if start ~= nil then
		o.start = start
	end
	return o
end

-- Tokenize an openui-lang source string into a flat token array.
--
-- Handles all token types: identifiers, literals, operators,
-- state variables ($name), dot access, ternary.
local function tokenize(src: string): { any }
	local tokens: { any } = Js.array({})
	local i = 0
	local n = #src

	while i < n do
		-- Skip horizontal whitespace (not newlines — they're significant)
		while i < n and (ch(src, i) == " " or ch(src, i) == "\t" or ch(src, i) == "\r") do
			i += 1
		end
		if i >= n then
			break
		end

		local c = ch(src, i)

		-- ── Newline ────────────────────────────────────────────────────────
		if c == "\n" then
			table.insert(tokens, tok(T.Newline, nil, i))
			i += 1
			continue
		end

		-- ── Single-character punctuation (brackets, comma, colon) ─────────
		if c == "(" then
			table.insert(tokens, tok(T.LParen))
			i += 1
			continue
		end
		if c == ")" then
			table.insert(tokens, tok(T.RParen))
			i += 1
			continue
		end
		if c == "[" then
			table.insert(tokens, tok(T.LBrack))
			i += 1
			continue
		end
		if c == "]" then
			table.insert(tokens, tok(T.RBrack))
			i += 1
			continue
		end
		if c == "{" then
			table.insert(tokens, tok(T.LBrace))
			i += 1
			continue
		end
		if c == "}" then
			table.insert(tokens, tok(T.RBrace))
			i += 1
			continue
		end
		if c == "," then
			table.insert(tokens, tok(T.Comma))
			i += 1
			continue
		end
		if c == ":" then
			table.insert(tokens, tok(T.Colon))
			i += 1
			continue
		end

		-- ── Equals / EqEq ─────────────────────────────────────────────────
		if c == "=" then
			if i + 1 < n and ch(src, i + 1) == "=" then
				table.insert(tokens, tok(T.EqEq))
				i += 2
			else
				table.insert(tokens, tok(T.Equals))
				i += 1
			end
			continue
		end

		-- ── Not / NotEq ───────────────────────────────────────────────────
		if c == "!" then
			if i + 1 < n and ch(src, i + 1) == "=" then
				table.insert(tokens, tok(T.NotEq))
				i += 2
			else
				table.insert(tokens, tok(T.Not))
				i += 1
			end
			continue
		end

		-- ── Greater / GreaterEq ───────────────────────────────────────────
		if c == ">" then
			if i + 1 < n and ch(src, i + 1) == "=" then
				table.insert(tokens, tok(T.GreaterEq))
				i += 2
			else
				table.insert(tokens, tok(T.Greater))
				i += 1
			end
			continue
		end

		-- ── Less / LessEq ────────────────────────────────────────────────
		if c == "<" then
			if i + 1 < n and ch(src, i + 1) == "=" then
				table.insert(tokens, tok(T.LessEq))
				i += 2
			else
				table.insert(tokens, tok(T.Less))
				i += 1
			end
			continue
		end

		-- ── And (&&) ──────────────────────────────────────────────────────
		if c == "&" then
			if i + 1 < n and ch(src, i + 1) == "&" then
				table.insert(tokens, tok(T.And))
				i += 2
			else
				table.insert(tokens, tok(T.And))
				i += 1
			end
			continue
		end

		-- ── Or (||) ───────────────────────────────────────────────────────
		if c == "|" then
			if i + 1 < n and ch(src, i + 1) == "|" then
				table.insert(tokens, tok(T.Or))
				i += 2
			else
				table.insert(tokens, tok(T.Or))
				i += 1
			end
			continue
		end

		-- ── Dot ───────────────────────────────────────────────────────────
		if c == "." then
			table.insert(tokens, tok(T.Dot))
			i += 1
			continue
		end

		-- ── Question ──────────────────────────────────────────────────────
		if c == "?" then
			table.insert(tokens, tok(T.Question))
			i += 1
			continue
		end

		-- ── Plus ──────────────────────────────────────────────────────────
		if c == "+" then
			table.insert(tokens, tok(T.Plus))
			i += 1
			continue
		end

		-- ── Star ──────────────────────────────────────────────────────────
		if c == "*" then
			table.insert(tokens, tok(T.Star))
			i += 1
			continue
		end

		-- ── Line comment: // or # to the end of the line ─────────────────
		if c == "#" or (c == "/" and i + 1 < n and ch(src, i + 1) == "/") then
			while i < n and ch(src, i) ~= "\n" do
				i += 1
			end
			continue
		end

		-- ── Slash ─────────────────────────────────────────────────────────
		if c == "/" then
			table.insert(tokens, tok(T.Slash))
			i += 1
			continue
		end

		-- ── Percent ───────────────────────────────────────────────────────
		if c == "%" then
			table.insert(tokens, tok(T.Percent))
			i += 1
			continue
		end

		-- ── String literal: "..." ─────────────────────────────────────────
		if c == '"' then
			local start = i
			i += 1 -- skip opening quote
			local isClosed = false
			-- Fast-forward to the closing quote, respecting escapes
			while i < n do
				if ch(src, i) == "\\" then
					i += 2 -- skip backslash and the escaped character
				elseif ch(src, i) == '"' then
					i += 1 -- include the closing quote
					isClosed = true
					break
				else
					i += 1
				end
			end
			local rawString = string.sub(src, start + 1, i)
			local decoded, ok = nil, false
			-- Let the JSON parser handle all unescaping (\n, \t, \uXXXX, etc.)
			-- If the string is incomplete (streaming), we add a closing quote to parse what we have so far.
			local validJsonString = if isClosed then rawString else rawString .. '"'
			local parseOk, parsed = pcall(Json.decode, validJsonString)
			if parseOk then
				decoded = parsed
				ok = true
			end
			if ok then
				table.insert(tokens, tok(T.Str, decoded))
			else
				-- Fallback if JSON.parse fails (e.g., malformed unicode escape during streaming)
				-- Strip the quotes and return the raw text so the UI doesn't crash
				local stripped = string.gsub(string.gsub(rawString, '^"', ""), '"$', "")
				table.insert(tokens, tok(T.Str, stripped))
			end
			continue
		end

		-- ── String literal: '...' (single quotes) ────────────────────────
		if c == "'" then
			i += 1 -- skip opening quote
			local result = ""
			local isClosed = false
			while i < n do
				if ch(src, i) == "\\" then
					i += 1 -- skip backslash
					if i < n then
						local esc = ch(src, i)
						if esc == "'" then
							result ..= "'"
						elseif esc == "\\" then
							result ..= "\\"
						elseif esc == "n" then
							result ..= "\n"
						elseif esc == "t" then
							result ..= "\t"
						else
							result ..= esc -- pass through other escaped chars
						end
						i += 1
					end
				elseif ch(src, i) == "'" then
					i += 1 -- skip closing quote
					isClosed = true
					break
				else
					result ..= ch(src, i)
					i += 1
				end
			end
			-- consumed for streaming parity with double-quote path
			local _ = isClosed
			table.insert(tokens, tok(T.Str, result))
			continue
		end

		-- ── Minus: negative number literal or subtraction operator ────────
		if c == "-" then
			local prev = if #tokens > 0 then tokens[#tokens] else nil
			local afterValue = prev ~= nil
				and (
					prev.t == T.Num
					or prev.t == T.Str
					or prev.t == T.Ident
					or prev.t == T.Type
					or prev.t == T.RParen
					or prev.t == T.RBrack
					or prev.t == T.True
					or prev.t == T.False
					or prev.t == T.Null
					or prev.t == T.StateVar
					or prev.t == T.BuiltinCall
				)

			local nextc = if i + 1 < n then ch(src, i + 1) else ""
			if not afterValue and i + 1 < n and nextc >= "0" and nextc <= "9" then
				-- Negative number literal — fall through to number parsing below
			else
				-- Binary subtraction operator (or unary minus handled by expression parser)
				table.insert(tokens, tok(T.Minus))
				i += 1
				continue
			end
		end

		-- ── Number literal: 42, -3, 1.5, 1e10 ────────────────────────────
		local isDigit = c >= "0" and c <= "9"
		local isNegDigit = c == "-" and i + 1 < n and ch(src, i + 1) >= "0" and ch(src, i + 1) <= "9"
		if isDigit or isNegDigit then
			local start = i
			if ch(src, i) == "-" then
				i += 1 -- optional minus
			end
			while i < n and ch(src, i) >= "0" and ch(src, i) <= "9" do
				i += 1 -- integer part
			end
			if
				i < n
				and ch(src, i) == "."
				and i + 1 < n
				and ch(src, i + 1) >= "0"
				and ch(src, i + 1) <= "9"
			then
				-- optional decimal — only if a digit follows the dot
				i += 1
				while i < n and ch(src, i) >= "0" and ch(src, i) <= "9" do
					i += 1
				end
			end
			if i < n and (ch(src, i) == "e" or ch(src, i) == "E") then
				-- optional exponent
				i += 1
				if i < n and (ch(src, i) == "+" or ch(src, i) == "-") then
					i += 1
				end
				while i < n and ch(src, i) >= "0" and ch(src, i) <= "9" do
					i += 1
				end
			end
			table.insert(tokens, tok(T.Num, Js.Number(string.sub(src, start + 1, i))))
			continue
		end

		-- ── State variable: $identifier ───────────────────────────────────
		if
			c == "$"
			and i + 1 < n
			and (
				(ch(src, i + 1) >= "a" and ch(src, i + 1) <= "z")
				or (ch(src, i + 1) >= "A" and ch(src, i + 1) <= "Z")
				or ch(src, i + 1) == "_"
			)
		then
			local start = i
			i += 1 -- skip $
			while
				i < n
				and (
					(ch(src, i) >= "a" and ch(src, i) <= "z")
					or (ch(src, i) >= "A" and ch(src, i) <= "Z")
					or (ch(src, i) >= "0" and ch(src, i) <= "9")
					or ch(src, i) == "_"
				)
			do
				i += 1
			end
			table.insert(tokens, tok(T.StateVar, string.sub(src, start + 1, i), start))
			continue
		end

		-- ── Keyword or identifier ─────────────────────────────────────────
		local isAlpha = (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c == "_"
		if isAlpha then
			local start = i
			while
				i < n
				and (
					(ch(src, i) >= "a" and ch(src, i) <= "z")
					or (ch(src, i) >= "A" and ch(src, i) <= "Z")
					or (ch(src, i) >= "0" and ch(src, i) <= "9")
					or ch(src, i) == "_"
				)
			do
				i += 1
			end
			local word = string.sub(src, start + 1, i)
			if word == "true" then
				table.insert(tokens, tok(T.True))
				continue
			end
			if word == "false" then
				table.insert(tokens, tok(T.False))
				continue
			end
			if word == "null" then
				table.insert(tokens, tok(T.Null))
				continue
			end
			-- PascalCase → component type name; lowercase → variable reference
			local kind = if c >= "A" and c <= "Z" then T.Type else T.Ident
			table.insert(tokens, tok(kind, word, start))
			continue
		end

		-- ── Builtin call: @identifier ───────────────────────────────────
		if
			c == "@"
			and i + 1 < n
			and (
				(ch(src, i + 1) >= "a" and ch(src, i + 1) <= "z")
				or (ch(src, i + 1) >= "A" and ch(src, i + 1) <= "Z")
				or ch(src, i + 1) == "_"
			)
		then
			i += 1 -- skip @
			local start = i
			while
				i < n
				and (
					(ch(src, i) >= "a" and ch(src, i) <= "z")
					or (ch(src, i) >= "A" and ch(src, i) <= "Z")
					or (ch(src, i) >= "0" and ch(src, i) <= "9")
					or ch(src, i) == "_"
				)
			do
				i += 1
			end
			table.insert(tokens, tok(T.BuiltinCall, string.sub(src, start + 1, i)))
			continue
		end

		i += 1 -- skip any other character (e.g. emojis)
	end

	table.insert(tokens, tok(T.EOF, nil, n))
	return tokens
end

return {
	tokenize = tokenize,
}
