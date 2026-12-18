--!strict
-- Built-in functions and action steps (defined like library ones), and reserved calls.

local Js = require("../js")
local Functions = require("../functions")
local Signature = require("../signature")

export type BuiltinFunction = any
export type ActionRef = any
export type BuiltinStep = any

local function schemaObject(fields: { any }): any
	local properties = Js.object({})
	local order: { string } = Js.array({}) :: any
	local required: { string } = Js.array({}) :: any
	for _, field in fields do
		properties[field.name] = field.schema
		table.insert(order, field.name)
		if not field.optional then
			table.insert(required, field.name)
		end
	end
	Js.ordered(properties, order)
	return Js.object({
		type = "object",
		properties = properties,
		required = required,
		order = order,
	})
end

local function anySchema(): any
	return Js.object({})
end

local function numberSchema(): any
	return Js.object({ type = "number" })
end

local function stringSchema(): any
	return Js.object({ type = "string" })
end

local function arraySchemaOf(items: any): any
	return Js.object({ type = "array", items = items })
end

local function arraySchema(): any
	return arraySchemaOf(anySchema())
end

local function enumSchema(values: { string }): any
	return Js.object({ type = "string", enum = Js.array(values) })
end

local function recordSchema(): any
	return Js.object({ type = "object", additionalProperties = anySchema() })
end

local function numberOrListSchema(): any
	return Js.object({
		anyOf = Js.array({
			numberSchema(),
			arraySchemaOf(numberSchema()),
		}),
	})
end

local function numbersSchema(): any
	return schemaObject({
		{ name = "numbers", schema = arraySchemaOf(numberSchema()) },
	})
end

-- Resolve a field path on an object. Supports dot-paths: "state.name" -> obj.state.name
local function splitDotPath(path: string): { string }
	local parts: { string } = {}
	local start = 1
	while true do
		local dot = string.find(path, ".", start, true)
		if dot == nil then
			table.insert(parts, string.sub(path, start))
			break
		end
		table.insert(parts, string.sub(path, start, dot - 1))
		start = dot + 1
	end
	return parts
end

local function resolveField(obj: any, path: any): any
	if not Js.truthy(path) or Js.isNullish(obj) then
		return nil
	end
	if not string.find(path, ".", 1, true) then
		if type(obj) == "table" then
			return obj[path]
		end
		return nil
	end
	local cur = obj
	for _, part in splitDotPath(path) do
		if Js.isNullish(cur) then
			return nil
		end
		if type(cur) ~= "table" then
			return nil
		end
		cur = cur[part]
	end
	return cur
end

local function toNumber(val: any): number
	if type(val) == "number" then
		return val
	elseif type(val) == "string" then
		local n = Js.Number(val)
		return if Js.isNaN(n) then 0 else n
	elseif type(val) == "boolean" then
		return if val then 1 else 0
	end
	return 0
end

local function sumOf(arr: { any }): number
	local total = 0
	for _, value in arr do
		total += toNumber(value)
	end
	return total
end

-- Applies a numeric function to a number, or to each element of a list (nested lists too).
local function elementwise(value: any, fn: (number) -> number): any
	if Js.isArray(value) then
		local out = Js.array({})
		for i, item in value do
			out[i] = elementwise(item, fn)
		end
		return out
	end
	return fn(toNumber(value))
end

local function isNumericLike(value: any): boolean
	if type(value) == "number" then
		return true
	end
	if type(value) == "string" then
		return value ~= "" and not Js.isNaN(Js.Number(value))
	end
	return false
end

local function jsMin(a: number, b: number): number
	if a ~= a or b ~= b then
		return 0 / 0
	end
	if a == b then
		if a == 0 and (1 / a < 0 or 1 / b < 0) then
			return -0.0
		end
		return a
	end
	return if a < b then a else b
end

local function jsMax(a: number, b: number): number
	if a ~= a or b ~= b then
		return 0 / 0
	end
	if a == b then
		if a == 0 and (1 / a > 0 or 1 / b > 0) then
			return 0.0
		end
		return a
	end
	return if a > b then a else b
end

local function jsRound(x: number): number
	if x ~= x or x == math.huge or x == -math.huge or x == 0 then
		return x
	end
	if math.abs(x) >= 4503599627370496 then
		return x
	end
	return math.floor(x + 0.5)
end

