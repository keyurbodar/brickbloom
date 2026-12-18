--!strict
-- OpenUI Lang parser: port of parser/parser.ts.

local Js = require("../js")
local Evaluator = require("../runtime/evaluator")
local Ast = require("./ast")
local Builtins = require("./builtins")
local Expressions = require("./expressions")
local Lexer = require("./lexer")
local Materialize = require("./materialize")
local Statements = require("./statements")
local Tokens = require("./tokens")
local Types = require("./types")
local Validation = require("./validation")

local T = Tokens.T

local isASTNode = Ast.isASTNode
local walkAST = Ast.walkAST
local isElementNode = Types.isElementNode
local parseExpression = Expressions.parseExpression
local tokenize = Lexer.tokenize
local autoClose = Statements.autoClose
local split = Statements.split
local materializeExpr = Materialize.materializeExpr
local materializeValue = Materialize.materializeValue
local withStatement = Materialize.withStatement
local withStatementId = Materialize.withStatementId
local getSchemaDefaultValue = Validation.getSchemaDefaultValue
local pushValidationIssue = Validation.pushValidationIssue

export type Parser = {
	parse: (string) -> any,
}

export type StreamParser = {
	push: (string, boolean?) -> any,
	set: (string, boolean?) -> any,
	getResult: (boolean?) -> any,
}

-- ─────────────────────────────────────────────────────────────────────────────
-- Small helpers
-- ─────────────────────────────────────────────────────────────────────────────

local function mapGet(container: any, key: any): any
	if container == nil then
		return nil
	end
	if type(container.get) == "function" then
		return container:get(key)
	end
	return container[key]
end

-- Insertion-ordered map for internal use.
local function newOrderedMap()
	return { values = {} :: { [any]: any }, order = {} :: { any }, count = 0 }
end

local function omapSet(m: any, k: any, v: any)
	if m.values[k] == nil then
		table.insert(m.order, k)
		m.count += 1
	end
	m.values[k] = v
end

local function omapGet(m: any, k: any): any
	return m.values[k]
end

local function omapHas(m: any, k: any): boolean
	return m.values[k] ~= nil
end

local function omapValues(m: any): { any }
	local out: { any } = Js.array({}) :: any
	for _, k in m.order do
		local v = m.values[k]
		if v ~= nil then
			table.insert(out, v)
		end
	end
	return out
end

local function omapKeys(m: any): { any }
	local out: { any } = Js.array({}) :: any
	for _, k in m.order do
		if m.values[k] ~= nil then
			table.insert(out, k)
		end
	end
	return out
end

local function omapClear(m: any)
	m.values = {}
	m.order = {}
	m.count = 0
end

local function omapCopy(m: any)
	local copy = newOrderedMap()
	for _, k in m.order do
		local v = m.values[k]
		if v ~= nil then
			omapSet(copy, k, v)
		end
	end
	return copy
end

local function newOrderedSet()
	return { map = {} :: { [any]: boolean }, order = {} :: { any } }
end

local function osetAdd(s: any, k: any)
	if not s.map[k] then
		s.map[k] = true
		table.insert(s.order, k)
	end
end

local function osetValues(s: any): { any }
	local out: { any } = Js.array({}) :: any
	for _, k in s.order do
		if s.map[k] then
			table.insert(out, k)
		end
	end
	return out
end

local function splitLines(s: string): { string }
	local out: { string } = {}
	local start = 1
	while true do
		local nl = string.find(s, "\n", start, true)
		if nl == nil then
			table.insert(out, string.sub(s, start))
			break
		end
		table.insert(out, string.sub(s, start, nl - 1))
		start = nl + 1
	end
	return out
end

local TRIM_SPACE = "[%s\u{FEFF}\u{A0}\u{2028}\u{2029}]"

local function trimJS(s: string): string
	local out = string.gsub(s, "^" .. TRIM_SPACE .. "+", "")
	out = string.gsub(out, TRIM_SPACE .. "+$", "")
	return out
end

local function trimEndJS(s: string): string
	return (string.gsub(s, TRIM_SPACE .. "+$", ""))
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Result building
-- ─────────────────────────────────────────────────────────────────────────────

local function emptyResult(incomplete: boolean?): any
	local inc = if incomplete == nil then true else incomplete
	return {
		root = Js.null,
		meta = {
			incomplete = inc,
			unresolved = Js.array({}),
			orphaned = Js.array({}),
			statementCount = 0,
			errors = Js.array({}),
		},
		stateDeclarations = Js.object({}),
		queryStatements = Js.array({}),
		mutationStatements = Js.array({}),
	}
end

-- Walk an AST node to collect all StateRef ($variable) names referenced within.
-- Used at parse time to pre-compute per-query state dependencies.
local function collectQueryDeps(node: any): { string }
	if not isASTNode(node) then
		return Js.array({}) :: any
	end
	local refs = newOrderedSet()
	walkAST(node, function(current: any)
		if current.k == "StateRef" then
			osetAdd(refs, current.n)
		end
	end)
	return osetValues(refs)
end

