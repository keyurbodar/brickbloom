--!strict
-- ─────────────────────────────────────────────────────────────────────────────
-- Schema-aware materialization — single-pass lowering
-- ─────────────────────────────────────────────────────────────────────────────

local Js = require("../js")
local Ast = require("./ast")
local Builtins = require("./builtins")
local Types = require("./types")
local Validation = require("./validation")

local materializeValue: (any, any) -> any
local materializeExpr: (any, any) -> any
local materializeExprInternal: (any, any, any) -> any

local function catGet(cat: any, name: string): any
	if cat == nil then
		return nil
	end
	if type(cat.get) == "function" then
		return cat:get(name)
	end
	return cat[name]
end

local function catNames(cat: any): { string }?
	if cat == nil then
		return nil
	end
	local out: { string } = Js.array({}) :: any
	if type(cat.keys) == "function" then
		for name in cat:keys() do
			table.insert(out, name)
		end
		return out
	end
	for _, k in Js.keys(cat) do
		if k ~= "callDefs" then
			table.insert(out, k)
		end
	end
	return out
end

local function callDefGet(cat: any, name: string): any
	local defs = Builtins.getCallDefs(cat)
	if defs == nil then
		return nil
	end
	if type(defs.get) == "function" then
		return defs:get(name)
	end
	return defs[name]
end

--
-- Recursively check if a prop value contains any AST nodes that need runtime
-- evaluation. Walks into arrays, ElementNode children, and plain objects.
--
local function containsDynamicValue(v: any): boolean
	if Js.isNullish(v) or type(v) ~= "table" then
		return false
	end
	if Ast.isASTNode(v) then
		return true
	end
	if Js.isArray(v) then
		for _, item in v do
			if containsDynamicValue(item) then
				return true
			end
		end
		return false
	end
	if Types.isElementNode(v) then
		if v.hasDynamicProps ~= nil and v.hasDynamicProps ~= Js.null then
			return Js.truthy(v.hasDynamicProps)
		end
		for _, item in v.props do
			if containsDynamicValue(item) then
				return true
			end
		end
		return false
	end
	-- A `{steps: [...]}` literal is evaluated too, so data cannot pose as custom action steps
	if Js.isArray(v.steps) then
		return true
	end
	for _, item in v do
		if containsDynamicValue(item) then
			return true
		end
	end
	return false
end

--
-- Tag an element with the statement it came from. An element already tagged with another
-- statement is a shared memoized node reached through an alias (`b = a`): copy it.
--
local function withStatementId(el: any, id: string): any
	if el.statementId == nil or el.statementId == id then
		el.statementId = id
		return el
	end
	local copy = Js.clone(el)
	copy.statementId = id
	return copy
end

--
-- Run fn with ctx.currentStatementId set to id, so the issues it reports name that statement.
--
local function withStatement<R>(ctx: any, id: string, fn: () -> R): R
	local prev = ctx.currentStatementId
	ctx.currentStatementId = id
	local ok, result = pcall(fn)
	ctx.currentStatementId = prev
	if not ok then
		error(result, 0)
	end
	return result
end

