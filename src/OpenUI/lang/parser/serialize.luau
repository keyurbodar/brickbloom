--!strict
-- ElementNode → openui-lang source text serializer
-- Inverse of the parse + materialize pipeline.

local Ast = require("./ast")
local Builtins = require("./builtins")
local Js = require("../js")
local Json = require("../json")
local Parser = require("./parser")
local Types = require("./types")

export type SerializeOptions = {
	stateDeclarations: { [string]: any }?,
}

-- ─── Operator precedence (mirrors expressions.ts) ────────────────────────────

local PRECEDENCE: { [string]: number } = {
	["||"] = 2,
	["&&"] = 3,
	["=="] = 4,
	["!="] = 4,
	[">"] = 5,
	["<"] = 5,
	[">="] = 5,
	["<="] = 5,
	["+"] = 6,
	["-"] = 6,
	["*"] = 7,
	["/"] = 7,
	["%"] = 7,
}

-- ─── Statement collector ─────────────────────────────────────────────────────

type CollectedStatement = {
	id: string,
	text: string,
}

type StatementCollector = {
	statements: { CollectedStatement },
	registered: { [string]: boolean },
}

local function newCollector(): StatementCollector
	return { statements = {}, registered = {} }
end

-- Register an ElementNode as a named statement. Returns the statementId for use as a reference.
local function collectorRegister(collector: StatementCollector, id: string, text: string)
	if collector.registered[id] then
		return
	end
	collector.registered[id] = true
	table.insert(collector.statements, { id = id, text = text })
end

local function collectorHas(collector: StatementCollector, id: string): boolean
	return collector.registered[id] == true
end

local function collectorGetStatements(collector: StatementCollector): { CollectedStatement }
	return collector.statements
end

-- ─── AST node serializer ─────────────────────────────────────────────────────

local serializeASTNode: (any, any) -> string
local operand: (any, number, any) -> string

-- An operand, in parens when it binds looser than `min` (precedences as in expressions.ts).
operand = function(node: any, min: number, calls: any): string
	local inner = serializeASTNode(node, calls)
	local prec
	if node.k == "Ternary" then
		prec = 1
	elseif node.k == "BinOp" then
		prec = PRECEDENCE[node.op] or 0
	elseif node.k == "UnaryOp" then
		prec = 8
	else
		prec = 10
	end
	if prec < min then
		return "(" .. inner .. ")"
	end
	return inner
end

-- `calls` are the library's call names (built-ins, functions, actions), written with `@`.
serializeASTNode = function(node: any, calls: any): string
	local k = node.k
	if k == "Str" then
		return Json.encode(node.v)
	elseif k == "Num" then
		return Js.String(node.v)
	elseif k == "Bool" then
		return if node.v then "true" else "false"
	elseif k == "Null" then
		return "null"
	elseif k == "Ph" then
		return node.n
	elseif k == "StateRef" then
		return node.n -- already includes $ prefix
	elseif k == "RuntimeRef" then
		return node.n
	elseif k == "Arr" then
		local parts: { string } = {}
		for _, el in node.els do
			table.insert(parts, serializeASTNode(el, calls))
		end
		return "[" .. table.concat(parts, ", ") .. "]"
	elseif k == "Obj" then
		local parts: { string } = {}
		for _, entry in node.entries do
			local key = entry[1]
			local v = entry[2]
			local keyText = if string.match(key, "^[A-Za-z_$][%w_$]*$") then key else Json.encode(key)
			table.insert(parts, keyText .. ": " .. serializeASTNode(v, calls))
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	elseif k == "BinOp" then
		-- Left-associative: an operand on the right that binds no tighter needs its parens.
		local prec = PRECEDENCE[node.op] or 0
		return operand(node.left, prec, calls)
			.. " "
			.. node.op
			.. " "
			.. operand(node.right, prec + 1, calls)
	elseif k == "UnaryOp" then
		return node.op .. operand(node.operand, 8, calls)
	elseif k == "Ternary" then
		-- A ternary inside a branch reads more easily in parens.
		return operand(node.cond, 2, calls)
			.. " ? "
			.. operand(node["then"], 2, calls)
			.. " : "
			.. operand(node["else"], 2, calls)
	elseif k == "Member" then
		return operand(node.obj, 9, calls) .. "." .. node.field
	elseif k == "Index" then
		return operand(node.obj, 9, calls) .. "[" .. serializeASTNode(node.index, calls) .. "]"
	elseif k == "Assign" then
		return node.target .. " = " .. serializeASTNode(node.value, calls)
	elseif k == "Comp" then
		local parts: { string } = {}
		for _, arg in node.args do
			table.insert(parts, serializeASTNode(arg, calls))
		end
		local name: string = node.name
		local args = table.concat(parts, ", ")
		-- Built-ins, library functions and actions (not Action) → @-prefix
		if calls ~= nil and calls[name] ~= nil and name ~= "Action" then
			return "@" .. name .. "(" .. args .. ")"
		end
		-- Action, reserved calls (Query/Mutation), catalog components → no prefix
		return name .. "(" .. args .. ")"
	elseif k == "Ref" then
		-- Ref nodes should not appear after materialization, but handle defensively
		return node.n :: string
	end
	return "null"
end

-- ─── Value serializer ────────────────────────────────────────────────────────