-- Names of the queries whose results the given expressions read (RuntimeRef to a Query).
local function collectQueryReads(nodes: { any }): { string }
	local reads = newOrderedSet()
	for _, node in nodes do
		if node ~= nil and node ~= Js.null then
			walkAST(node, function(current: any)
				if current.k == "RuntimeRef" and current.refType == "query" then
					osetAdd(reads, current.n)
				end
			end)
		end
	end
	return osetValues(reads)
end

-- Queries that read each other's results, directly or around a loop, can never run first.
-- Returns each loop found (a query that reads itself is one), members in statement order.
local function findQueryCycles(queries: { any }): { any }
	local order: { [string]: number } = {}
	for i, q in queries do
		order[q.statementId] = i - 1
	end
	local reads: { [string]: { any } } = {}
	for _, q in queries do
		reads[q.statementId] = if q.waitFor ~= nil then q.waitFor else Js.array({})
	end
	local done: { [string]: boolean } = {}
	local path: { string } = {}
	local cycles: { any } = Js.array({}) :: any
	local visit: any
	visit = function(id: string)
		table.insert(path, id)
		for _, dep in reads[id] do
			local at: number? = nil
			for idx, p in path do
				if p == dep then
					at = idx
					break
				end
			end
			if at ~= nil then
				local cycle = {}
				for idx = at :: number, #path do
					table.insert(cycle, path[idx])
				end
				table.sort(cycle, function(a: string, b: string)
					return (order[a] or 0) < (order[b] or 0)
				end)
				table.insert(cycles, Js.array(cycle))
			elseif reads[dep] ~= nil and not done[dep] then
				visit(dep)
			end
		end
		table.remove(path)
		done[id] = true
	end
	for _, q in queries do
		if not done[q.statementId] then
			visit(q.statementId)
		end
	end
	return cycles
end

local function onlyBuiltinFunctions(node: any): boolean
	local ok = true
	walkAST(node, function(current: any)
		if current.k == "Comp" then
			local def = mapGet(Builtins.BUILTIN_CALLS, current.name)
			if def == nil or def.kind ~= "function" then
				ok = false
			end
		end
	end)
	return ok
end

-- A state default is evaluated once, with the defaults declared above it; query results read as
-- null. Library functions and actions only exist in the client, so a default calling one is null.
local function stateDefault(value: any, declared: { [string]: any }): any
	if isASTNode(value) then
		if onlyBuiltinFunctions(value) then
			return Evaluator.evaluate(value, {
				getState = function(name: string)
					return Js.coalesce(declared[name], Js.null)
				end,
				resolveRef = function(_name: string)
					return Js.null
				end,
			})
		end
		return Js.null
	end
	if Js.isArray(value) then
		local out: { any } = Js.array({}) :: any
		for _, item in value do
			table.insert(out, stateDefault(item, declared))
		end
		return out
	end
	if Js.truthy(value) and Js.typeof(value) == "object" and not isElementNode(value) then
		local entries: { any } = Js.array({}) :: any
		for _, entry in Js.entries(value) do
			table.insert(entries, Js.array({ entry[1], stateDefault(entry[2], declared) }))
		end
		return Js.fromEntries(entries)
	end
	return value
end

-- Classify a raw statement + parsed expression into a typed Statement.
-- Determined at parse time from token type + expression shape.
local function classifyStatement(raw: any, expr: any): any
	-- Query(...) → query declaration — check BEFORE $var to handle `$foo = Query(...)` correctly
	if expr.k == "Comp" and expr.name == Builtins.RESERVED_CALLS.Query then
		return {
			kind = "query",
			id = raw.id,
			call = { callee = Builtins.RESERVED_CALLS.Query, args = expr.args },
			expr = expr,
		}
	end
	-- Mutation(...) → mutation declaration
	if expr.k == "Comp" and expr.name == Builtins.RESERVED_CALLS.Mutation then
		return {
			kind = "mutation",
			id = raw.id,
			call = { callee = Builtins.RESERVED_CALLS.Mutation, args = expr.args },
			expr = expr,
		}
	end
	-- $variables → state declaration
	if raw.idTokenType == T.StateVar then
		return { kind = "state", id = raw.id, init = expr }
	end
	-- Everything else → value declaration
	return { kind = "value", id = raw.id, expr = expr }
end

local function argOrNull(args: { any }, index: number): any
	local v = args[index + 1]
	if v ~= nil then
		return v
	end
	return Js.null
end

