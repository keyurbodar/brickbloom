--!strict
-- ─────────────────────────────────────────────────────────────────────────────
-- Reactive schema marker — shared between lang-core (introspection) and
-- framework adapters (runtime binding).
-- ─────────────────────────────────────────────────────────────────────────────

local Js = require("./js")

-- WeakSet tracks reactive schemas without mutating the schema objects.
local reactiveSchemas: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

-- Mark a schema as reactive. Called by framework adapters' reactive() function.
local function markReactive(schema: any): ()
	reactiveSchemas[schema] = true
end

-- Check if a schema was marked reactive. Used for $binding<> prefix in signatures.
local function isReactiveSchema(schema: any): boolean
	if Js.typeof(schema) ~= "object" or Js.isNull(schema) then
		return false
	end
	return reactiveSchemas[schema] == true
end

-- Mark a schema prop as reactive so runtime evaluation keeps its `$binding`.
local function reactive<T>(schema: T): any
	markReactive(schema)
	return schema
end

return {
	markReactive = markReactive,
	isReactiveSchema = isReactiveSchema,
	reactive = reactive,
}
