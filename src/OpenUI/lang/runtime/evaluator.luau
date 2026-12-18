--!strict
-- ─────────────────────────────────────────────────────────────────────────────
-- AST evaluator — resolves AST nodes to runtime values.
-- Framework-agnostic. Port of runtime/evaluator.ts.
-- ─────────────────────────────────────────────────────────────────────────────

local Js = require("../js")
local Ast = require("../parser/ast")
local Builtins = require("../parser/builtins")
local Materialize = require("../parser/materialize")
local Types = require("../parser/types")
local Validation = require("../parser/validation")
local Reactive = require("../reactive")
local req: any = require

-- Optional schema context for reactive-aware evaluation.
export type SchemaContext = {
	-- Component library — used to look up reactive schemas per prop.
	library: { components: { [string]: { props: { shape: { [string]: any }? }? } } },
}

export type EvaluationContext = {
	-- Read $variable from the store
	getState: (name: string) -> any,
	-- Resolve a reference to another declaration's evaluated value
	resolveRef: (name: string) -> any,
	-- Extra scope for $value injection during reactive prop evaluation
	extraScope: { [string]: any }?,
	-- Library functions: `library.toJSONSchema().functions` entries plus each `fn`.
	functions: { [string]: RuntimeFunction }?,
	-- Custom actions: the `library.toJSONSchema().actions` entries.
	actions: { [string]: any }?,
	-- Reports a runtime error, such as a library function call that evaluated to null.
	reportError: ((message: string) -> ())?,
}

-- A library function as the evaluator runs it.
export type RuntimeFunction = {
	description: string?,
	params: any,
	returns: any?,
	fn: (args: any) -> any,
}

export type ReactiveAssign = {
	__reactive: string,
	target: string,
	expr: any,
}

local function lookup(container: any, key: string): any
	if container == nil then
		return nil
	end
	if type(container.get) == "function" then
		return container:get(key)
	end
	return container[key]
end

local toNumber = Builtins.toNumber

local function isCanonicalIndex(key: string): boolean
	if key == "0" then
		return true
	end
	if not string.match(key, "^[1-9]%d*$") then
		return false
	end
	local n = tonumber(key)
	return n ~= nil and n < 4294967295
end

-- Object.fromEntries, with JS property enumeration order: array-index keys first
-- (ascending), then other string keys in insertion order.
local function objectFromEntries(entries: any): any
	local seen: { [string]: boolean } = {}
	local indexKeys: { number } = {}
	local indexValues: { [string]: any } = {}
	local stringOrder: { string } = {}
	local stringValues: { [string]: any } = {}
	for _, entry in entries do
		local k = entry[1]
		local v = entry[2]
		if k == nil then
			continue
		end
		if isCanonicalIndex(k) then
			if not seen[k] then
				seen[k] = true
				table.insert(indexKeys, tonumber(k) :: number)
			end
			indexValues[k] = v
		else
			if not seen[k] then
				seen[k] = true
				table.insert(stringOrder, k)
			end
			stringValues[k] = v
		end
	end
	table.sort(indexKeys)
	local outEntries: any = Js.array({})
	for _, n in indexKeys do
		local k = Js.numberToString(n)
		table.insert(outEntries, Js.array({ k, indexValues[k] }))
	end
	for _, k in stringOrder do
		table.insert(outEntries, Js.array({ k, stringValues[k] }))
	end
	return Js.fromEntries(outEntries)
end

local evaluate: any
local evaluateElementInline: any
local evaluatePropInline: any
local evaluateArgs: any
local callArgs: any
local checkValue: any
local missesRequired: any
local callFunction: any
local isActionPlan: any
local flattenPlans: any
local ownSteps: any
local evaluateActionCall: any
local evaluateLazyStep: any
local substituteRef: any
local mapValues: any
local evaluateLazyBuiltin: any

-- The custom steps made by real calls; a custom step read from data is not among them.
local customSteps: any = setmetatable({}, { __mode = "k" })

local function isReactiveAssign(value: any): boolean
	return type(value) == "table"
		and value ~= Js.null
		and type(value.__reactive) == "string"
		and value.__reactive == "assign"
end