local serializeElementExpr: (any, any, any) -> string
local serializeValue: (any, any, any) -> string

-- Serialize an ElementNode — either as a reference (if it has statementId) or inline.
local function serializeElementValue(node: any, paramMap: any, collector: StatementCollector): string
	if Js.truthy(node.statementId) then
		-- Register as separate statement if not already registered
		if not collectorHas(collector, node.statementId) then
			-- Serialize the expression first (depth-first → children registered before parent)
			local expr = serializeElementExpr(node, paramMap, collector)
			collectorRegister(collector, node.statementId, node.statementId .. " = " .. expr)
		end
		-- Emit bare reference
		return node.statementId
	end
	-- Inline (no statementId)
	return serializeElementExpr(node, paramMap, collector)
end

serializeValue = function(value: any, paramMap: any, collector: StatementCollector): string
	if Js.isNullish(value) then
		return "null"
	end
	local t = type(value)
	if t == "string" then
		return Json.encode(value)
	end
	if t == "number" then
		return Js.String(value)
	end
	if t == "boolean" then
		return if value then "true" else "false"
	end

	-- ElementNode — check before isASTNode (they don't overlap, but order is clear)
	if Types.isElementNode(value) then
		return serializeElementValue(value, paramMap, collector)
	end

	-- ASTNode (surviving runtime expressions in dynamic props)
	if Ast.isASTNode(value) then
		return serializeASTNode(value, Builtins.getCallDefs(paramMap))
	end

	-- Array
	if Js.isArray(value) then
		local items: { string } = {}
		for _, el in value do
			table.insert(items, serializeValue(el, paramMap, collector))
		end
		return "[" .. table.concat(items, ", ") .. "]"
	end

	-- Plain object
	if t == "table" then
		local entries: { string } = {}
		for _, entry in Js.entries(value) do
			local key = entry[1]
			local v = entry[2]
			table.insert(entries, key .. ": " .. serializeValue(v, paramMap, collector))
		end
		return "{" .. table.concat(entries, ", ") .. "}"
	end

	return "null"
end

-- ─── ElementNode → expression string ─────────────────────────────────────────

serializeElementExpr = function(node: any, paramMap: any, collector: StatementCollector): string
	local def = paramMap[node.typeName]

	if def then
		-- Map named props back to positional args using ParamMap order
		local args: { string } = {}
		for _, param in def.params do
			local val = node.props[param.name]
			table.insert(args, serializeValue(val, paramMap, collector))
		end

		-- Trim trailing null/undefined/default args
		while #args > 0 do
			local last = args[#args]
			if last ~= "null" then
				break
			end
			local paramIdx = #args
			local param = def.params[paramIdx]
			if not param then
				break
			end
			-- Only trim if the param is optional or has a default matching null
			if param.required then
				break
			end
			table.remove(args)
		end

		return node.typeName .. "(" .. table.concat(args, ", ") .. ")"
	end

	-- Unknown component — fallback to Object.keys() order
	local fallbackArgs: { string } = {}
	for _, key in Js.keys(node.props) do
		table.insert(fallbackArgs, serializeValue(node.props[key], paramMap, collector))
	end
	return node.typeName .. "(" .. table.concat(fallbackArgs, ", ") .. ")"
end

-- ─── State declaration serializer ────────────────────────────────────────────

local function serializeStateDeclarations(
	stateDeclarations: { [string]: any },
	paramMap: any,
	collector: StatementCollector
): { string }
	local lines: { string } = {}
	for _, entry in Js.entries(stateDeclarations) do
		local name = entry[1]
		local value = entry[2]
		-- Auto-declared null defaults ($var = null) can be omitted for cleaner output
		if Js.isNull(value) then
			continue
		end
		table.insert(lines, name .. " = " .. serializeValue(value, paramMap, collector))
	end
	return lines
end

-- ─── Public API ──────────────────────────────────────────────────────────────

-- Convert an ElementNode tree back to openui-lang source text.
-- Output is compatible with `mergeStatements()` for patching existing programs.
local function jsonToOpenUI(json: any, library: any, options: SerializeOptions?): string
	local paramMap = Parser.compileSchema(library.toJSONSchema(library))
	local collector = newCollector()

	-- Serialize root — this recursively registers all child statements
	local rootExpr = serializeElementExpr(json, paramMap, collector)
	local rootId = if Js.truthy(json.statementId) then json.statementId else "root"

	-- Build output: root first, then children (depth-first post-order), then state
	local lines: { string } = {}

	-- Root statement
	table.insert(lines, rootId .. " = " .. rootExpr)

	-- Child statements (already in depth-first post-order from collector)
	for _, stmt in collectorGetStatements(collector) do
		-- Skip root if it was also registered in collector
		if stmt.id ~= rootId then
			table.insert(lines, stmt.text)
		end
	end

	-- State declarations
	if options ~= nil and Js.truthy(options.stateDeclarations) then
		local stateLines = serializeStateDeclarations(options.stateDeclarations :: any, paramMap, collector)
		for _, line in stateLines do
			table.insert(lines, line)
		end
	end

	return table.concat(lines, "\n")
end

return {
	serializeASTNode = serializeASTNode,
	jsonToOpenUI = jsonToOpenUI,
}