--
-- Resolve a Ref node: inline from symbol table, detect cycles, emit RuntimeRef
-- for Query/Mutation declarations. Shared by materializeValue and materializeExpr.
--
-- Memoized per pass: a statement used many times materializes once (shared refs are otherwise
-- exponential) and reports its errors once. A result that met an unresolved or cyclic ref
-- depends on the path, so it is not memoized. Validation copies on write, so a shared result
-- is never pruned in place.
--
-- Deviation from lang-core (streaming optimization): `ctx.pcache` is an optional cache
-- provided only by the streaming parser. It persists resolved symbol values across calls
-- (keyed by symbol definition versions and `ctx.partial`), replaying the side effects
-- (unresolved names, validation errors, reached ids, per-pass memo entries) in traversal
-- order so a cache hit returns the same result as a full materialization. Without
-- `ctx.pcache`, behavior is identical to the port.
local function resolveRef(name: string, ctx: any, mode: string): any
	local pcache = ctx.pcache
	if ctx.visited[name] or ctx.syms[name] == nil then
		if pcache ~= nil then
			if ctx.visited[name] then
				pcache.noteCycle()
			end
			pcache.touch(name)
		end
		table.insert(ctx.unres, name)
		if mode == "expr" then
			return { k = "Ph", n = name }
		end
		return Js.null
	end
	local target = ctx.syms[name]
	if pcache ~= nil then
		pcache.touch(name)
		pcache.reach(name)
	end
	if ctx.unreached ~= nil then
		ctx.unreached[name] = nil
	end
	-- Query/Mutation declarations → RuntimeRef (resolved at runtime by evaluator)
	if target.k == "Comp" and Builtins.isReservedCall(target.name) then
		local refType = if target.name == Builtins.RESERVED_CALLS.Mutation then "mutation" else "query"
		return { k = "RuntimeRef", n = name, refType = refType }
	end
	local key: string? = nil
	if ctx.memo ~= nil then
		key = mode .. ":" .. name
		local memoHit = ctx.memo[key]
		if memoHit ~= nil then
			return memoHit
		end
	end
	if pcache ~= nil then
		local entry = pcache.get(name, mode, ctx.partial)
		if entry ~= nil then
			-- Effect-free values are fully represented by the entry; nothing to replay.
			if entry.simple then
				return entry.value
			end
			pcache.replay(entry, mode .. ":" .. name, ctx)
			return entry.value
		end
	end
	ctx.visited[name] = true
	local rec = if pcache ~= nil then pcache.begin(name, mode, ctx.partial) else nil
	if pcache ~= nil then
		pcache.touch(name) -- record this symbol's own definition version in its entry
	end
	local unresBefore = #ctx.unres
	local errorsBefore = if rec ~= nil then #ctx.errors else 0
	local function body()
		local value
		if mode == "value" then
			value = materializeValue(target, ctx)
		else
			value = materializeExpr(target, ctx)
		end
		if mode == "value" and Types.isElementNode(value) then
			value = withStatementId(value, name)
		end
		return value
	end
	local ok, result = pcall(withStatement, ctx, name, body)
	ctx.visited[name] = nil
	if not ok then
		if rec ~= nil then
			pcache.abort(rec)
		end
		error(result, 0)
	end
	if rec ~= nil then
		pcache.finish(rec, result, errorsBefore, unresBefore, ctx)
		if #ctx.unres == unresBefore and #ctx.errors > errorsBefore then
			if ctx.memo == nil then
				ctx.memo = {}
			end
			key = mode .. ":" .. name
			ctx.memo[key] = result
			pcache.noteMemo(key, result, true)
		end
	elseif #ctx.unres == unresBefore then
		if ctx.memo == nil then
			ctx.memo = {}
		end
		key = mode .. ":" .. name
		ctx.memo[key] = result
	end
	return result
end

-- Registry calls (functions and steps) and reserved calls stay AST for the runtime.
local function isRuntimeCall(name: string, ctx: any): boolean
	return callDefGet(ctx.cat, name) ~= nil or Builtins.isReservedCall(name)
end