-- Extract typed statements from the symbol table.
-- State defaults are materialized to plain values (no raw AST in output).
local function extractStatements(
	stmts: { any },
	ctx: any,
	partialRef: any?
): { stateDeclarations: any, queryStatements: any, mutationStatements: any }
	local stateDeclarations: any = Js.object({})
	local queryStatements: any = Js.array({})
	local mutationStatements: any = Js.array({})

	for _, stmt in stmts do
		if stmt.kind == "state" then
			local value = materializeValue(stmt.init, ctx)
			local defaultValue = stateDefault(value, stateDeclarations)
			Js.set(stateDeclarations, stmt.id, defaultValue)
		elseif stmt.kind == "query" then
			local args: any = withStatement(ctx, stmt.id, function()
				local out: any = Js.array({})
				for _, arg in stmt.call.args do
					table.insert(out, materializeExpr(arg, ctx))
				end
				return out
			end)
			-- Aliases can hide state reads that the raw statement did not expose.
			local deps = collectQueryDeps(args[2])
			local readNodes: { any } = Js.array({})
			if args[1] ~= nil then
				table.insert(readNodes, args[1])
			end
			if args[2] ~= nil then
				table.insert(readNodes, args[2])
			end
			local waitFor = collectQueryReads(readNodes)
			local info: any = {
				statementId = stmt.id,
				toolAST = argOrNull(args, 0),
				argsAST = argOrNull(args, 1),
				defaultsAST = argOrNull(args, 2),
				refreshAST = argOrNull(args, 3),
				complete = true,
			}
			if #deps > 0 then
				info.deps = deps
			end
			if #waitFor > 0 then
				info.waitFor = waitFor
			end
			table.insert(queryStatements, info)
		elseif stmt.kind == "mutation" then
			local args: any = withStatement(ctx, stmt.id, function()
				local out: any = Js.array({})
				for _, arg in stmt.call.args do
					table.insert(out, materializeExpr(arg, ctx))
				end
				return out
			end)
			table.insert(mutationStatements, {
				statementId = stmt.id,
				toolAST = argOrNull(args, 0),
				argsAST = argOrNull(args, 1),
			})
		end
	end

	-- A query waits for the queries it reads; a group that reads each other can never start.
	for _, cycle in findQueryCycles(queryStatements) do
		withStatement(ctx, cycle[1], function(): any
			pushValidationIssue(ctx, "Query", "", { code = "query-cycle", cycle = cycle })
			return nil
		end)
	end

	-- Auto-declare: any $var referenced in code but not explicitly declared → null default.
	-- collectQueryDeps already walks AST for StateRef nodes — reuse it here.
	for _, stmt in stmts do
		local nodes: { any }
		if stmt.kind == "state" then
			nodes = { stmt.init }
		elseif stmt.kind == "value" then
			nodes = { stmt.expr }
		elseif stmt.kind == "query" or stmt.kind == "mutation" then
			nodes = stmt.call.args
		else
			nodes = {}
		end
		for _, node in nodes do
			for _, dep in collectQueryDeps(node) do
				if partialRef ~= nil and dep == partialRef.name and partialRef.stmts[stmt] then
					continue
				end
				if stateDeclarations[dep] == nil then
					Js.set(stateDeclarations, dep, Js.null)
				end
			end
		end
	end

	return {
		stateDeclarations = stateDeclarations,
		queryStatements = queryStatements,
		mutationStatements = mutationStatements,
	}
end

local DEFAULT_ROOT_STATEMENT_ID = "root"

-- A call to a library component: not an `@` function, built-in, Query or Mutation.
local function isComponentCall(node: any): boolean
	return node ~= nil
		and node ~= Js.null
		and node.k == "Comp"
		and not Js.truthy(node.fn)
		and not Builtins.isBuiltin(node.name)
		and not Builtins.isReservedCall(node.name)
end

-- Entry: `root`, else the first statement that calls the root component.
local function pickEntry(stmtMap: any, rootName: string?): any
	if omapHas(stmtMap, DEFAULT_ROOT_STATEMENT_ID) then
		return { id = DEFAULT_ROOT_STATEMENT_ID, fallback = false }
	end
	for _, stmt in omapValues(stmtMap) do
		if stmt.kind == "value" and isComponentCall(stmt.expr) and stmt.expr.name == rootName then
			return { id = stmt.id, fallback = true }
		end
	end
	return nil
end

-- Follow refs to the entry's value; a component call that did not render was dropped by validation.
local function resolvesToComponentCall(node: any, syms: { [string]: any }): boolean
	local seen: { [string]: boolean } = {}
	while node ~= nil and node ~= Js.null and node.k == "Ref" and not seen[node.n] do
		seen[node.n] = true
		node = syms[node.n]
	end
	return isComponentCall(node)
end

-- True when a runtime expression can produce a component, e.g. `$t ? A : B`.
local function containsComponent(node: any): boolean
	local found = false
	walkAST(node, function(current: any)
		if isComponentCall(current) then
			found = true
		end
	end)
	return found
end

-- Statement expressions whose component calls have their `componentId`.
local stampedStatements: any = setmetatable({}, { __mode = "k" })

-- Each parse result's statements as parsed, by name, and its library, for `dataSources`. Not public.
local parsedStatements: any = setmetatable({}, { __mode = "k" })
parsedStatements.get = function(a: any, b: any): any
	local key = if b ~= nil then b else a
	return parsedStatements[key]
end
parsedStatements.set = function(a: any, b: any, c: any)
	local key, value
	if c ~= nil then
		key, value = b, c
	else
		key, value = a, b
	end
	parsedStatements[key] = value
end

