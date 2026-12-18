--!strict
-- Edit/Merge for openui-lang: port of parser/merge.ts.

local Ast = require("./ast")
local Expressions = require("./expressions")
local Lexer = require("./lexer")
local Parser = require("./parser")
local Statements = require("./statements")

type ParsedStatement = {
	id: string,
	ast: any,
	raw: string,
}

local function trimEnd(s: string): string
	return (string.gsub(s, "%s+$", ""))
end

-- Split with the parser's own `split()` and keep each statement's source text.
local function parseStatements(input: string): { ParsedStatement }
	local out: { ParsedStatement } = {}
	for _, stmt in Statements.split(Lexer.tokenize(input)) do
		local startOff = stmt.start or 0
		local endOff = stmt["end"]
		local raw = if endOff ~= nil
			then string.sub(input, startOff + 1, endOff)
			else string.sub(input, startOff + 1)
		table.insert(out, {
			id = stmt.id,
			ast = Expressions.parseExpression(stmt.tokens),
			raw = trimEnd(raw),
		})
	end
	return out
end

-- Recursively collect all Ref names from an AST node.
local function collectRefs(node: any, out: { [string]: boolean })
	Ast.walkAST(node, function(current: any)
		if current.k == "Ref" then
			out[current.n] = true
		end
		if current.k == "RuntimeRef" then
			out[current.n] = true
		end
	end)
end

-- Remove statements unreachable from `root` (garbage collection).
-- Walks the AST graph from root, collecting all referenced statement IDs.
-- $state variables are always kept (they're referenced at runtime, not by Ref nodes).
local function gcUnreachable(
	order: { string },
	merged: { [string]: string },
	asts: { [string]: any },
	rootId: string
)
	local rootAst = asts[rootId]
	if not rootAst then
		return -- no root → can't GC
	end

	-- BFS from root to find all reachable statements
	local reachable: { [string]: boolean } = { [rootId] = true }
	local queue: { string } = { rootId }

	while #queue > 0 do
		local id = table.remove(queue) :: string
		local ast = asts[id]
		if ast then
			local refs: { [string]: boolean } = {}
			collectRefs(ast, refs)

			for ref in refs do
				if not reachable[ref] and asts[ref] ~= nil then
					reachable[ref] = true
					table.insert(queue, ref)
				end
			end
		end
	end

	-- Keep $state variables — they're bound at runtime, not via Ref
	for _, id in order do
		if string.sub(id, 1, 1) == "$" then
			reachable[id] = true
		end
	end

	-- Remove unreachable statements
	for i = #order, 1, -1 do
		local id = order[i]
		if not reachable[id] then
			merged[id] = nil
			table.remove(order, i)
		end
	end
end

-- Merge an existing program with a patch (partial update).
-- Patch statements override existing ones by name.
-- Unreachable statements are automatically garbage-collected.
-- Returns the merged program as a string.
local function mergeStatements(existing: string, patch: string, rootId: string?): string
	local root = if rootId ~= nil then rootId else "root"
	local existingStmts = parseStatements(existing)
	local patchStmts = parseStatements(Parser.stripFences(patch))

	if #existingStmts == 0 then
		local raws: { string } = {}
		for _, stmt in patchStmts do
			table.insert(raws, stmt.raw)
		end
		return table.concat(raws, "\n")
	end
	if #patchStmts == 0 then
		return existing
	end

	-- Merge: patch statements override existing by name
	local merged: { [string]: string } = {}
	local asts: { [string]: any } = {}
	local order: { string } = {}

	for _, stmt in existingStmts do
		if merged[stmt.id] == nil then
			table.insert(order, stmt.id)
		end
		merged[stmt.id] = stmt.raw
		asts[stmt.id] = stmt.ast
	end

	for _, stmt in patchStmts do
		if stmt.ast.k == "Null" then
			-- `name = null` in a patch means "delete this statement"
			merged[stmt.id] = nil
			asts[stmt.id] = nil
			for i, id in order do
				if id == stmt.id then
					table.remove(order, i)
					break
				end
			end
			continue
		end
		if merged[stmt.id] == nil then
			table.insert(order, stmt.id)
		end
		merged[stmt.id] = stmt.raw
		asts[stmt.id] = stmt.ast
	end

	-- GC: remove statements unreachable from root
	gcUnreachable(order, merged, asts, root)

	local parts: { string } = {}
	for _, id in order do
		if merged[id] ~= nil then
			table.insert(parts, merged[id])
		end
	end
	return table.concat(parts, "\n")
end

return {
	mergeStatements = mergeStatements,
}
