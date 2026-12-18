--!strict
-- Pratt precedence expression parser for openui-lang

local Js = require("../js")
local Builtins = require("./builtins")
local Tokens = require("./tokens")

local isBuiltin = Builtins.isBuiltin
local T = Tokens.T

-- ── Precedence levels (from spec Section 2.11) ─────────────────────────────
local PREC_TERNARY = 1
local PREC_OR = 2
local PREC_AND = 3
local PREC_EQ = 4
local PREC_CMP = 5
local PREC_ADD = 6
local PREC_MUL = 7
local PREC_UNARY = 8
local PREC_MEMBER = 9

-- Parse a token array into an AST node using a Pratt (top-down operator
-- precedence) parser.
local function parseExpression(tokens: { any }): any
	local pos = 1 -- 1-based index into tokens; TS `pos` is 0-based

	local function cur(): any
		return tokens[pos] or { t = T.EOF }
	end
	local function adv(): any
		local tok = cur()
		pos += 1
		return tok
	end
	local function eat(kind: number)
		if cur().t == kind then
			pos += 1
		end
	end

	-- ── Infix precedence lookup ─────────────────────────────────────────────
	local function getInfixPrec(tok: any): number
		local t = tok.t
		if t == T.Question then
			return PREC_TERNARY
		elseif t == T.Or then
			return PREC_OR
		elseif t == T.And then
			return PREC_AND
		elseif t == T.EqEq or t == T.NotEq then
			return PREC_EQ
		elseif t == T.Greater or t == T.Less or t == T.GreaterEq or t == T.LessEq then
			return PREC_CMP
		elseif t == T.Plus or t == T.Minus then
			return PREC_ADD
		elseif t == T.Star or t == T.Slash or t == T.Percent then
			return PREC_MUL
		elseif t == T.Dot or t == T.LBrack then
			return PREC_MEMBER
		end
		return 0
	end

	local parseExpr: (number?) -> any
	local parsePrefix: () -> any
	local parseInfix: (any) -> any
	local parseComp: () -> any
	local parseArr: () -> any
	local parseObj: () -> any

	-- ── Main Pratt loop ─────────────────────────────────────────────────────
	parseExpr = function(minPrec: number?): any
		local prec = if minPrec ~= nil then minPrec else 0
		local left = parsePrefix()
		while getInfixPrec(cur()) > prec do
			left = parseInfix(left)
		end
		return left
	end

	-- ── Prefix / atoms ─────────────────────────────────────────────────────
	parsePrefix = function(): any
		local tok = cur()

		-- String literal
		if tok.t == T.Str then
			adv()
			return { k = "Str", v = tok.v }
		end

		-- Number literal
		if tok.t == T.Num then
			adv()
			return { k = "Num", v = tok.v }
		end

		-- Boolean literals
		if tok.t == T.True then
			adv()
			return { k = "Bool", v = true }
		end
		if tok.t == T.False then
			adv()
			return { k = "Bool", v = false }
		end

		-- Null literal
		if tok.t == T.Null then
			adv()
			return { k = "Null" }
		end

		-- Array
		if tok.t == T.LBrack then
			return parseArr()
		end

		-- Object
		if tok.t == T.LBrace then
			return parseObj()
		end

		-- State variable — may be assignment or reference
		if tok.t == T.StateVar then
			local name = tok.v
			adv()
			-- Check for assignment: $var = expr (Equals, NOT EqEq)
			if cur().t == T.Equals then
				adv() -- consume =
				local value = parseExpr(0)
				return { k = "Assign", target = name, value = value }
			end
			return { k = "StateRef", n = name }
		end

		-- PascalCase — component call or reference
		if tok.t == T.Type then
			local name = tok.v
			-- Builtins (Count, Each, Set, Run, etc.) require @-prefix — only Action is exempt
			local nextTok = tokens[pos + 1]
			if nextTok ~= nil and nextTok.t == T.LParen and (not isBuiltin(name) or name == "Action") then
				return parseComp()
			end
			adv()
			return { k = "Ref", n = name }
		end

		-- @-prefixed builtin call: @Count(...), @Each(...), @Set(...), etc.
		if tok.t == T.BuiltinCall then
			local nextTok = tokens[pos + 1]
			if nextTok ~= nil and nextTok.t == T.LParen then
				local call = parseComp()
				if call.k == "Comp" and not isBuiltin(call.name) then
					call.fn = true
				end
				return call
			end
			adv()
			return { k = "Ref", n = tok.v }
		end

		-- Lowercase identifier — reference
		if tok.t == T.Ident then
			adv()
			return { k = "Ref", n = tok.v }
		end

		-- Unary NOT
		if tok.t == T.Not then
			adv()
			return { k = "UnaryOp", op = "!", operand = parseExpr(PREC_UNARY) }
		end

		-- Unary negation
		if tok.t == T.Minus then
			adv()
			return { k = "UnaryOp", op = "-", operand = parseExpr(PREC_UNARY) }
		end

		-- Grouped expression
		if tok.t == T.LParen then
			adv() -- skip (
			local inner = parseExpr(0)
			eat(T.RParen)
			return inner
		end

		-- Unknown token — skip and return Null
		adv()
		return { k = "Null" }
	end

	-- ── Infix / postfix ────────────────────────────────────────────────────
	parseInfix = function(left: any): any
		local tok = cur()

		-- Arithmetic: + -
		if tok.t == T.Plus then
			adv()
			return { k = "BinOp", op = "+", left = left, right = parseExpr(PREC_ADD) }
		end
		if tok.t == T.Minus then
			adv()
			return { k = "BinOp", op = "-", left = left, right = parseExpr(PREC_ADD) }
		end

		-- Arithmetic: * / %
		if tok.t == T.Star then
			adv()
			return { k = "BinOp", op = "*", left = left, right = parseExpr(PREC_MUL) }
		end
		if tok.t == T.Slash then
			adv()
			return { k = "BinOp", op = "/", left = left, right = parseExpr(PREC_MUL) }
		end
		if tok.t == T.Percent then
			adv()
			return { k = "BinOp", op = "%", left = left, right = parseExpr(PREC_MUL) }
		end

		-- Equality: == !=
		if tok.t == T.EqEq then
			adv()
			return { k = "BinOp", op = "==", left = left, right = parseExpr(PREC_EQ) }
		end
		if tok.t == T.NotEq then
			adv()
			return { k = "BinOp", op = "!=", left = left, right = parseExpr(PREC_EQ) }
		end

		-- Comparison: > < >= <=
		if tok.t == T.Greater then
			adv()
			return { k = "BinOp", op = ">", left = left, right = parseExpr(PREC_CMP) }
		end
		if tok.t == T.Less then
			adv()
			return { k = "BinOp", op = "<", left = left, right = parseExpr(PREC_CMP) }
		end
		if tok.t == T.GreaterEq then
			adv()
			return { k = "BinOp", op = ">=", left = left, right = parseExpr(PREC_CMP) }
		end
		if tok.t == T.LessEq then
			adv()
			return { k = "BinOp", op = "<=", left = left, right = parseExpr(PREC_CMP) }
		end

		-- Logical AND
		if tok.t == T.And then
			adv()
			return { k = "BinOp", op = "&&", left = left, right = parseExpr(PREC_AND) }
		end

		-- Logical OR
		if tok.t == T.Or then
			adv()
			return { k = "BinOp", op = "||", left = left, right = parseExpr(PREC_OR) }
		end

		-- Ternary: cond ? then : else (right-associative)
		if tok.t == T.Question then
			adv() -- consume ?
			local thenExpr = parseExpr(0)
			eat(T.Colon)
			local elseExpr = parseExpr(0) -- right-assoc: parse at lowest prec
			return { k = "Ternary", cond = left, ["then"] = thenExpr, ["else"] = elseExpr }
		end

		-- Member access: obj.field
		if tok.t == T.Dot then
			adv() -- consume .
			local fieldTok = cur()
			local field
			if
				fieldTok.t == T.Ident
				or fieldTok.t == T.Type
				or fieldTok.t == T.Str
				or fieldTok.t == T.Num
			then
				adv()
				field = Js.String(fieldTok.v)
			elseif fieldTok.t == T.StateVar then
				adv()
				field = string.gsub(fieldTok.v, "^%$", "")
			else
				adv()
				field = "?"
			end
			return { k = "Member", obj = left, field = field }
		end

		-- Index access: obj[expr]
		if tok.t == T.LBrack then
			adv() -- consume [
			local index = parseExpr(0)
			eat(T.RBrack)
			return { k = "Index", obj = left, index = index }
		end

		-- Fallback — should not be reached if getInfixPrec is correct
		return left
	end

	-- ── Compound parsers ───────────────────────────────────────────────────

	-- Parse `TypeName(arg1, arg2, ...)`
	parseComp = function(): any
		local name = cur().v
		adv() -- consume TypeName
		eat(T.LParen)
		local args = Js.array({})
		while cur().t ~= T.RParen and cur().t ~= T.EOF do
			table.insert(args, parseExpr(0))
			if cur().t == T.Comma then
				adv()
			end
		end
		eat(T.RParen)
		return { k = "Comp", name = name, args = args }
	end

	-- Parse `[elem1, elem2, ...]`
	parseArr = function(): any
		adv() -- skip [
		local els = Js.array({})
		while cur().t ~= T.RBrack and cur().t ~= T.EOF do
			table.insert(els, parseExpr(0))
			if cur().t == T.Comma then
				adv()
			end
		end
		eat(T.RBrack)
		return { k = "Arr", els = els }
	end

	-- Parse `{ key: value, ... }`
	parseObj = function(): any
		adv() -- skip {
		local entries = Js.array({})
		while cur().t ~= T.RBrace and cur().t ~= T.EOF do
			local kt = cur()
			local key
			if kt.t == T.Ident or kt.t == T.Str or kt.t == T.Type or kt.t == T.Num then
				adv()
				key = Js.String(kt.v)
			elseif kt.t == T.StateVar then
				adv()
				key = string.gsub(kt.v, "^%$", "")
			else
				adv()
				key = "?"
			end
			eat(T.Colon)
			table.insert(entries, Js.array({ key, parseExpr(0) }))
			if cur().t == T.Comma then
				adv()
			end
		end
		eat(T.RBrace)
		return { k = "Obj", entries = entries }
	end

	return parseExpr(0)
end

return {
	parseExpression = parseExpression,
}