local function buildResult(
	stmtMap: any,
	typedStmts: { any },
	wasIncomplete: boolean,
	stmtCount: number,
	cat: any,
	rootName: string?,
	partialRef: any?
): any
	local entry = pickEntry(stmtMap, rootName)

	local syms: { [string]: any } = {}
	local symOrder: { string } = Js.array({}) :: any
	for _, pair in ipairs(omapKeys(stmtMap) :: any) do
		local id = pair
		local stmt = omapGet(stmtMap, id)
		local expr = if stmt.kind == "state" then stmt.init else stmt.expr
		syms[id] = expr
		table.insert(symOrder, id)
		-- Component calls get ids, so a "where did this come from" view can name them: the
		-- statement's own call its name (it may be rendered from an expression, without a
		-- statementId), an inline one its position. A statement the streaming parser reuses
		-- keeps its expression, already stamped.
		if not stampedStatements[expr] then
			stampedStatements[expr] = true
			local n = 0
			walkAST(expr, function(node: any)
				if isComponentCall(node) then
					if node == expr then
						node.componentId = id
					else
						node.componentId = id .. "." .. tostring(n)
						n += 1
					end
				end
			end)
		end
	end
	-- Preserve symbol insertion order for consumers that enumerate it.
	local orderedSyms = Js.ordered(syms, symOrder)

	local unres: any = Js.array({})
	local errors: any = Js.array({})
	-- Track orphaned: start with value statement IDs, delete as they're reached.
	-- Exclude root, state ($var), query, and mutation declarations — they're consumed separately.
	local unreached: { [string]: boolean } = {}
	local unreachedOrder: { string } = Js.array({}) :: any
	for _, id in omapKeys(stmtMap) do
		local stmt = omapGet(stmtMap, id)
		if id ~= (if entry ~= nil then entry.id else nil) then
			if stmt.kind ~= "state" and stmt.kind ~= "query" and stmt.kind ~= "mutation" then
				unreached[id] = true
				table.insert(unreachedOrder, id)
			end
		end
	end
	local ctx: any = {
		syms = orderedSyms,
		cat = cat,
		errors = errors,
		unres = unres,
		visited = {},
		partial = wasIncomplete,
		currentStatementId = if entry ~= nil then entry.id else nil,
		unreached = unreached,
	}

	local root: any = Js.null
	local rootExpression: any = nil
	if entry ~= nil then
		local materialized = materializeValue(orderedSyms[entry.id], ctx)
		if isElementNode(materialized) then
			root = withStatementId(materialized, entry.id)
		elseif isASTNode(materialized) and containsComponent(materialized) then
			rootExpression = materialized
		end
	end

	local extracted = extractStatements(typedStmts, ctx, partialRef)

	-- Streaming consumers drop parser errors until the stream ends, so this reads as a stream-end check.
	ctx.currentStatementId = if entry ~= nil then entry.id else nil
	local component = if rootName ~= nil then rootName else ""
	if entry == nil then
		pushValidationIssue(ctx, component, "", { code = "no-root", reason = "missing" })
	elseif
		not Js.truthy(root)
		and not Js.truthy(rootExpression)
		and not resolvesToComponentCall(orderedSyms[entry.id], orderedSyms)
	then
		pushValidationIssue(ctx, component, "", { code = "no-root", reason = "not-component" })
	elseif entry.fallback then
		pushValidationIssue(ctx, component, "", {
			code = "no-root",
			reason = if Js.truthy(root) then "fallback" else "missing",
		})
	end

	-- With no entry nothing is reachable; `no-root` alone describes the problem.
	local orphaned: any = Js.array({})
	if entry ~= nil then
		for _, id in unreachedOrder do
			if unreached[id] then
				table.insert(orphaned, id)
			end
		end
	end

	local result: any = {
		root = root,
		meta = {
			incomplete = wasIncomplete,
			unresolved = unres,
			orphaned = orphaned,
			statementCount = stmtCount,
			errors = errors,
		},
		stateDeclarations = extracted.stateDeclarations,
		queryStatements = extracted.queryStatements,
		mutationStatements = extracted.mutationStatements,
	}
	if rootExpression ~= nil then
		result.rootExpression = rootExpression
	end
	parsedStatements[result] = { statements = orderedSyms, cat = cat }
	return result
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Public API
-- ─────────────────────────────────────────────────────────────────────────────

-- JS whitespace characters used by `\s` and String.prototype.trim.
local UNICODE_WS = { "\u{FEFF}", "\u{A0}", "\u{2028}", "\u{2029}" }