-- [Num 1, Ref x] with params [a, b] -> {a: Num 1, b: Ref x}; extra args dropped
local function nameArgs(args: { any }, params: { any }): any
	local named = Js.object({})
	local n = math.min(#params, #args)
	for i = 1, n do
		Js.set(named, params[i].name, args[i])
	end
	return named
end

-- @Percent("x", 4) -> type-mismatch at parse time, call becomes null
local function mapCallArgs(name: string, args: { any }, def: any, ctx: any): any
	local params = def.params
	if #args > #params then
		Validation.pushValidationIssue(ctx, name, "", {
			code = "excess-args",
			declared = #params,
			got = #args,
		})
	end
	local mapped = nameArgs(args, params)
	local invalid = false
	local errorsBefore = #ctx.errors
	for _, p in params do
		local arg = mapped[p.name]
		local lit: any
		if arg ~= nil then
			lit = Ast.literalValue(arg)
		else
			lit = { v = nil }
		end
		if lit ~= nil then
			local v = lit.v
			if Js.isNullish(v) then
				if not p.required or p.defaultValue ~= nil then
					continue
				end
				Validation.pushValidationIssue(ctx, name, "/" .. p.name, {
					code = if arg ~= nil then "null-required" else "missing-required",
					signature = Validation.buildParamsSignature(name, params),
				})
				invalid = true
			else
				local nextValue = Validation.validateSchemaValue(v, p.schema, name, "/" .. p.name, ctx)
				if nextValue == Validation.INVALID then
					nextValue = Validation.resolveInvalidValue(p.required, p.defaultValue)
				end
				if nextValue == Validation.INVALID then
					invalid = true
				elseif nextValue == nil then
					mapped[p.name] = nil
				elseif not Js.strictEquals(nextValue, v) then
					mapped[p.name] = Ast.toLiteralAST(nextValue)
				end
			end
		end
	end
	-- An action never runs with a value the model did not write:
	-- @ExportFile("report", "xlsx") is a no-op, not an export with the "csv" default
	if def.kind == "action" and #ctx.errors > errorsBefore then
		invalid = true
	end
	if invalid then
		return nil
	end
	return mapped
end

-- @Percent(3, total) -> mappedProps {part: Num 3, total: <total AST>}
local function materializeCall(node: any, ctx: any, materializeArg: (any) -> any): any
	local args: { any } = Js.array({})
	for i, a in node.args do
		args[i] = materializeArg(a)
	end
	local def = callDefGet(ctx.cat, node.name)
	if def == nil or def.lazy then
		local copy = Js.clone(node)
		copy.args = args
		return copy
	end
	-- Built-ins coerce their args, so only library calls are checked
	local mappedProps
	if def.builtin then
		mappedProps = nameArgs(args, def.params)
	else
		mappedProps = mapCallArgs(node.name, args, def, ctx)
	end
	if mappedProps ~= nil then
		local copy = Js.clone(node)
		copy.args = args
		copy.mappedProps = mappedProps
		return copy
	end
	-- An invalid action step is an empty plan, a no-op
	if def.kind == "action" then
		return {
			k = "Comp",
			name = "Action",
			args = Js.array({ { k = "Arr", els = Js.array({}) } }),
		}
	end
	return { k = "Null" }
end

--
-- If node is a lazy builtin like Each(arr, varName, template), temporarily
-- scope the iterator variable during materialization so template refs resolve.
-- Returns the materialized Comp node, or null if not a lazy builtin.
--
local function materializeLazyBuiltin(node: any, ctx: any, scopedRefs: any): any
	local def = callDefGet(ctx.cat, node.name)
	if def == nil or def.kind ~= "function" or not def.lazy or #node.args < 3 then
		return nil
	end
	local varArg = node.args[2]
	local varName: any
	if varArg.k == "Ref" then
		varName = varArg.n
	elseif varArg.k == "Str" then
		varName = varArg.v
	else
		varName = nil
	end
	if not Js.truthy(varName) then
		return nil
	end

	local nextScopedRefs = table.clone(scopedRefs)
	nextScopedRefs[varName] = true
	-- Skip args[1] (the iterator declaration) but preserve scoped refs elsewhere.
	local recursedArgs: { any } = Js.array({})
	for i, a in node.args do
		if i == 2 then
			recursedArgs[i] = a
		else
			recursedArgs[i] = materializeExprInternal(a, ctx, nextScopedRefs)
		end
	end
	local copy = Js.clone(node)
	copy.args = recursedArgs
	return copy
end

materializeExprInternal = function(node: any, ctx: any, scopedRefs: any): any
	local k = node.k
	if k == "Ref" then
		if scopedRefs[node.n] then
			return node
		end
		return resolveRef(node.n, ctx, "expr")
	elseif k == "Ph" then
		return node
	elseif k == "Comp" then
		if node.fn and not isRuntimeCall(node.name, ctx) then
			Validation.pushValidationIssue(ctx, node.name, "", { code = "unknown-function" })
			return { k = "Null" }
		end
		local lazy = materializeLazyBuiltin(node, ctx, scopedRefs)
		if lazy ~= nil then
			return lazy
		end
		-- Built-ins, library functions, action steps, reserved calls: keep as AST
		if isRuntimeCall(node.name, ctx) then
			return materializeCall(node, ctx, function(a: any)
				return materializeExprInternal(a, ctx, scopedRefs)
			end)
		end
		local recursedArgs: { any } = Js.array({})
		for i, a in node.args do
			recursedArgs[i] = materializeExprInternal(a, ctx, scopedRefs)
		end
		-- Catalog component: add mappedProps for the evaluator
		local def = catGet(ctx.cat, node.name)
		if def ~= nil then
			local mappedProps = Js.object({})
			local n = math.min(#def.params, #recursedArgs)
			for i = 1, n do
				Js.set(mappedProps, def.params[i].name, recursedArgs[i])
			end
			local copy = Js.clone(node)
			copy.args = recursedArgs
			copy.mappedProps = mappedProps
			return copy
		end
		-- Unknown component in expression: push error (same as value path)
		Validation.pushValidationIssue(ctx, node.name, "", {
			code = "unknown-component",
			available = catNames(ctx.cat),
		})
		local copy = Js.clone(node)
		copy.args = recursedArgs
		return copy
	elseif k == "Arr" then
		local els: { any } = Js.array({})
		for i, e in node.els do
			els[i] = materializeExprInternal(e, ctx, scopedRefs)
		end
		local copy = Js.clone(node)
		copy.els = els
		return copy
	elseif k == "Obj" then
		local entries: { any } = Js.array({})
		for i, entry in node.entries do
			entries[i] = Js.array({
				entry[1],
				materializeExprInternal(entry[2], ctx, scopedRefs),
			})
		end
		local copy = Js.clone(node)
		copy.entries = entries
		return copy
	elseif k == "BinOp" then
		local copy = Js.clone(node)
		copy.left = materializeExprInternal(node.left, ctx, scopedRefs)
		copy.right = materializeExprInternal(node.right, ctx, scopedRefs)
		return copy
	elseif k == "UnaryOp" then
		local copy = Js.clone(node)
		copy.operand = materializeExprInternal(node.operand, ctx, scopedRefs)
		return copy
	elseif k == "Ternary" then
		local copy = Js.clone(node)
		copy.cond = materializeExprInternal(node.cond, ctx, scopedRefs)
		copy["then"] = materializeExprInternal(node["then"], ctx, scopedRefs)
		copy["else"] = materializeExprInternal(node["else"], ctx, scopedRefs)
		return copy
	elseif k == "Member" then
		local copy = Js.clone(node)
		copy.obj = materializeExprInternal(node.obj, ctx, scopedRefs)
		return copy
	elseif k == "Index" then
		local copy = Js.clone(node)
		copy.obj = materializeExprInternal(node.obj, ctx, scopedRefs)
		copy.index = materializeExprInternal(node.index, ctx, scopedRefs)
		return copy
	elseif k == "Assign" then
		local copy = Js.clone(node)
		copy.value = materializeExprInternal(node.value, ctx, scopedRefs)
		return copy
	end
	-- Literals, StateRef, RuntimeRef — pass through unchanged
	return node
end

--
-- Normalize an AST node for use inside runtime expressions.
-- Resolves Refs, adds mappedProps to catalog Comp nodes.
-- Returns ASTNode — structure preserved for runtime evaluation by the evaluator.
--
materializeExpr = function(node: any, ctx: any): any
	return materializeExprInternal(node, ctx, {})
end

--
-- Schema-aware materialization: resolves refs, normalizes catalog component args
-- to named props, validates required props, applies defaults, converts literals
-- to plain values, and preserves runtime expressions as AST nodes — all in a
-- single recursive traversal.
--
-- Returns:
--   - ElementNode for catalog/unknown components
--   - ASTNode for builtins and runtime expression nodes
--   - Plain values for literals, arrays, objects
--   - null for placeholders
--
materializeValue = function(node: any, ctx: any): any
	local k = node.k
	if k == "Ref" then
		return resolveRef(node.n, ctx, "value")
	elseif k == "Str" then
		return node.v
	elseif k == "Num" then
		return node.v
	elseif k == "Bool" then
		return node.v
	elseif k == "Null" then
		return Js.null
	elseif k == "Ph" then
		return Js.null
	elseif k == "Arr" then
		local items: { any } = Js.array({})
		for _, e in node.els do
			-- Drop unresolved placeholders from arrays
			if e.k == "Ph" then
				continue
			end
			local value = materializeValue(e, ctx)
			-- Drop null entries from component/ref resolution (incomplete props, unresolved refs, unknown components)
			if Js.isNull(value) and (e.k == "Comp" or e.k == "Ref") then
				continue
			end
			table.insert(items, value)
		end
		return items
	elseif k == "Obj" then
		local o = Js.object({})
		for _, entry in node.entries do
			Js.set(o, entry[1], materializeValue(entry[2], ctx))
		end
		return o
	elseif k == "Comp" then
		local name = node.name
		local args = node.args

		if node.fn and not isRuntimeCall(name, ctx) then
			Validation.pushValidationIssue(ctx, name, "", { code = "unknown-function" })
			return Js.null
		end

		-- Inline Query/Mutation (not from a statement-level declaration) → validation error
		if Builtins.isReservedCall(name) then
			Validation.pushValidationIssue(ctx, name, "", { code = "inline-reserved" })
			return Js.null
		end

		-- Built-ins, library functions and action steps → preserve as ASTNode for runtime
		if isRuntimeCall(name, ctx) then
			local lazy = materializeLazyBuiltin(node, ctx, {})
			if lazy ~= nil then
				return lazy
			end
			return materializeCall(node, ctx, function(a: any)
				return materializeExpr(a, ctx)
			end)
		end

		local def = catGet(ctx.cat, name)
		local props = Js.object({})

		if def ~= nil then
			-- Set when a REQUIRED prop holds invalid data with no default to fall
			-- back on — the only case where invalidity reaches the component itself.
			local dropComponent = false
			-- Catalog component: map positional args → named props
			local n = math.min(#def.params, #args)
			for i = 1, n do
				local param = def.params[i]
				local value = materializeValue(args[i], ctx)
				Js.set(props, param.name, value)
				if param.schema == nil then
					continue
				end
				-- Single validation entry point: scalar leaf type/enum for simple
				-- props, recursive key/type checks (with pruning) for nested shapes.
				local nextValue =
					Validation.validateSchemaValue(value, param.schema, name, "/" .. param.name, ctx)
				if nextValue == Validation.INVALID then
					-- Invalid prop value (error already reported). Same resolution rule as
					-- every nested edge; propagation here means dropping the component.
					nextValue = Validation.resolveInvalidValue(param.required, param.defaultValue)
					if nextValue == Validation.INVALID then
						dropComponent = true
					elseif nextValue == nil then
						props[param.name] = nil
					end
				end
				if nextValue ~= Validation.INVALID and nextValue ~= nil then
					Js.set(props, param.name, nextValue)
				end
			end

			-- Report excess positional args (extra args are silently dropped)
			if #args > #def.params then
				Validation.pushValidationIssue(ctx, name, "", {
					code = "excess-args",
					declared = #def.params,
					got = #args,
				})
			end

			-- Validate required props — try defaultValue first before dropping
			local missingRequired = {}
			for _, p in def.params do
				if p.required and (props[p.name] == nil or Js.isNull(props[p.name])) then
					table.insert(missingRequired, p)
				end
			end
			if #missingRequired > 0 then
				local stillInvalid = {}
				for _, p in missingRequired do
					if p.defaultValue ~= nil then
						Js.set(props, p.name, p.defaultValue)
					else
						table.insert(stillInvalid, p)
					end
				end
				if #stillInvalid > 0 then
					for _, p in stillInvalid do
						Validation.pushValidationIssue(ctx, name, "/" .. p.name, {
							code = if props[p.name] ~= nil then "null-required" else "missing-required",
							signature = Validation.buildParamsSignature(name, def.params),
						})
					end
					return Js.null
				end
			end

			-- A required prop with unsalvageable data (no default) drops the component — its error was already reported during validation.
			if dropComponent then
				return Js.null
			end
		else
			-- Unknown component: error and drop from tree
			Validation.pushValidationIssue(ctx, name, "", {
				code = "unknown-component",
				available = catNames(ctx.cat),
			})
			return Js.null
		end

		local hasDynamicProps = false
		for _, v in props do
			if containsDynamicValue(v) then
				hasDynamicProps = true
				break
			end
		end
		local el = Js.object({})
		Js.set(el, "type", "element")
		Js.set(el, "typeName", name)
		Js.set(el, "props", props)
		Js.set(el, "partial", ctx.partial)
		Js.set(el, "hasDynamicProps", hasDynamicProps)
		if Js.truthy(node.componentId) then
			Js.set(el, "componentId", node.componentId)
		end
		return el
	end

	-- Runtime expression nodes → preserve as ASTNode, normalize children
	if Ast.isRuntimeExpr(node) then
		return materializeExpr(node, ctx)
	end
	-- Unreachable for well-formed AST, but preserve the value defensively.
	return node
end

return {
	containsDynamicValue = containsDynamicValue,
	withStatementId = withStatementId,
	withStatement = withStatement,
	nameArgs = nameArgs,
	mapCallArgs = mapCallArgs,
	materializeExpr = materializeExpr,
	materializeValue = materializeValue,
}