-- @Percent(done, 10) with done = 3 -> {part: 3, total: 10}
function evaluateArgs(node: any, context: EvaluationContext, params: any?): any
	-- The parser names args in mappedProps; an AST from parseExpression() alone is named here
	local resolvedParams = params
	if resolvedParams == nil then
		local callDef = lookup(Builtins.BUILTIN_CALLS, node.name)
		resolvedParams = if callDef ~= nil and callDef.params ~= nil then callDef.params else {}
	end
	local named = node.mappedProps
	if named == nil then
		named = Materialize.nameArgs(node.args, resolvedParams)
	end
	local args = Js.object({})
	for _, entry in Js.entries(named) do
		Js.set(args, entry[1], evaluate(entry[2], context))
	end
	return args
end

-- A library function's or action's args; an explicit null for an optional param is omitted, so its default applies.
function callArgs(node: any, context: EvaluationContext, params: any): any
	local properties = params.properties
	local names: any = if properties ~= nil then Js.keys(properties) else Js.array({})
	local mappedParams: any = Js.array({})
	for _, name in names do
		table.insert(mappedParams, { name = name, required = false })
	end
	local args = evaluateArgs(node, context, mappedParams)
	local required = params.required
	for _, key in Js.keys(args) do
		if Js.isNull(args[key]) then
			local isRequired = false
			if required ~= nil then
				for _, r in required do
					if r == key then
						isRequired = true
						break
					end
				end
			end
			if not isRequired then
				args[key] = nil
			end
		end
	end
	return args
end

-- returns z.string() but fn gives 5 -> reports "@Percent: ... expects string but got number".
-- strict: any reported error gives INVALID instead of falling back to a default.
function checkValue(
	value: any,
	schema: any,
	name: string,
	path: string,
	context: EvaluationContext,
	strict: boolean?
): any
	local ctx: any = { errors = Js.array({}), partial = false }
	local checked = Validation.validateSchemaValue(value, schema, name, path, ctx)
	for _, e in ctx.errors do
		if context.reportError ~= nil then
			context.reportError("@" .. name .. ": " .. e.message)
		end
	end
	if strict and #ctx.errors > 0 then
		return Validation.INVALID
	end
	return checked
end

-- @Percent($p) with $p unset -> null, no error
function missesRequired(args: any, params: any): boolean
	local required = params.required
	if required == nil then
		return false
	end
	for _, key in required do
		local properties = params.properties
		local prop = if properties ~= nil then properties[key] else nil
		if Js.isNullish(args[key]) and Validation.getSchemaDefaultValue(prop) == nil then
			return true
		end
	end
	return false
end

-- @Percent(1, 0) where fn throws -> null, reports "@Percent threw: ..."
function callFunction(name: string, def: RuntimeFunction, node: any, context: EvaluationContext): any
	local raw = callArgs(node, context, def.params)
	if missesRequired(raw, def.params) then
		return Js.null
	end
	local args = checkValue(raw, def.params, name, "", context)
	if args == Validation.INVALID then
		return Js.null
	end
	local ok, result = pcall(def.fn, args)
	if not ok then
		if context.reportError ~= nil then
			context.reportError("@" .. name .. " threw: " .. Js.errorMessage(result))
		end
		return Js.null
	end
	if not Js.truthy(def.returns) then
		return result
	end
	local checked = checkValue(result, def.returns, name, "/returns", context)
	if checked == Validation.INVALID then
		return Js.null
	end
	return Js.coalesce(checked, Js.null)
end

-- True for an evaluated action plan (`{ steps: [...] }`).
function isActionPlan(value: any): boolean
	return type(value) == "table" and value ~= Js.null and Js.isArray(value.steps)
end

-- Flatten plans (and stray step objects) into one plan; other values are dropped.
function flattenPlans(values: any): any
	local steps: any = Js.array({})
	for _, v in values do
		if isActionPlan(v) then
			for _, s in v.steps do
				table.insert(steps, s)
			end
		elseif not Js.isNullish(v) and type(v) == "table" and v.type ~= nil then
			table.insert(steps, v)
		end
	end
	return ownSteps(Js.ordered(Js.object({ steps = steps }), { "steps" }))