local function wsLenAt(s: string, i: number): number
	local b = string.byte(s, i)
	if b ~= nil and (b == 32 or (b >= 9 and b <= 13)) then
		return 1
	end
	for _, w in UNICODE_WS do
		if string.sub(s, i, i + #w - 1) == w then
			return #w
		end
	end
	return 0
end

local function skipWhitespace(s: string, i: number): number
	while true do
		local n = wsLenAt(s, i)
		if n == 0 then
			return i
		end
		i += n
	end
end

local function isWordByte(b: number?): boolean
	if b == nil then
		return false
	end
	return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95
end

-- Text that starts an OpenUI Lang statement (`name =` or `$name =`).
local function statementStart(s: string): boolean
	local i = skipWhitespace(s, 1)
	if string.sub(s, i, i) == "$" then
		i += 1
	end
	local b = string.byte(s, i)
	if b == nil or not ((b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95) then
		return false
	end
	i += 1
	while isWordByte(string.byte(s, i)) do
		i += 1
	end
	i = skipWhitespace(s, i)
	if string.sub(s, i, i) ~= "=" then
		return false
	end
	if string.sub(s, i + 1, i + 1) == "=" then
		return false
	end
	return true
end

-- A line that starts with ```, then an optional tag and the rest of the line.
local function matchFenceLine(line: string): (string?, string?)
	local i = 1
	while string.sub(line, i, i) == " " or string.sub(line, i, i) == "\t" do
		i += 1
	end
	if string.sub(line, i, i + 2) ~= "```" then
		return nil, nil
	end
	i += 3
	while string.sub(line, i, i) == " " or string.sub(line, i, i) == "\t" do
		i += 1
	end
	local tagStart = i
	while i <= #line do
		local c = string.sub(line, i, i)
		if isWordByte(string.byte(c)) or c == "." or c == "+" or c == "-" then
			i += 1
		else
			break
		end
	end
	local tag = string.sub(line, tagStart, i - 1)
	while string.sub(line, i, i) == " " or string.sub(line, i, i) == "\t" do
		i += 1
	end
	local restStart = i
	local endPos = #line
	if endPos >= restStart and string.sub(line, endPos, endPos) == "\r" then
		endPos -= 1
	end
	while
		endPos >= restStart
		and (string.sub(line, endPos, endPos) == " " or string.sub(line, endPos, endPos) == "\t")
	do
		endPos -= 1
	end
	local rest = string.sub(line, restStart, endPos)
	if string.find(rest, "\r", 1, true) ~= nil then
		return nil, nil
	end
	return tag, rest
end

-- Code on a fence opener's line (```openui root = ... or ```root = ...), or null.
local function openerCode(tag: string, rest: string): string?
	if statementStart(rest) then
		return rest
	end
	if #tag > 0 and string.sub(rest, 1, 1) == "=" and string.sub(rest, 2, 2) ~= "=" then
		return tag .. " " .. rest
	end
	return nil
end

-- String and bracket state after a line of code: an open "..." string, and the bracket depth.
local function scanCode(line: string, state: { open: boolean, depth: number })
	local i = 1
	while i <= #line do
		local c = string.sub(line, i, i)
		if state.open then
			if c == "\\" then
				i += 1
			elseif c == '"' then
				state.open = false
			end
		elseif c == '"' then
			state.open = true
		elseif c == "(" or c == "[" or c == "{" then
			state.depth += 1
		elseif (c == ")" or c == "]" or c == "}") and state.depth > 0 then
			state.depth -= 1
		end
		i += 1
	end
end

-- Whether a block's first code line (after blank and comment lines) starts a statement.
local function startsProgram(block: string): boolean
	local i = 1
	while true do
		local j = skipWhitespace(block, i)
		local isComment = string.sub(block, j, j + 1) == "//" or string.sub(block, j, j) == "#"
		if not isComment then
			break
		end
		local nl = string.find(block, "\n", j, true)
		if nl == nil then
			break
		end
		i = nl + 1
	end
	return statementStart(string.sub(block, i))
end

-- Extract the program from markdown code fences, or return the input when no fence holds one.
local function stripFences(input: string): string
	if string.find(input, "```", 1, true) == nil then
		return input -- no fence anywhere: nothing to extract
	end
	local blocks: { string } = {}
	local outside: { string } = {}
	local body: { string }? = nil
	local script = false
	local scan = { open = false, depth = 0 }
	for _, line in splitLines(input) do
		local fenceTag: string? = nil
		local fenceRest: string? = nil
		if not scan.open then
			fenceTag, fenceRest = matchFenceLine(line)
		end
		if fenceTag == nil then
			if script then
				continue
			end
			if body ~= nil then
				table.insert(body, line)
			else
				table.insert(outside, line)
			end
			-- Code lines are scanned for strings: every line inside a fence, and outside one a
			-- statement and its continuation lines, so a quote in prose like `5"` is harmless.
			if scan.open or scan.depth > 0 or body ~= nil or statementStart(line) then
				scanCode(line, scan)
			end
			continue
		end
		scan.depth = 0 -- a fence line ends any statement
		local tag = fenceTag :: string
		local rest = fenceRest :: string
		if body ~= nil then
			-- Any fence line closes an open fence; what follows it on that line is ignored.
			if not script then
				table.insert(blocks, table.concat(body, "\n"))
			end
			body = nil
			script = false
			continue
		end
		if string.find(rest, "```", 1, true) ~= nil then
			continue -- a ``` pair on one line is inline code in prose
		end
		local code = openerCode(tag, rest)
		script = string.lower(tag) == "openui-js"
		body = if code == nil then {} else { code }
	end
	if body ~= nil and not script then
		table.insert(blocks, table.concat(body, "\n")) -- unterminated (streaming)
	end
	local anyStartsProgram = false
	for _, b in blocks do
		if startsProgram(b) then
			anyStartsProgram = true
			break
		end
	end
	if anyStartsProgram then
		return table.concat(blocks, "\n")
	end
	-- No fence starts a program: use an unfenced program (a stray closing ```, or ```js helpers).
	local unfenced = false
	for _, l in outside do
		if statementStart(l) then
			unfenced = true
			break
		end
	end
	local allBlocksBlank = true
	for _, b in blocks do
		if trimJS(b) ~= "" then
			allBlocksBlank = false
			break
		end
	end
	if unfenced or allBlocksBlank then
		return table.concat(outside, "\n")
	end
	return table.concat(blocks, "\n")
end

-- Strip // and # line comments outside of strings (handles both " and ' delimiters).
local function stripComments(input: string): string
	local inStr: string? = nil
	local lines = splitLines(input)
	for lineIdx, line in lines do
		local i = 1
		local replaced: string? = nil
		while i <= #line do
			local c = string.sub(line, i, i)
			if inStr ~= nil then
				if c == "\\" and i + 1 <= #line then
					i += 1 -- skip escaped char
				elseif c == inStr then
					inStr = nil
				end
			elseif c == '"' or c == "'" then
				inStr = c
			elseif c == "/" and string.sub(line, i + 1, i + 1) == "/" then
				replaced = trimEndJS(string.sub(line, 1, i - 1))
				break
			elseif c == "#" then
				replaced = trimEndJS(string.sub(line, 1, i - 1))
				break
			end
			i += 1
		end
		if replaced ~= nil then
			lines[lineIdx] = replaced :: string
		end
	end
	return table.concat(lines, "\n")
end

-- Clean LLM response: strip fences, comments, whitespace.
local function preprocess(input: string): string
	return trimJS(stripComments(stripFences(trimJS(input))))
end

-- Parse a complete openui-lang string in one pass.
local function parse(input: string, cat: any, rootName: string?): any
	local trimmed = preprocess(input)
	if trimmed == "" then
		return emptyResult()
	end

	local closed = autoClose(trimmed)
	local stmts = split(tokenize(closed.text))
	if #stmts == 0 then
		return emptyResult(closed.wasIncomplete)
	end

	local stmtMap = newOrderedMap()
	for _, s in stmts do
		local expr = parseExpression(s.tokens)
		local stmt = classifyStatement(s, expr)
		omapSet(stmtMap, s.id, stmt)
	end
	-- Derive from map to deduplicate — Map.set overwrites duplicates
	local typedStmts = omapValues(stmtMap)

	return buildResult(stmtMap, typedStmts, closed.wasIncomplete, stmtMap.count, cat, rootName)
end

local function createStreamParser(cat: any, rootName: string?): StreamParser
	local buf = "" -- raw accumulated input (kept for set() diffing)
	-- Preprocessed view of `buf` (fences + comments stripped, same as parse()'s
	-- preprocess). The completed-statement scan runs over THIS, never the raw
	-- buffer — so leading markdown prose / ```fences``` can't corrupt statement-boundary detection.
	local cleaned = ""
	local completedEnd = 0 -- watermark: how far into `cleaned` is already completed
	local completedStmtMap = newOrderedMap()
	local completedCount = 0

	local function addStmt(text: string)
		-- `text` is sliced from `cleaned`, so it's already fence/comment-free.
		local t = trimJS(text)
		if t == "" then
			return
		end
		for _, s in split(tokenize(t)) do
			local expr = parseExpression(s.tokens)
			local stmt = classifyStatement(s, expr)
			omapSet(completedStmtMap, s.id, stmt)
			completedCount += 1
		end
	end

	-- Recompute `cleaned` from `buf`. If the already-completed prefix is no longer
	-- a prefix of the new cleaned text (e.g. an opening ```fence``` just appeared
	-- and shifted the stripped output), the watermark + cache are stale, so reset
	-- and re-scan. When the prefix is stable (the common streaming case) the cache
	-- is kept; pending text is overlaid on a copy when building the current result.
	local function refreshCleaned()
		local nextCleaned = preprocess(buf)
		local prefix = string.sub(cleaned, 1, completedEnd)
		if string.sub(nextCleaned, 1, #prefix) ~= prefix then
			completedEnd = 0
			omapClear(completedStmtMap)
			completedCount = 0
		end
		cleaned = nextCleaned
	end

	local function scanNewCompleted(): number
		local depth = 0
		local ternaryDepth = 0
		local inStr: string? = nil
		local esc = false
		local stmtStart = completedEnd
		local len = #cleaned
		local i = completedEnd

		while i < len do
			local c = string.sub(cleaned, i + 1, i + 1)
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
				depth += 1
			elseif c == ")" or c == "]" or c == "}" then
				depth = math.max(0, depth - 1)
			-- Track ternary ? and : at bracket depth 0 (colons inside {} are object key separators)
			elseif c == "?" and depth == 0 then
				ternaryDepth += 1
			elseif c == ":" and depth == 0 and ternaryDepth > 0 then
				ternaryDepth -= 1
			elseif c == "\n" and depth <= 0 and ternaryDepth <= 0 then
				-- Before splitting, look ahead past whitespace to see if the next
				-- meaningful character is `?` or `:` — ternary continuation.
				local peek = i + 1
				while peek < len do
					local pc = string.sub(cleaned, peek + 1, peek + 1)
					if pc == " " or pc == "\t" or pc == "\r" or pc == "\n" then
						peek += 1
					else
						break
					end
				end
				local peekChar = if peek < len then string.sub(cleaned, peek + 1, peek + 1) else ""
				if peek < len and (peekChar == "?" or (peekChar == ":" and ternaryDepth > 0)) then
					-- ternary continuation — don't split
				else
					-- Depth-0 newline = end of a statement
					local t = trimJS(string.sub(cleaned, stmtStart + 1, i))
					if t ~= "" then
						addStmt(t)
					end
					stmtStart = i + 1 -- next statement begins after this newline
					completedEnd = i + 1 -- advance the "already processed" watermark
				end
			end
			i += 1
		end

		return stmtStart -- start of the current pending (incomplete) statement
	end

	local function hasTailOccurrence(prefix: string, tail: string): boolean
		local init = 1
		while true do
			local a, b = string.find(prefix, tail, init, true)
			if a == nil then
				return false
			end
			local nextByte = string.byte(prefix, (b :: number) + 1)
			if not isWordByte(nextByte) then
				return true
			end
			init = a + 1
		end
	end

	local function tailDollarWord(text: string): string?
		local i = #text
		local endPos = i
		while i >= 1 and isWordByte(string.byte(text, i)) do
			i -= 1
		end
		if i < endPos and i >= 1 and string.byte(text, i) == 36 then
			return string.sub(text, i, endPos)
		end
		return nil
	end

	local function currentResult(complete: boolean?): any
		local isComplete = if complete == nil then false else complete
		refreshCleaned()
		local pendingStart = scanNewCompleted()
		local pendingText = trimJS(string.sub(cleaned, pendingStart + 1))

		-- No pending text — all statements are complete
		if pendingText == "" then
			if completedCount == 0 then
				return emptyResult()
			end
			return buildResult(
				completedStmtMap,
				omapValues(completedStmtMap),
				false,
				completedCount,
				cat,
				rootName
			)
		end

		-- `cleaned` is already preprocessed (fences + comments stripped); just
		-- autoclose the incomplete trailing statement so it's syntactically valid.
		local closed = autoClose(pendingText)
		local stmts = split(tokenize(closed.text))

		if #stmts == 0 then
			if completedCount == 0 then
				return emptyResult(closed.wasIncomplete)
			end
			return buildResult(
				completedStmtMap,
				omapValues(completedStmtMap),
				closed.wasIncomplete,
				completedCount,
				cat,
				rootName
			)
		end

		-- New IDs can render progressively; existing IDs are replaced only when
		-- the pending expression no longer needs automatic closing.
		local allStmtMap = omapCopy(completedStmtMap)
		local pendingStmts: { [any]: boolean } = {}
		for _, s in stmts do
			if omapHas(completedStmtMap, s.id) and closed.wasIncomplete then
				continue
			end
			local expr = parseExpression(s.tokens)
			local stmt = classifyStatement(s, expr)
			omapSet(allStmtMap, s.id, stmt)
			pendingStmts[stmt] = true
		end
		-- A `$name` ending the raw text may still be growing (`$d` of `$dishes`): skip it unless
		-- the stream is complete or the same name already appears in full in the pending text.
		local tailName: string? = nil
		if not isComplete then
			local tail = tailDollarWord(buf)
			if
				tail ~= nil
				and #pendingText >= #tail
				and string.sub(pendingText, #pendingText - #tail + 1) == tail
			then
				local before = string.sub(pendingText, 1, #pendingText - #tail)
				if not hasTailOccurrence(before, tail) then
					tailName = tail
				end
			end
		end
		-- Derive from map to deduplicate
		local allTypedStmts = omapValues(allStmtMap)

		return buildResult(
			allStmtMap,
			allTypedStmts,
			closed.wasIncomplete,
			completedCount + #stmts,
			cat,
			rootName,
			if tailName ~= nil then { name = tailName, stmts = pendingStmts } else nil
		)
	end

	local function reset()
		buf = ""
		cleaned = ""
		completedEnd = 0
		omapClear(completedStmtMap)
		completedCount = 0
	end

	return {
		push = function(chunk: string, complete: boolean?): any
			buf ..= chunk
			return currentResult(complete)
		end,
		set = function(fullText: string, complete: boolean?): any
			if #fullText < #buf or string.sub(fullText, 1, #buf) ~= buf then
				reset()
			end
			local delta = string.sub(fullText, #buf + 1)
			if delta ~= "" then
				buf ..= delta
			end
			return currentResult(complete)
		end,
		getResult = currentResult,
	}
end

-- {$ref: "#/$defs/ActionExpression"} or {$ref: "#/$defs/Format", default: "x"}
-- -> its body plus the keys beside the $ref, so action slots and named prop
-- types validate as inline schemas. A named type that refers to itself (a
-- tree) stays a $ref inside its own body, so inlining ends.
local function inlineDataRefs(node: any, defs: { [string]: any }, inlining: any?): any
	if not Js.truthy(node) or Js.typeof(node) ~= "object" then
		return node
	end
	local ref = if type(node) == "table" and node ~= Js.null then node["$ref"] else nil
	if type(ref) == "string" then
		if defs[ref] == nil or (inlining ~= nil and inlining[ref]) then
			return node
		end
		local nextInlining: { [string]: boolean } = {}
		if inlining ~= nil then
			for k, v in inlining do
				nextInlining[k] = v
			end
		end
		nextInlining[ref] = true
		local body = inlineDataRefs(defs[ref], defs, nextInlining)
		local merged = Js.object({})
		if type(body) == "table" and body ~= Js.null then
			if Js.isArray(body) then
				for i, v in body do
					Js.set(merged, tostring(i - 1), v)
				end
			else
				for _, key in Js.keys(body) do
					Js.set(merged, key, body[key])
				end
			end
		end
		if type(node) == "table" then
			if Js.isArray(node) then
				for i, v in node do
					Js.set(merged, tostring(i - 1), v)
				end
			else
				for _, key in Js.keys(node) do
					if key ~= "$ref" then
						Js.set(merged, key, node[key])
					end
				end
			end
		end
		return merged
	end
	local copy = Js.clone(node)
	local changed = false
	if Js.isArray(copy) then
		for i = 1, #copy do
			local value = copy[i]
			local nextValue = inlineDataRefs(value, defs, inlining)
			if nextValue ~= value then
				changed = true
			end
			copy[i] = nextValue
		end
	else
		for _, key in Js.keys(copy) do
			local value = copy[key]
			local nextValue = inlineDataRefs(value, defs, inlining)
			if nextValue ~= value then
				changed = true
			end
			copy[key] = nextValue
		end
	end
	return if changed then copy else node
end

local function compileParams(def: any, defs: { [string]: any }): { any }
	local properties = if Js.isNullish(def.properties) then Js.object({}) else def.properties
	local required = if Js.isNullish(def.required) then {} else def.required
	local defsSize = 0
	for _ in defs do
		defsSize += 1
	end
	local params: { any } = Js.array({})
	for _, key in Js.keys(properties) do
		local schema = if defsSize > 0 then inlineDataRefs(properties[key], defs) else properties[key]
		local isRequired = false
		for _, r in required do
			if r == key then
				isRequired = true
				break
			end
		end
		local defaultValue = getSchemaDefaultValue(schema)
		local param: any = {
			name = key,
			required = isRequired,
			schema = schema,
		}
		if defaultValue ~= nil then
			param.defaultValue = defaultValue
		end
		table.insert(params, param)
	end
	return params
end

local function compileSchema(schema: any): any
	local map: any = Js.object({})
	local mapOrder: { string } = Js.array({}) :: any
	local components: { [string]: boolean }? = nil
	if Js.truthy(schema.properties) then
		components = {}
		for _, key in Js.keys(schema.properties) do
			components[key] = true
		end
	end
	-- Action $defs (ActionExpression, OpenUrl, custom actions) and named prop
	-- types (tagSchemaId, e.g. Format) are data shapes, never components
	local defs: { [string]: any } = {}
	local actionNames: { [string]: boolean } = {}
	for _, name in Js.keys(Builtins.ACTION_DEFS) do
		actionNames[name] = true
	end
	local schemaActions = if Js.isNullish(schema.actions) then Js.object({}) else schema.actions
	for _, name in Js.keys(schemaActions) do
		actionNames[name] = true
	end
	local schemaDefs = if Js.isNullish(schema["$defs"]) then Js.object({}) else schema["$defs"]
	for _, name in Js.keys(schemaDefs) do
		local body = schemaDefs[name]
		-- zod names an untagged recursive type (a z.lazy prop) __schema0. Validation
		-- does not follow it, as before.
		if string.match(name, "^__schema%d+$") == nil then
			local isData = if components ~= nil then not components[name] else actionNames[name] == true
			if isData then
				defs["#/$defs/" .. name] = body
			end
		end
	end
	for _, name in Js.keys(schemaDefs) do
		-- Skip non-component defs, e.g. zod's hoisted recursive schemas (__schema0).
		local skip: boolean
		if components ~= nil then
			skip = not components[name]
		else
			skip = defs["#/$defs/" .. name] ~= nil
		end
		if not skip then
			Js.set(map, name, { params = compileParams(schemaDefs[name], defs) })
			table.insert(mapOrder, name)
		end
	end
	-- The call registry: the built-ins plus the library's functions and actions
	local callDefs: any = Js.object({})
	for _, name in Js.keys(Builtins.BUILTIN_CALLS) do
		callDefs[name] = Builtins.BUILTIN_CALLS[name]
	end
	local schemaFunctions = if Js.isNullish(schema.functions) then Js.object({}) else schema.functions
	for _, name in Js.keys(schemaFunctions) do
		local fn = schemaFunctions[name]
		callDefs[name] = { kind = "function", params = compileParams(fn.params, defs) }
	end
	for _, name in Js.keys(schemaActions) do
		local action = schemaActions[name]
		callDefs[name] = { kind = "action", params = compileParams(action.params, defs) }
	end
	local orderedMap = Js.ordered(map, mapOrder)
	orderedMap.callDefs = callDefs
	return orderedMap
end

-- Create a parser from a library JSON Schema document.
local function createParser(schema: any, rootName: string?): Parser
	local paramMap = compileSchema(schema)
	return {
		parse = function(input: string): any
			return parse(input, paramMap, rootName)
		end,
	}
end

-- Create a streaming parser from a library JSON Schema document.
local function createStreamingParser(schema: any, rootName: string?): StreamParser
	return createStreamParser(compileSchema(schema), rootName)
end

return {
	collectQueryDeps = collectQueryDeps,
	stripFences = stripFences,
	parse = parse,
	createStreamParser = createStreamParser,
	compileSchema = compileSchema,
	createParser = createParser,
	createStreamingParser = createStreamingParser,
	parsedStatements = parsedStatements,
}
