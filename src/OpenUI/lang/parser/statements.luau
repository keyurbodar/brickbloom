--!strict
-- Statement splitter for openui-lang: port of parser/statements.ts.

local Js = require("../js")
local Tokens = require("./tokens")
local T = Tokens.T

export type RawStmt = {
	id: string,
	-- Token type of the LHS identifier — used to classify statement kind
	idTokenType: number,
	tokens: { any },
	-- Source offsets: `start` at the identifier, `end` at the newline (or end of input) closing the statement.
	start: number?,
	["end"]: number?,
}

-- Auto-close unclosed strings and brackets so that partial/streaming input
-- can be parsed without syntax errors.
local function autoClose(input: string): { text: string, wasIncomplete: boolean }
	local stack: { string } = {}
	local inStr: string? = nil
	local esc = false

	for i = 1, #input do
		local c = string.sub(input, i, i)
		if esc then
			esc = false
		elseif c == "\\" and inStr ~= nil then
			esc = true
		elseif inStr ~= nil then
			if c == inStr then
				inStr = nil
			end
		elseif c == '"' or c == "'" then
			inStr = c
		elseif c == "(" or c == "[" or c == "{" then
			table.insert(stack, c)
		elseif c == ")" and stack[#stack] == "(" then
			table.remove(stack)
		elseif c == "]" and stack[#stack] == "[" then
			table.remove(stack)
		elseif c == "}" and stack[#stack] == "{" then
			table.remove(stack)
		end
	end

	local wasIncomplete = inStr ~= nil or #stack > 0
	if not wasIncomplete then
		return { text = input, wasIncomplete = false }
	end

	local out = input
	if inStr ~= nil then
		if esc then
			out ..= "\\"
		end
		out ..= inStr -- close with matching quote
	end
	for j = #stack, 1, -1 do
		local ch = stack[j]
		out ..= if ch == "(" then ")" elseif ch == "[" then "]" else "}"
	end

	return { text = out, wasIncomplete = true }
end

-- Splits the flat token stream into individual statements.
--
-- Each statement has the form `identifier = expression`. Statements are
-- separated by newlines at depth 0 (newlines inside brackets are ignored).
--
-- Accepts `Ident`, `Type`, and `StateVar` as statement identifiers.
-- For StateVar, the id is the full token value including $ (e.g., "$count").
--
-- Invalid lines (no `=`, or no identifier) are silently skipped.
local function split(tokens: { any }): { RawStmt }
	local stmts: { RawStmt } = Js.array({}) :: any
	local pos = 1
	local n = #tokens

	while pos <= n do
		-- Skip blank lines
		while pos <= n and tokens[pos].t == T.Newline do
			pos += 1
		end
		if pos > n or tokens[pos].t == T.EOF then
			break
		end

		-- Expect: Ident|Type|StateVar = expression
		local tok = tokens[pos]
		if tok.t ~= T.Ident and tok.t ~= T.Type and tok.t ~= T.StateVar then
			while pos <= n and tokens[pos].t ~= T.Newline and tokens[pos].t ~= T.EOF do
				pos += 1
			end
			continue
		end
		local id = tok.v :: string
		local idTokenType = tok.t :: number
		pos += 1

		-- Must be followed by `=`
		if pos > n or tokens[pos].t ~= T.Equals then
			while pos <= n and tokens[pos].t ~= T.Newline and tokens[pos].t ~= T.EOF do
				pos += 1
			end
			continue
		end
		pos += 1

		-- Collect expression tokens until a depth-0 newline or EOF.
		-- Track both bracket depth and ternary depth so that multiline
		-- ternary expressions (condition on one line, ? ... : on the next)
		-- are not incorrectly split into separate statements.
		local expr: { any } = Js.array({}) :: any
		local depth = 0
		local ternaryDepth = 0
		while pos <= n and tokens[pos].t ~= T.EOF do
			local tt = tokens[pos].t
			if tt == T.Newline and depth <= 0 and ternaryDepth <= 0 then
				-- Before breaking, look ahead past whitespace/newlines to see if
				-- the next meaningful token is `?` or `:` — if so, the ternary
				-- continues on the next line and we should NOT split here.
				local peek = pos + 1
				while peek <= n and tokens[peek].t == T.Newline do
					peek += 1
				end
				local nextT = if peek <= n then tokens[peek].t else T.EOF
				if nextT == T.Question or (nextT == T.Colon and ternaryDepth > 0) then
					-- Ternary continuation — skip the newline and keep collecting
					pos += 1
					continue
				end
				break -- statement boundary
			end
			if tt == T.Newline then
				pos += 1
				continue
			end -- newline inside bracket/ternary — skip
			if tt == T.LParen or tt == T.LBrack or tt == T.LBrace then
				depth += 1
			elseif (tt == T.RParen or tt == T.RBrack or tt == T.RBrace) and depth > 0 then
				depth -= 1
				-- Track ternary ? and : at bracket depth 0 (colons inside {} are object key separators)
			elseif tt == T.Question and depth == 0 then
				ternaryDepth += 1
			elseif tt == T.Colon and depth == 0 and ternaryDepth > 0 then
				ternaryDepth -= 1
			end
			table.insert(expr, tokens[pos])
			pos += 1
		end

		if #expr > 0 then
			local endTok = tokens[pos]
			table.insert(stmts, {
				id = id,
				idTokenType = idTokenType,
				tokens = expr,
				start = tok.start,
				["end"] = if endTok then endTok.start else nil,
			})
		end
	end

	return stmts
end

return {
	autoClose = autoClose,
	split = split,
}