end

-- Drops the custom steps no real call made, so data cannot pose as a custom action.
function ownSteps(plan: any): any
	local function own(s: any): boolean
		if type(s) == "table" and s ~= Js.null and s.type == "custom_action" then
			return customSteps[s] == true
		end
		return true
	end
	local allOwn = true
	for _, s in plan.steps do
		if not own(s) then
			allOwn = false
			break
		end
	end
	if allOwn then
		return plan
	end
	local steps: any = Js.array({})
	for _, s in plan.steps do
		if own(s) then
			table.insert(steps, s)
		end
	end
	local out = Js.clone(plan)
	out.steps = steps
	return out
end

-- A step call is a one-step plan, an invalid step an empty plan; Action([...]) flattens.
function evaluateActionCall(node: any, context: EvaluationContext): any
	local name = node.name
	local args = node.args
	if name == "Action" then
		local list = if #args > 0 then evaluate(args[1], context) else Js.array({})
		return flattenPlans(if Js.isArray(list) then list else Js.array({}))
	end
	local def: any = lookup(Builtins.BUILTIN_STEPS, name)
	local step: any
	local stepFn: any = if def ~= nil then def.step else nil
	if stepFn ~= nil then
		local evaluated = evaluateArgs(node, context)
		step = (stepFn :: any)(evaluated)
	else
		step = evaluateLazyStep(name, args)
	end
	local steps: any = Js.array({})
	if Js.truthy(step) then
		table.insert(steps, step)
	end
	return Js.ordered(Js.object({ steps = steps }), { "steps" })
end

-- The steps whose args are refs, read as AST.
function evaluateLazyStep(name: string, args: any): any
	if name == "Run" then
		-- Run(runtimeRef); an unresolved Ref is invalid
		local refNode = args[1]
		if refNode == nil or refNode.k ~= "RuntimeRef" then
			return Js.null
		end
		return Js.ordered(
			Js.object({
				type = Builtins.ACTION_STEPS.Run,
				statementId = refNode.n,
				refType = refNode.refType,
			}),
			{ "type", "statementId", "refType" }
		)
	elseif name == "Set" then
		-- Set($varName, value). valueAST is evaluated at click time by triggerAction;
		-- loop variables (e.g. t.id from Each) are pre-resolved by Each's substituteRef.
		if #args < 2 or args[1].k ~= "StateRef" then
			return Js.null
		end
		return Js.ordered(
			Js.object({
				type = Builtins.ACTION_STEPS.Set,
				target = args[1].n,
				valueAST = args[2],
			}),
			{ "type", "target", "valueAST" }
		)
	elseif name == "Reset" then
		-- Reset($var1, $var2, ...) restores declared defaults at runtime.
		local targets: any = Js.array({})
		for _, a in args do
			if a.k == "StateRef" then
				table.insert(targets, a.n)
			end
		end
		if #targets == 0 then
			return Js.null
		end
		return Js.ordered(
			Js.object({ type = Builtins.ACTION_STEPS.Reset, targets = targets }),
			{ "type", "targets" }
		)
	end
	return Js.null
end

function mapValues(record: any, fn: (any) -> any): any
	local out = Js.object({})
	for _, entry in Js.entries(record) do
		Js.set(out, entry[1], fn(entry[2]))
	end
	return out
end