local function compareSortValues(a: any, b: any, field: string, desc: boolean): number
	local av = if Js.truthy(field) then resolveField(a, field) else a
	local bv = if Js.truthy(field) then resolveField(b, field) else b
	local aIsNumeric = isNumericLike(av)
	local bIsNumeric = isNumericLike(bv)
	if aIsNumeric and bIsNumeric then
		local diff = toNumber(av) - toNumber(bv)
		return if desc then -diff else diff
	end
	local cmp = Js.localeCompare(Js.String(Js.coalesce(av, "")), Js.String(Js.coalesce(bv, "")))
	return if desc then -cmp else cmp
end

local builtins: { any } = {
	Functions.defineFunction({
		name = "Count",
		description = "Returns array length",
		params = schemaObject({
			{ name = "array", schema = arraySchema() },
		}),
		returns = numberSchema(),
		fn = function(args: any): any
			local array = args.array
			return if Js.isArray(array) then #array else 0
		end,
	}),
	Functions.defineFunction({
		name = "First",
		description = "Returns first element of array",
		params = schemaObject({
			{ name = "array", schema = arraySchema() },
		}),
		returns = anySchema(),
		fn = function(args: any): any
			local array = args.array
			if Js.isArray(array) then
				return Js.coalesce(array[1], Js.null)
			end
			return Js.null
		end,
	}),
	Functions.defineFunction({
		name = "Last",
		description = "Returns last element of array",
		params = schemaObject({
			{ name = "array", schema = arraySchema() },
		}),
		returns = anySchema(),
		fn = function(args: any): any
			local array = args.array
			if Js.isArray(array) then
				return Js.coalesce(array[#array], Js.null)
			end
			return Js.null
		end,
	}),
	Functions.defineFunction({
		name = "Sum",
		description = "Sum of numeric array",
		params = numbersSchema(),
		returns = numberSchema(),
		fn = function(args: any): any
			local numbers = args.numbers
			if Js.isArray(numbers) then
				return sumOf(numbers)
			end
			return 0
		end,
	}),
	Functions.defineFunction({
		name = "Avg",
		description = "Average of numeric array",
		params = numbersSchema(),
		returns = numberSchema(),
		fn = function(args: any): any
			local numbers = args.numbers
			if Js.isArray(numbers) and #numbers > 0 then
				return sumOf(numbers) / #numbers
			end
			return 0
		end,
	}),
	Functions.defineFunction({
		name = "Min",
		description = "Minimum value in array",
		params = numbersSchema(),
		returns = numberSchema(),
		fn = function(args: any): any
			local numbers = args.numbers
			if Js.isArray(numbers) and #numbers > 0 then
				local acc = toNumber(numbers[1])
				for i = 1, #numbers do
					acc = jsMin(acc, toNumber(numbers[i]))
				end
				return acc
			end
			return 0
		end,
	}),
	Functions.defineFunction({
		name = "Max",
		description = "Maximum value in array",
		params = numbersSchema(),
		returns = numberSchema(),
		fn = function(args: any): any
			local numbers = args.numbers
			if Js.isArray(numbers) and #numbers > 0 then
				local acc = toNumber(numbers[1])
				for i = 1, #numbers do
					acc = jsMax(acc, toNumber(numbers[i]))
				end
				return acc
			end
			return 0
		end,
	}),
	Functions.defineFunction({
		name = "Sort",
		description = 'Sort array by field. Direction: "asc" (default) or "desc"',
		params = schemaObject({
			{ name = "array", schema = arraySchema() },
			{ name = "field", schema = stringSchema() },
			{ name = "direction", schema = enumSchema({ "asc", "desc" }), optional = true },
		}),
		returns = arraySchema(),
		fn = function(args: any): any
			local array = args.array
			local field = args.field
			local direction = args.direction
			if not Js.isArray(array) then
				return array
			end
			local f = Js.String(Js.coalesce(field, ""))
			local desc = Js.String(Js.coalesce(direction, "asc")) == "desc"
			local indexed: { { value: any, index: number } } = {}
			for i = 1, #array do
				indexed[i] = { value = array[i], index = i }
			end
			table.sort(
				indexed,
				function(a: { value: any, index: number }, b: { value: any, index: number }): boolean
					local cmp = compareSortValues(a.value, b.value, f, desc)
					if cmp == 0 or Js.isNaN(cmp) then
						return a.index < b.index
					end
					return cmp < 0
				end
			)
			local out = Js.array({})
			for i, entry in indexed do
				out[i] = entry.value
			end
			return out
		end,
	}),
	Functions.defineFunction({
		name = "Filter",
		description = "Filter array by field value",
		params = schemaObject({
			{ name = "array", schema = arraySchema() },
			{ name = "field", schema = stringSchema() },
			{
				name = "operator",
				schema = enumSchema({ "==", "!=", ">", "<", ">=", "<=", "contains" }),
			},
			{ name = "value", schema = anySchema() },
		}),
		returns = arraySchema(),
		fn = function(args: any): any
			local array = args.array
			local field = args.field
			local operator = args.operator
			local value = args.value
			if not Js.isArray(array) then
				return Js.array({})
			end
			local f = Js.String(Js.coalesce(field, ""))
			local o = Js.String(Js.coalesce(operator, "=="))
			local out = Js.array({})
			for _, item in array do
				local v = if Js.truthy(f) then resolveField(item, f) else item
				local keep = false
				if o == "==" then
					keep = Js.looseEquals(v, value)
				elseif o == "!=" then
					keep = not Js.looseEquals(v, value)
				elseif o == ">" then
					keep = toNumber(v) > toNumber(value)
				elseif o == "<" then
					keep = toNumber(v) < toNumber(value)
				elseif o == ">=" then
					keep = toNumber(v) >= toNumber(value)
				elseif o == "<=" then
					keep = toNumber(v) <= toNumber(value)
				elseif o == "contains" then
					local haystack = Js.String(Js.coalesce(v, ""))
					local needle = Js.String(Js.coalesce(value, ""))
					keep = string.find(haystack, needle, 1, true) ~= nil
				else
					keep = false
				end
				if keep then
					table.insert(out, item)
				end
			end
			return out
		end,
	}),
	Functions.defineFunction({
		name = "Round",
		description = "Round to N decimal places (default 0)",
		params = schemaObject({
			{ name = "number", schema = numberOrListSchema() },
			{ name = "decimals", schema = numberSchema(), optional = true },
		}),
		returns = numberOrListSchema(),
		fn = function(args: any): any
			local number = args.number
			local decimals = args.decimals
			local d = if not Js.isNullish(decimals) then toNumber(decimals) else 0
			local factor = 10 ^ d
			return elementwise(number, function(n: number): number
				return jsRound(n * factor) / factor
			end)
		end,
	}),
	Functions.defineFunction({
		name = "Abs",
		description = "Absolute value",
		params = schemaObject({
			{ name = "number", schema = numberOrListSchema() },
		}),
		returns = numberOrListSchema(),
		fn = function(args: any): any
			return elementwise(args.number, function(n: number): number
				return math.abs(n)
			end)
		end,
	}),
	Functions.defineFunction({
		name = "Floor",
		description = "Round down to nearest integer",
		params = schemaObject({
			{ name = "number", schema = numberOrListSchema() },
		}),
		returns = numberOrListSchema(),
		fn = function(args: any): any
			return elementwise(args.number, function(n: number): number
				return math.floor(n)
			end)
		end,
	}),
	Functions.defineFunction({
		name = "Ceil",
		description = "Round up to nearest integer",
		params = schemaObject({
			{ name = "number", schema = numberOrListSchema() },
		}),
		returns = numberOrListSchema(),
		fn = function(args: any): any
			return elementwise(args.number, function(n: number): number
				return math.ceil(n)
			end)
		end,
	}),
	{
		name = "Each",
		description = "Evaluate template for each element. varName is the loop variable — use it ONLY inside the template expression (inline). Do NOT create a separate statement for the template.",
		params = schemaObject({
			{ name = "array", schema = arraySchema() },
			{ name = "varName", schema = stringSchema() },
			{ name = "template", schema = anySchema() },
		}),
		lazy = true,
	},
}

local builtinEntries: { { any } } = Js.array({}) :: any
for _, builtin in builtins do
	table.insert(builtinEntries, Js.array({ builtin.name, builtin }))
end
-- All built-in functions by name, in prompt order.
local BUILTINS: any = Js.fromEntries(builtinEntries)

-- Maps parser-level action step names → runtime step type values. Single source of truth.
local ACTION_STEPS: any = Js.ordered(
	Js.object({
		Run = "run",
		ToAssistant = "continue_conversation",
		OpenUrl = "open_url",
		Set = "set",
		Reset = "reset",
	}),
	{ "Run", "ToAssistant", "OpenUrl", "Set", "Reset" }
)

-- A schema that only names its type in prompt signatures, e.g. `$variable`.
local function named(id: string): any
	local schema = anySchema()
	Signature.tagPromptName(schema, id)
	return schema
end

local function openUrlData(): any
	return schemaObject({
		{ name = "type", schema = Js.object({ type = "string", const = "open_url" }) },
		{ name = "url", schema = stringSchema() },
	})
end

local function toAssistantData(): any
	return schemaObject({
		{ name = "type", schema = Js.object({ type = "string", const = "continue_conversation" }) },
		{ name = "context", schema = stringSchema(), optional = true },
	})
end

local actionSchema: any = Js.object({
	anyOf = Js.array({
		openUrlData(),
		toAssistantData(),
		schemaObject({
			{ name = "type", schema = stringSchema() },
			{ name = "params", schema = recordSchema(), optional = true },
		}),
	}),
})
Signature.tagPromptName(actionSchema, "ActionExpression")

-- Schema for a component's action prop: `action: action().optional()`.
local function action(): any
	return actionSchema
end

-- Refs of the built-in steps that have a legacy JSON shape, for restricted action slots.
local steps: any = Js.ordered(
	Js.object({
		OpenUrl = Js.object({
			ref = Signature.actionRef("OpenUrl", openUrlData()),
		}),
		ToAssistant = Js.object({
			ref = Signature.actionRef("ToAssistant", toAssistantData()),
		}),
	}),
	{ "OpenUrl", "ToAssistant" }
)

-- The action `$defs` of every library, e.g. action: {$ref: "#/$defs/ActionExpression"}.
local ACTION_DEFS: any = Js.ordered(
	Js.object({
		ActionExpression = actionSchema,
		OpenUrl = steps.OpenUrl.ref,
		ToAssistant = steps.ToAssistant.ref,
	}),
	{ "ActionExpression", "OpenUrl", "ToAssistant" }
)

local runAction = Functions.defineAction({
	name = "Run",
	description = "Execute a Mutation or re-fetch a Query (ref must be a declared Query/Mutation)",
	params = schemaObject({
		{ name = "ref", schema = named("Query | Mutation") },
	}),
})
Js.set(runAction, "lazy", true)

local toAssistantAction = Functions.defineAction({
	name = "ToAssistant",
	description = 'Send a message to the assistant (for conversational buttons like "Tell me more", "Explain this"). The optional context is any value (object, array, string, number) passed to the assistant as hidden data, e.g. @ToAssistant("Show details", {orderId: 42})',
	params = schemaObject({
		{ name = "message", schema = stringSchema() },
		{ name = "context", schema = anySchema(), optional = true },
	}),
})
Js.set(toAssistantAction, "ref", steps.ToAssistant.ref)
-- The context may be any value and is passed through unchanged; null means none
Js.set(toAssistantAction, "step", function(args: any): any
	local message = args.message
	local context = Js.coalesce(args.context, nil)
	local result = Js.object({
		type = ACTION_STEPS.ToAssistant,
		message = Js.String(Js.coalesce(message, "")),
	})
	result.context = context
	-- `context: undefined` stays an own key, as in TS (the serializer prints it).
	return Js.ordered(result, { "type", "message", "context" })
end)

local openUrlAction = Functions.defineAction({
	name = "OpenUrl",
	description = "Navigate to a URL",
	params = schemaObject({
		{ name = "url", schema = stringSchema() },
	}),
})
Js.set(openUrlAction, "ref", steps.OpenUrl.ref)
Js.set(openUrlAction, "step", function(args: any): any
	local url = args.url
	return Js.ordered(
		Js.object({
			type = ACTION_STEPS.OpenUrl,
			url = Js.String(Js.coalesce(url, "")),
		}),
		{ "type", "url" }
	)
end)

local setAction = Functions.defineAction({
	name = "Set",
	description = "Set a $variable to a specific value",
	params = schemaObject({
		{ name = "variable", schema = named("$variable") },
		{ name = "value", schema = anySchema() },
	}),
})
Js.set(setAction, "lazy", true)

local resetAction = Functions.defineAction({
	name = "Reset",
	description = 'Reset $variables to their declared defaults; pass several to reset each (e.g. @Reset($title, $priority) restores $title="" and $priority="medium")',
	params = schemaObject({
		{ name = "variable", schema = named("$variable") },
	}),
})
Js.set(resetAction, "lazy", true)

local builtinSteps: { any } = {
	runAction,
	toAssistantAction,
	openUrlAction,
	setAction,
	resetAction,
}

local stepEntries: { { any } } = Js.array({}) :: any
for _, stepDef in builtinSteps do
	table.insert(stepEntries, Js.array({ stepDef.name, stepDef }))
end
-- All built-in steps by name, in prompt order.
local BUILTIN_STEPS: any = Js.fromEntries(stepEntries)

local function getSchemaParamOrder(paramsSchema: any): { string }
	if type(paramsSchema) == "table" and paramsSchema ~= Js.null then
		if Js.isArray(paramsSchema.order) then
			return paramsSchema.order
		end
		if type(paramsSchema.properties) == "table" and paramsSchema.properties ~= Js.null then
			return Js.keys(paramsSchema.properties)
		end
	end
	return {}
end

local function callDef(kind: string, def: any): any
	local paramNames = getSchemaParamOrder(def.params)
	local params = Js.array({})
	for _, name in paramNames do
		table.insert(params, Js.ordered(Js.object({ name = name, required = false }), { "name", "required" }))
	end
	local result = Js.object({
		kind = kind,
		params = params,
		builtin = true,
	})
	local keys = { "kind", "params", "builtin" }
	if Js.truthy(def.lazy) then
		result.lazy = true
		table.insert(keys, "lazy")
	end
	return Js.ordered(result, keys)
end

local callEntries: { { any } } = Js.array({}) :: any
for _, builtin in builtins do
	table.insert(callEntries, Js.array({ builtin.name, callDef("function", builtin) }))
end
for _, stepDef in builtinSteps do
	table.insert(callEntries, Js.array({ stepDef.name, callDef("action", stepDef) }))
end
table.insert(
	callEntries,
	Js.array({
		"Action",
		Js.ordered(
			Js.object({
				kind = "action",
				params = Js.array({
					Js.ordered(Js.object({ name = "steps", required = true }), { "name", "required" }),
				}),
				builtin = true,
				lazy = true,
			}),
			{ "kind", "params", "builtin", "lazy" }
		),
	})
)
local rawCalls: any = Js.fromEntries(callEntries)
local callMethods: any = {}
callMethods.get = function(a: any, b: any): any
	local key = if b ~= nil then b else a
	if key == nil then
		return nil
	end
	return rawCalls[key]
end
callMethods.has = function(a: any, b: any): boolean
	local key = if b ~= nil then b else a
	if key == nil then
		return false
	end
	return rawCalls[key] ~= nil
end
setmetatable(rawCalls, {
	__name = "object",
	__index = function(_: any, key: any): any
		return callMethods[key]
	end,
})
-- The built-in functions, steps and Action: the base of every library's call registry.
local BUILTIN_CALLS: any = rawCalls

-- getCallDefs(cat).get("Percent") -> the library's @Percent; no cat -> built-ins only
local function getCallDefs(cat: any): any
	if not Js.isNullish(cat) and type(cat) == "table" then
		local callDefs = cat.callDefs
		if not Js.isNullish(callDefs) then
			return callDefs
		end
	end
	return BUILTIN_CALLS
end

-- True for a built-in function, step, or Action (not a component).
local function isBuiltin(name: string): boolean
	return BUILTIN_CALLS.has(name)
end

-- True for a step call: a built-in step, Action, or one of `actions`.
local function isStep(name: string, actions: any?): boolean
	local def = BUILTIN_CALLS.get(name)
	if def ~= nil and def.kind == "action" then
		return true
	end
	if Js.truthy(actions) and type(actions) == "table" and actions ~= Js.null and name ~= nil then
		return rawget(actions, name) ~= nil
	end
	return false
end

-- Reserved statement-level call names — not builtins, not components
local RESERVED_CALLS: any = Js.ordered(
	Js.object({
		Query = "Query",
		Mutation = "Mutation",
	}),
	{ "Query", "Mutation" }
)

-- Check if a name is a reserved statement call (Query, Mutation)
local function isReservedCall(name: string): boolean
	if name == nil then
		return false
	end
	return RESERVED_CALLS[name] ~= nil
end

return {
	BUILTINS = BUILTINS,
	ACTION_STEPS = ACTION_STEPS,
	action = action,
	steps = steps,
	ACTION_DEFS = ACTION_DEFS,
	BUILTIN_STEPS = BUILTIN_STEPS,
	BUILTIN_CALLS = BUILTIN_CALLS,
	getCallDefs = getCallDefs,
	isBuiltin = isBuiltin,
	isStep = isStep,
	RESERVED_CALLS = RESERVED_CALLS,
	isReservedCall = isReservedCall,
	toNumber = toNumber,
}
