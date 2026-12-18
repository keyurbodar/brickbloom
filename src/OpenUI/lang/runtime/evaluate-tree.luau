--!strict
-- Evaluate-tree: entry point for evaluating ElementNode prop trees.
--
-- Delegates to the evaluator's schema-aware evaluation when schema context
-- is available. This ensures reactive schemas, ActionPlan preservation,
-- Each loop variable substitution, and ternary resolution all happen in
-- a single unified pass.

local Js = require("../js")
local Types = require("../parser/types")
local EvaluateProp = require("./evaluate-prop")
local Evaluator = require("./evaluator")

export type EvalContext = {
	-- AST evaluation context (getState, resolveRef)
	ctx: any,
	-- Component library for reactive schema lookup
	library: any,
	-- Reactive binding store (null in v1 mode)
	store: any,
	-- Runtime errors collected during prop evaluation (optional — populated by evaluateElementProps).
	errors: { any }?,
}

local function pushError(errors: { any }?, err: any)
	if errors ~= nil then
		table.insert(errors, err)
	end
end

local evaluatePropValue: (any, EvalContext, any, any) -> any

-- Evaluate all AST nodes in an ElementNode tree's props.
-- Returns a new ElementNode with all props resolved to concrete values.
--
-- Uses the unified evaluator with schema context for reactive-aware evaluation.
local function evaluateElementProps(el: any, evalCtx: EvalContext): any
	if el.hasDynamicProps == false then
		return el
	end

	local schemaCtx = { library = evalCtx.library }
	local def = if evalCtx.library ~= nil and evalCtx.library.components ~= nil
		then evalCtx.library.components[el.typeName]
		else nil
	local evaluated = Js.object({})

	local key = ""
	local report = function(msg: string)
		pushError(
			evalCtx.errors,
			Js.ordered({
				source = "runtime",
				code = "runtime-error",
				component = el.typeName,
				statementId = el.statementId,
				message = string.format('Evaluating prop "%s" on %s failed: %s', key, el.typeName, msg),
				hint = string.format('Check the expression used for prop "%s"', key),
			}, { "source", "code", "component", "statementId", "message", "hint" })
		)
	end
	-- Library function calls and actions that fail report why here
	local propCtx = evalCtx
	if Js.truthy(evalCtx.ctx.functions) or Js.truthy(evalCtx.ctx.actions) then
		local ctx = Js.clone(evalCtx.ctx)
		ctx.reportError = report
		local cloned = Js.clone(evalCtx)
		cloned.ctx = ctx
		propCtx = cloned
	end

	for _, entry in Js.entries(el.props) do
		local propKey = entry[1]
		local value = entry[2]
		key = propKey
		local propSchema = nil
		if def ~= nil and def.props ~= nil and def.props.shape ~= nil then
			propSchema = def.props.shape[key]
		end
		local ok, result = pcall(function()
			return evaluatePropValue(value, propCtx, schemaCtx, propSchema)
		end)
		if ok then
			Js.set(evaluated, key, result)
		else
			-- Use raw value as fallback for this prop, collect structured error
			Js.set(evaluated, key, value)
			report(Js.errorMessage(result))
		end
	end

	local out = Js.clone(el)
	out.props = evaluated
	return out
end

-- Evaluate `root`, or the component a runtime entry (`rootExpression`) picks; null if none.
local function evaluateRoot(result: any, evalCtx: EvalContext): any
	if Js.truthy(result.root) then
		return evaluateElementProps(result.root, evalCtx)
	end
	if not Js.truthy(result.rootExpression) then
		return nil
	end
	local value = Evaluator.evaluate(result.rootExpression, evalCtx.ctx, { library = evalCtx.library })
	if Types.isElementNode(value) then
		return evaluateElementProps(value, evalCtx)
	end
	pushError(
		evalCtx.errors,
		Js.ordered({
			source = "runtime",
			code = "no-root",
			statementId = "root",
			message = "root does not evaluate to a component",
		}, { "source", "code", "statementId", "message" })
	)
	return nil
end

-- Evaluate a single prop value with schema awareness.
-- Delegates to shared evaluatePropCore with evaluate-tree-specific recursion callbacks.
function evaluatePropValue(value: any, evalCtx: EvalContext, schemaCtx: any, reactiveSchema: any): any
	return EvaluateProp.evaluatePropCore(value, evalCtx.ctx, schemaCtx, reactiveSchema, {
		recurseElement = function(el: any)
			return evaluateElementProps(el, evalCtx)
		end,
		recurse = function(v: any, rs: any)
			return evaluatePropValue(v, evalCtx, schemaCtx, rs)
		end,
	})
end

return {
	evaluateElementProps = evaluateElementProps,
	evaluateRoot = evaluateRoot,
}