--
-- * Substitute all Ref(varName) nodes in an AST tree with a literal value.
-- * This pre-resolves loop variables so deferred expressions (like Action steps)
-- * don't lose scope when evaluated later at click time.
--
function substituteRef(node: any, varName: string, value: any): any
	local k = node.k
	if k == "Ref" then
		return if node.n == varName then Ast.toLiteralAST(value) else node
	elseif k == "Member" then
		-- Member access on the loop var: t.id → resolve t, then access .id
		if Ast.isASTNode(node.obj) then
			local subObj = substituteRef(node.obj, varName, value)
			-- If obj resolved to a literal, we can inline the member access result
			if subObj.k == "Obj" then
				for _, entry in subObj.entries do
					if entry[1] == node.field then
						return entry[2]
					end
				end
			end
			local out = Js.clone(node)
			out.obj = subObj
			return out
		end
		return node
	elseif k == "Index" then
		local out = Js.clone(node)
		out.obj = if Ast.isASTNode(node.obj) then substituteRef(node.obj, varName, value) else node.obj
		out.index = if Ast.isASTNode(node.index)
			then substituteRef(node.index, varName, value)
			else node.index
		return out
	elseif k == "BinOp" then
		local out = Js.clone(node)
		out.left = substituteRef(node.left, varName, value)
		out.right = substituteRef(node.right, varName, value)
		return out
	elseif k == "UnaryOp" then
		local out = Js.clone(node)
		out.operand = substituteRef(node.operand, varName, value)
		return out
	elseif k == "Ternary" then
		local out = Js.clone(node)
		out.cond = substituteRef(node.cond, varName, value)
		out["then"] = substituteRef(node["then"], varName, value)
		out["else"] = substituteRef(node["else"], varName, value)
		return out
	elseif k == "Arr" then
		local out = Js.clone(node)
		local els: any = Js.array({})
		for _, e in node.els do
			table.insert(els, substituteRef(e, varName, value))
		end
		out.els = els
		return out
	elseif k == "Obj" then
		local out = Js.clone(node)
		local entries: any = Js.array({})
		for _, entry in node.entries do
			table.insert(entries, Js.array({ entry[1], substituteRef(entry[2], varName, value) }))
		end
		out.entries = entries
		return out
	elseif k == "Comp" then
		local sub = function(a: any): any
			return substituteRef(a, varName, value)
		end
		local out = Js.clone(node)
		local args: any = Js.array({})
		for _, a in node.args do
			table.insert(args, sub(a))
		end
		out.args = args
		if node.mappedProps ~= nil then
			out.mappedProps = mapValues(node.mappedProps, sub)
		end
		return out
	elseif k == "Assign" then
		local out = Js.clone(node)
		out.value = substituteRef(node.value, varName, value)
		return out
	end
	return node
end

--
-- * Evaluate an ElementNode's props with schema awareness. Used by evaluate()
-- * when schema context is available and a Comp produces an ElementNode that
-- * needs its own props evaluated with reactive schema detection.
--
function evaluateElementInline(el: any, context: EvaluationContext, schemaCtx: SchemaContext): any
	if el.hasDynamicProps == false then
		return el
	end
	local def = schemaCtx.library.components[el.typeName]
	local evaluated = Js.object({})

	for _, entry in Js.entries(el.props) do
		local key = entry[1]
		local value = entry[2]
		local propSchema = nil
		if def ~= nil and def.props ~= nil and def.props.shape ~= nil then
			propSchema = def.props.shape[key]
		end
		Js.set(evaluated, key, evaluatePropInline(value, context, schemaCtx, propSchema))
	end
	local out = Js.clone(el)
	out.props = evaluated
	return out
end

--
-- * Evaluate a single prop value with schema awareness.
-- * Delegates to shared evaluatePropCore with inline-specific recursion callbacks.
--
local evaluatePropCoreFn: any = nil
function evaluatePropInline(
	value: any,
	context: EvaluationContext,
	schemaCtx: SchemaContext,
	reactiveSchema: any
): any
	if evaluatePropCoreFn == nil then
		local mod = req("./evaluate-prop")
		evaluatePropCoreFn = mod.evaluatePropCore
	end
	return evaluatePropCoreFn(value, context, schemaCtx, reactiveSchema, {
		recurseElement = function(el: any): any
			return evaluateElementInline(el, context, schemaCtx)
		end,
		recurse = function(v: any, rs: any): any
			return evaluatePropInline(v, context, schemaCtx, rs)
		end,
	})
end

