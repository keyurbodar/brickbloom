--!strict
-- Shared prop value evaluation logic: port of runtime/evaluate-prop.ts.
--
-- Both evaluator.ts (inline path) and evaluate-tree.ts (React path) need
-- identical prop evaluation — AST resolution, ReactiveAssign handling,
-- ElementNode recursion, ActionPlan preservation. The only difference is
-- how they recurse into ElementNodes.

local Js = require("../js")
local Ast = require("../parser/ast")
local Types = require("../parser/types")
local Reactive = require("../reactive")
local function getEvaluator(): any
	return require("./evaluator")
end
local Evaluator = getEvaluator()

export type PropEvalCallbacks = {
	-- How to recurse into an ElementNode (evaluator vs evaluate-tree differ here).
	recurseElement: (el: any) -> any,
	-- How to self-recurse for a prop value.
	recurse: (value: any, reactiveSchema: any) -> any,
}

local function isReactiveProp(reactiveSchema: any): boolean
	return Js.truthy(reactiveSchema) and Reactive.isReactiveSchema(reactiveSchema)
end

local function evaluatePropValue(
	value: any,
	context: any,
	schemaCtx: any,
	reactiveSchema: any,
	callbacks: PropEvalCallbacks
): any
	if Js.isNullish(value) then
		return value
	end
	if Js.typeof(value) ~= "object" then
		return value
	end

	-- A dynamic root can revisit already-evaluated bindings. Keep their expression
	-- deferred until the input supplies $value, just as for an AST-produced binding.
	if Evaluator.isReactiveAssign(value) then
		if isReactiveProp(reactiveSchema) then
			return value
		end
		return Js.coalesce(context.getState(value.target), Js.null)
	end

	-- AST node — evaluate with schema context
	if Ast.isASTNode(value) then
		-- StateRef on reactive prop → ReactiveAssign marker
		if value.k == "StateRef" and isReactiveProp(reactiveSchema) then
			return Js.ordered({
				__reactive = "assign",
				target = value.n,
				expr = Js.ordered({ k = "StateRef", n = "$value" }, { "k", "n" }),
			}, { "__reactive", "target", "expr" })
		end
		local result = Evaluator.evaluate(value, context, schemaCtx)
		-- ElementNode result (from ternary/Comp) → recurse into its props
		if Types.isElementNode(result) then
			return callbacks.recurseElement(result)
		end
		-- Array result (from Each) → recurse into any ElementNodes
		if Js.isArray(result) then
			local out: { any } = Js.array({})
			for i, item in result do
				out[i] = if Types.isElementNode(item) then callbacks.recurseElement(item) else item
			end
			return out
		end
		-- Strip ReactiveAssign from non-reactive props
		if Evaluator.isReactiveAssign(result) and not isReactiveProp(reactiveSchema) then
			return Js.coalesce(context.getState(result.target), Js.null)
		end
		return result
	end

	-- String on reactive schema → pass through (component's useStateField resolves it)
	if type(value) == "string" and isReactiveProp(reactiveSchema) then
		return value
	end

	-- Array — recurse
	if Js.isArray(value) then
		local out: { any } = Js.array({})
		for i, v in value do
			out[i] = callbacks.recurse(v, reactiveSchema)
		end
		return out
	end

	-- ElementNode — recurse with schema
	if Types.isElementNode(value) then
		return callbacks.recurseElement(value)
	end

	-- ActionPlan — preserve as-is (deferred click-time evaluation)
	if Evaluator.isActionPlan(value) then
		return value
	end

	-- Plain data object — recurse if contains nested objects
	-- NOTE: reactiveSchema is passed through — fixes nested reactive drop bug
	local needsEval = false
	for _, val in value do
		if type(val) == "table" and val ~= Js.null then
			needsEval = true
			break
		end
	end
	if needsEval then
		local result = Js.object({})
		for _, entry in Js.entries(value) do
			local k = entry[1]
			local v = entry[2]
			Js.set(result, k, callbacks.recurse(v, reactiveSchema))
		end
		return result
	end

	return value
end

-- Evaluate a single prop value with schema awareness. Handles AST nodes,
-- ReactiveAssign markers, nested ElementNodes, arrays, and ActionPlans.
local function evaluatePropCore(
	value: any,
	context: any,
	schemaCtx: any,
	reactiveSchema: any,
	callbacks: PropEvalCallbacks
): any
	local result = evaluatePropValue(value, context, schemaCtx, reactiveSchema, callbacks)
	-- Only real calls make custom steps: a plan read from data loses them
	return if Evaluator.isActionPlan(result) then Evaluator.ownSteps(result) else result
end

return {
	evaluatePropCore = evaluatePropCore,
}
