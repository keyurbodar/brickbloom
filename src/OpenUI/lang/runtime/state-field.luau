--!strict
-- State field resolution: port of runtime/state-field.ts.

local Js = require("../js")
local Evaluator = require("./evaluator")

export type StateField<T> = {
	name: string,
	value: T,
	setValue: (newValue: T) -> (),
	isReactive: boolean,
}

-- TS: T extends StateField<infer U> ? U : T
export type InferStateFieldValue<T> = T

local function resolveStateField(
	name: string,
	bindingValue: any,
	store: any,
	evaluationContext: any,
	fieldGetter: (string) -> any,
	fieldSetter: (string, any) -> ()
): StateField<any>
	if Evaluator.isReactiveAssign(bindingValue) and Js.truthy(store) and Js.truthy(evaluationContext) then
		local target = bindingValue.target
		local expr = bindingValue.expr
		return {
			name = name,
			value = store.get(target),
			setValue = function(value: any)
				local extraScope: { [string]: any } = { ["$value"] = value }
				local nextContext = Js.clone(evaluationContext)
				nextContext.extraScope = extraScope
				local nextValue = Evaluator.evaluate(expr, nextContext)
				store.set(target, nextValue)
			end,
			isReactive = true,
		}
	end

	return {
		name = name,
		value = Js.coalesce(fieldGetter(name), bindingValue),
		setValue = function(value: any)
			fieldSetter(name, value)
		end,
		isReactive = false,
	}
end

return {
	resolveStateField = resolveStateField,
}