--
-- * Each(array, varName, template) — evaluate template once per array item.
-- * varName is user-defined (e.g. `issue`, `ticket`) — no $ prefix collision.
-- *
-- * Before evaluation, substitutes all Ref(varName) in the template with the
-- * current item's literal value. This ensures deferred expressions (like
-- * Action/Set steps) capture concrete values instead of dangling loop refs.
--
function evaluateLazyBuiltin(
	name: string,
	args: any,
	context: EvaluationContext,
	schemaCtx: SchemaContext?
): any
	if name == "Each" then
		if #args < 3 then
			return Js.array({})
		end
		local arr = evaluate(args[1], context)
		if not Js.isArray(arr) then
			return Js.array({})
		end

		local varArg = args[2]
		local varName = if varArg.k == "Ref" then varArg.n elseif varArg.k == "Str" then varArg.v else nil
		if not Js.truthy(varName) then
			return Js.array({})
		end
		local template = args[3]

		local out: any = Js.array({})
		for i = 1, #arr do
			local item = arr[i]
			-- Pre-substitute loop variable refs with concrete values in the template AST.
			-- This captures the item for deferred expressions (Action steps evaluated at click time).
			local substituted = substituteRef(template, varName, item)
			local childCtx: EvaluationContext = Js.clone(context)
			childCtx.resolveRef = function(refName: string): any
				if refName == varName then
					return item
				end
				return context.resolveRef(refName)
			end
			local result = evaluate(substituted, childCtx, schemaCtx)
			-- If schema context is available and result is an ElementNode, evaluate its props
			if schemaCtx ~= nil and Types.isElementNode(result) then
				result = evaluateElementInline(result, childCtx, schemaCtx)
			end
			table.insert(out, if result == nil then Js.null else result)
		end
		return out
	end
	return Js.null
end

--
-- * Evaluate an AST node to a runtime value.
--
function evaluate(node: any, context: EvaluationContext, schemaCtx: SchemaContext?): any
	local k = node.k

	-- ── Literals ──────────────────────────────────────────────────────────
	if k == "Str" or k == "Num" or k == "Bool" then
		return node.v
	elseif k == "Null" or k == "Ph" then
		return Js.null
	end

	-- ── State references ──────────────────────────────────────────────────
	if k == "StateRef" then
		local scoped = if context.extraScope ~= nil then context.extraScope[node.n] else nil
		if not Js.isNullish(scoped) then
			return scoped
		end
		return context.getState(node.n)
	end

	-- ── References ────────────────────────────────────────────────────────
	if k == "Ref" or k == "RuntimeRef" then
		return context.resolveRef(node.n)
	end

	-- ── Collections ───────────────────────────────────────────────────────
	if k == "Arr" then
		local out: any = Js.array({})
		for _, el in node.els do
			local value = evaluate(el, context)
			table.insert(out, if value == nil then Js.null else value)
		end
		return out
	elseif k == "Obj" then
		local entries: any = Js.array({})
		for _, kv in node.entries do
			local value = evaluate(kv[2], context)
			table.insert(entries, Js.array({ kv[1], value }))
		end
		return objectFromEntries(entries)
	end

	-- ── Component ─────────────────────────────────────────────────────────
	if k == "Comp" then
		-- Built-ins coerce their args, so they skip validation. Lazy ones get them unevaluated.
		local builtin = lookup(Builtins.BUILTINS, node.name)
		if builtin ~= nil then
			if builtin.lazy then
				return evaluateLazyBuiltin(node.name, node.args, context, schemaCtx)
			end
			return builtin.fn(evaluateArgs(node, context))
		end
		-- Built-in steps and Action([...]) → an ActionPlan
		if Builtins.isStep(node.name) then
			return evaluateActionCall(node, context)
		end
		local fns = context.functions
		if fns ~= nil and fns[node.name] ~= nil then
			return callFunction(node.name, fns[node.name], node, context)
		end
		-- Custom actions: a one-step plan; any invalid arg gives an empty plan, a no-op,
		-- even an optional one with a default: @ExportFile("r", "xlsx") must not export csv
		local acts = context.actions
		if acts ~= nil and acts[node.name] ~= nil then
			local def = acts[node.name]
			local args = callArgs(node, context, def.params)
			if missesRequired(args, def.params) then
				return Js.ordered(Js.object({ steps = Js.array({}) }), { "steps" })
			end
			local params = checkValue(args, def.params, node.name, "", context, true)
			if params == Validation.INVALID then
				return Js.ordered(Js.object({ steps = Js.array({}) }), { "steps" })
			end
			local step = Js.ordered(
				Js.object({
					type = "custom_action",
					name = node.name,
					params = params,
				}),
				{ "type", "name", "params" }
			)
			customSteps[step] = true
			return Js.ordered(Js.object({ steps = Js.array({ step }) }), { "steps" })
		end
		-- If parser already mapped args→props (via materializeExpr), use named props.
		-- With schema context: emit ReactiveAssign for StateRef on reactive props.
		-- Without schema context: preserve StateRef as AST for evaluate-tree to handle.
		if node.mappedProps ~= nil then
			local def = nil
			if schemaCtx ~= nil and schemaCtx.library ~= nil then
				def = schemaCtx.library.components[node.name]
			end
			local props = Js.object({})
			for _, entry in Js.entries(node.mappedProps) do
				local key = entry[1]
				local val = entry[2]
				local propSchema = nil
				if def ~= nil and def.props ~= nil and def.props.shape ~= nil then
					propSchema = def.props.shape[key]
				end
				if val.k == "StateRef" and propSchema ~= nil and Reactive.isReactiveSchema(propSchema) then
					-- Reactive schema + StateRef → emit ReactiveAssign marker
					Js.set(
						props,
						key,
						Js.ordered(
							Js.object({
								__reactive = "assign",
								target = val.n,
								expr = Js.ordered(Js.object({ k = "StateRef", n = "$value" }), { "k", "n" }),
							}),
							{ "__reactive", "target", "expr" }
						)
					)
				elseif val.k == "StateRef" then
					-- Non-reactive StateRef or no schema context → preserve for evaluate-tree
					Js.set(props, key, if schemaCtx ~= nil then context.getState(val.n) else val)
				else
					Js.set(props, key, evaluate(val, context, schemaCtx))
				end
			end
			local resultKeys = { "type", "typeName", "props", "partial", "hasDynamicProps" }
			local result = Js.object({
				type = "element",
				typeName = node.name,
				props = props,
				partial = false,
				hasDynamicProps = true,
			})
			if node.componentId ~= nil and Js.truthy(node.componentId) then
				result.componentId = node.componentId
				table.insert(resultKeys, "componentId")
			end
			result = Js.ordered(result, resultKeys)
			-- If we have schema context, recursively evaluate nested ElementNodes in props
			if schemaCtx ~= nil then
				for _, entry in Js.entries(props) do
					local key = entry[1]
					local val = entry[2]
					if Types.isElementNode(val) then
						props[key] = evaluateElementInline(val, context, schemaCtx)
					elseif Js.isArray(val) then
						local mapped: any = Js.array({})
						for _, item in val do
							table.insert(
								mapped,
								if Types.isElementNode(item)
									then evaluateElementInline(item, context, schemaCtx)
									else item
							)
						end
						props[key] = mapped
					end
				end
			end
			return result
		end
		-- After materializeValue, all catalog/unknown components are lowered to
		-- ElementNode at parse time. Only builtins and mappedProps Comp nodes
		-- reach here. If we somehow get an unmapped Comp, warn and return null.
		print("[openui] Unexpected unmapped Comp node: " .. tostring(node.name))
		return Js.null
	end

	-- ── Binary operators ──────────────────────────────────────────────────
	if k == "BinOp" then
		local op = node.op
		-- Short-circuit operators evaluate lazily
		if op == "&&" then
			local left = evaluate(node.left, context)
			return if Js.truthy(left) then evaluate(node.right, context) else left
		elseif op == "||" then
			local left = evaluate(node.left, context)
			return if Js.truthy(left) then left else evaluate(node.right, context)
		end

		local left = evaluate(node.left, context)
		local right = evaluate(node.right, context)

		if op == "+" then
			if type(left) == "string" or type(right) == "string" then
				-- Treat null/undefined as "" for string concat to avoid "textnull"
				return Js.String(Js.coalesce(left, "")) .. Js.String(Js.coalesce(right, ""))
			end
			return toNumber(left) + toNumber(right)
		elseif op == "-" then
			return toNumber(left) - toNumber(right)
		elseif op == "*" then
			return toNumber(left) * toNumber(right)
		elseif op == "/" then
			-- DSL design choice: division by zero returns 0 instead of JavaScript's Infinity/NaN.
			local rn = toNumber(right)
			return if rn == 0 then 0 else toNumber(left) / rn
		elseif op == "%" then
			local rn = toNumber(right)
			return if rn == 0 then 0 else math.fmod(toNumber(left), rn)
		elseif op == "==" then
			-- Use loose equality so that e.g. 5 == "5" is true,
			-- consistent with the toNumber coercion used by comparison operators.
			return Js.looseEquals(left, right)
		elseif op == "!=" then
			return not Js.looseEquals(left, right)
		elseif op == ">" then
			return toNumber(left) > toNumber(right)
		elseif op == "<" then
			return toNumber(left) < toNumber(right)
		elseif op == ">=" then
			return toNumber(left) >= toNumber(right)
		elseif op == "<=" then
			return toNumber(left) <= toNumber(right)
		end
		return Js.null
	end

	-- ── Unary operators ───────────────────────────────────────────────────
	if k == "UnaryOp" then
		if node.op == "!" then
			return not Js.truthy(evaluate(node.operand, context))
		elseif node.op == "-" then
			return -toNumber(evaluate(node.operand, context))
		end
		return Js.null
	end

	-- ── Ternary ───────────────────────────────────────────────────────────
	if k == "Ternary" then
		local cond = evaluate(node.cond, context)
		return if Js.truthy(cond) then evaluate(node["then"], context) else evaluate(node["else"], context)
	end

	-- ── Member access ─────────────────────────────────────────────────────
	if k == "Member" then
		local obj = evaluate(node.obj, context)
		if Js.isNullish(obj) then
			return Js.null
		end
		-- Array pluck: if obj is an array, extract field from every element
		if Js.isArray(obj) then
			if node.field == "length" then
				return #obj
			end
			local out: any = Js.array({})
			for _, item in obj do
				local value = nil
				if not Js.isNullish(item) then
					if Js.isArray(item) then
						if node.field == "length" then
							value = #item
						elseif isCanonicalIndex(node.field) then
							value = item[(tonumber(node.field) :: number) + 1]
						else
							value = item[node.field]
						end
					elseif type(item) == "table" then
						value = item[node.field]
					elseif type(item) == "string" and node.field == "length" then
						value = #item
					end
				end
				table.insert(out, if value == nil then Js.null else value)
			end
			return out
		end
		if type(obj) == "table" then
			return obj[node.field]
		elseif type(obj) == "string" and node.field == "length" then
			return #obj
		end
		return nil
	end

	-- ── Index access ──────────────────────────────────────────────────────
	if k == "Index" then
		local obj = evaluate(node.obj, context)
		local idx = evaluate(node.index, context)
		if Js.isNullish(obj) or Js.isNullish(idx) then
			return Js.null
		end
		if Js.isArray(obj) then
			-- JS index is 0-based; Luau arrays are 1-based.
			return obj[toNumber(idx) + 1]
		end
		if type(obj) == "table" then
			return obj[Js.String(idx)]
		elseif type(obj) == "string" then
			local n = Js.Number(idx)
			if Js.isInteger(n) and n >= 0 and n < #obj then
				return string.sub(obj, n + 1, n + 1)
			end
			return nil
		end
		return nil
	end

	-- ── Assignment ────────────────────────────────────────────────────────
	if k == "Assign" then
		return Js.ordered(
			Js.object({
				__reactive = "assign",
				target = node.target,
				expr = node.value,
			}),
			{ "__reactive", "target", "expr" }
		)
	end

	return nil
end

--
-- * Strip a ReactiveAssign to its current value in a non-reactive context.
-- * When transport args or non-reactive props contain a ReactiveAssign, this
-- * resolves it to the current state value (or null if getState is unavailable).
--
local function stripReactiveAssign(value: any, context: EvaluationContext): any
	if not isReactiveAssign(value) then
		return value
	end
	return Js.coalesce(context.getState(value.target), Js.null)
end

return {
	isReactiveAssign = isReactiveAssign,
	evaluate = evaluate,
	stripReactiveAssign = stripReactiveAssign,
	isActionPlan = isActionPlan,
	ownSteps = ownSteps,
}
