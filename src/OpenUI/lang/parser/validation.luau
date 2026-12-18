--!strict
-- Schema & value validation — port of parser/validation.ts.

local Js = require("../js")
local Json = require("../json")
local Ast = require("./ast")
local Types = require("./types")

local isASTNode = Ast.isASTNode
local isElementNode = Types.isElementNode

-- ─────────────────────────────────────────────────────────────────────────────
-- Schema & value introspection
-- ─────────────────────────────────────────────────────────────────────────────

-- `typeof` results a scalar/enum leaf can be checked against.
local SCALAR_TYPEOFS: { [string]: boolean } = {
	string = true,
	number = true,
	boolean = true,
}

local NO_PROPS: { [string]: any } = {}
local NO_REQUIRED: { string } = Js.array({}) :: any

local function jsType(value: any): string
	if Js.isArray(value) then
		return "array"
	end
	return Js.typeof(value)
end

-- JSON.stringify(v)
local function stringify(value: any): string?
	local text = Json.encode(value)
	return text
end

local function hasKey(t: { [string]: any }, key: string): boolean
	return t[key] ~= nil
end

-- `{ $ref: "#/$defs/Name" }` → `"Name"`.
local function refName(s: { [string]: any }): string?
	if Js.typeof(s["$ref"]) == "string" then
		return string.match(s["$ref"], "([^/]*)$")
	end
	return nil
end

-- Composite shapes can't be reliably matched to a single plain value.
local function isCompositeSchema(s: { [string]: any }): boolean
	return hasKey(s, "$ref") or hasKey(s, "anyOf") or hasKey(s, "oneOf") or hasKey(s, "allOf")
end

-- Scalar type/enum info extracted from a JSON Schema leaf, for describeTypeMismatch.
type ScalarTypeInfo = {
	-- Scalar leaf type, when the property is a plain string/number/boolean.
	expectedType: string?,
	-- Allowed literal values from `enum`/`const`.
	enumValues: { any }?,
}

-- Extract the scalar leaf type/enum from an already-narrowed JSON Schema object.
local function getScalarTypeInfo(s: { [string]: any }): ScalarTypeInfo
	if Js.isArray(s["enum"]) then
		return { enumValues = s["enum"] }
	end
	if hasKey(s, "const") then
		return { enumValues = Js.array({ s["const"] }) }
	end
	local t = s["type"]
	if t == "string" then
		return { expectedType = "string" }
	elseif t == "number" or t == "integer" then
		return { expectedType = "number" }
	elseif t == "boolean" then
		return { expectedType = "boolean" }
	end
	return {}
end

-- Read a JSON Schema fragment's `default`, if it carries one.
local function getSchemaDefaultValue(property: any): any
	if not Js.truthy(property) or Js.typeof(property) ~= "object" or Js.isArray(property) then
		return nil
	end
	return property.default
end

-- Returns the expected type for a param from its schema properties
local function getTypeFromSchema(property: any): string?
	if not Js.truthy(property) or Js.typeof(property) ~= "object" or Js.isArray(property) then
		return nil
	end
	local p = property
	-- $refs and compound types aren't validator-checkable but still make useful hints.
	local ref = refName(p)
	if ref and Js.truthy(ref) then
		return ref
	end
	-- Scalar/enum leaves: share the validator's schema-leaf interpretation so
	-- signatures and type-mismatch messages never disagree.
	local leaf = getScalarTypeInfo(p)
	if leaf.enumValues ~= nil then
		local parts = {}
		for _, v in leaf.enumValues do
			table.insert(parts, stringify(v) :: string)
		end
		return table.concat(parts, "|")
	end
	if leaf.expectedType ~= nil then
		return leaf.expectedType
	end
	return if Js.typeof(p.type) == "string" then p.type else nil
end

-- Build a typed signature like `Header(title*: string, variant: "a"|"b")` from
-- compiled params — * marks required. Positional order is preserved so an LLM
-- can fix swapped args.
local function buildParamsSignature(component: string, params: { any }): string
	local rendered = {}
	for _, p in params do
		local t = getTypeFromSchema(p.schema)
		local marked = if Js.truthy(p.required) then p.name .. "*" else p.name
		local renderedParam = if t ~= nil and Js.truthy(t) then marked .. ": " .. t else marked
		table.insert(rendered, renderedParam)
	end
	return component .. "(" .. table.concat(rendered, ", ") .. ")"
end

local function includesSameValueZero(list: { any }, value: any): boolean
	for _, v in list do
		if type(v) == "number" and type(value) == "number" and v ~= v and value ~= value then
			return true
		end
		if v == value then
			return true
		end
	end
	return false
end

-- Checks a param's returned value against its expected value
local function checkTypeMismatch(value: any, info: ScalarTypeInfo): { expected: string, actual: string }?
	local actual = Js.typeof(value)
	if info.enumValues ~= nil then
		if not SCALAR_TYPEOFS[actual] then
			return nil
		end
		if includesSameValueZero(info.enumValues, value) then
			return nil
		end
		local parts = {}
		for _, v in info.enumValues do
			table.insert(parts, stringify(v) :: string)
		end
		return {
			expected = "one of [" .. table.concat(parts, ", ") .. "]",
			actual = stringify(value) :: string,
		}
	end
	if info.expectedType ~= nil and info.expectedType ~= actual then
		return { expected = info.expectedType, actual = jsType(value) }
	end
	return nil
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Errors
-- ─────────────────────────────────────────────────────────────────────────────

-- A structured validation issue. Every error of a kind reads identically
-- because its message template lives in validationMessage — call sites only
-- supply the varying parts.
export type ValidationIssue = { [string]: any }

local function validationMessage(component: string, path: string, issue: ValidationIssue): string
	local code = issue.code
	if code == "type-mismatch" then
		return 'field "'
			.. path
			.. '" expects '
			.. Js.String(issue.expected)
			.. " but got "
			.. Js.String(issue.actual)
	elseif code == "missing-required" then
		return 'missing required field "'
			.. path
			.. '"'
			.. (if Js.truthy(issue.signature) then " — signature: " .. Js.String(issue.signature) else "")
	elseif code == "null-required" then
		return 'required field "'
			.. path
			.. '" cannot be null'
			.. (if Js.truthy(issue.signature) then " — signature: " .. Js.String(issue.signature) else "")
	elseif code == "unknown-component" then
		local avail = issue.available
		local suffix = if avail ~= nil and #avail > 0
			then ". Available components: " .. table.concat(avail, ", ")
			else ""
		return 'Unknown component "' .. component .. '" — not found in catalog or builtins' .. suffix
	elseif code == "inline-reserved" then
		return component .. "() must be declared as a top-level statement, not used inline as a value"
	elseif code == "excess-args" then
		return component
			.. " takes "
			.. Js.String(issue.declared)
			.. " arg(s), got "
			.. Js.String(issue.got)
			.. " ("
			.. Js.String(issue.got - issue.declared)
			.. " excess dropped)"
	elseif code == "unknown-function" then
		return 'Unknown function "@'
			.. component
			.. '": not a built-in or action step. The call evaluates to null'
	elseif code == "query-cycle" then
		return "Queries "
			.. table.concat(issue.cycle, ", ")
			.. " read each other's results, so none of them can run first. They do not run"
	elseif code == "no-root" then
		local reason = issue.reason
		if reason == "not-component" then
			return "root does not evaluate to a component"
		end
		if reason == "fallback" then
			return "No root statement. Rendering the first statement that calls the root component "
				.. component
		end
		return if Js.truthy(component)
			then "No root statement, and no statement calls the root component " .. component
			else "No root statement"
	end
	return ""
end

-- Append a validation error, deriving its message from the structured issue.
local function pushValidationIssue(ctx: any, component: string, path: string, issue: ValidationIssue)
	local err = Js.object({})
	Js.set(err, "code", issue.code)
	Js.set(err, "component", component)
	Js.set(err, "path", path)
	Js.set(err, "message", validationMessage(component, path, issue))
	if ctx.currentStatementId ~= nil then
		Js.set(err, "statementId", ctx.currentStatementId)
	end
	if issue.code == "no-root" and issue.reason == "fallback" then
		Js.set(err, "severity", "warning")
	end
	table.insert(ctx.errors, err)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Invalid-value resolution — the edge rule
-- ─────────────────────────────────────────────────────────────────────────────

-- "x" against {type: "number"} -> INVALID, after reporting the type-mismatch
local INVALID = setmetatable({}, {
	__tostring = function()
		return "INVALID"
	end,
	__name = "INVALID",
})

-- invalid value: default 5 -> 5; no default -> INVALID if required, else undefined (omit)
local function resolveInvalidValue(required: boolean, defaultValue: any): any
	if defaultValue ~= nil then
		return defaultValue
	end
	return if Js.truthy(required) then INVALID else nil
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Validators — one per schema shape, dispatched by validateSchemaValue
-- ─────────────────────────────────────────────────────────────────────────────

local MISSING_REF = setmetatable({}, { __name = "missingRef" })

local validateSchemaValue: (value: any, schema: any, component: string, path: string, ctx: any) -> any

-- Streaming optimization: a table value that validated unchanged with no issues against the
-- same schema/catalog/partial flag validates the same way again. Weak keys keep this bounded
-- to values still referenced by the parser's materialization cache.
local validTableCache: any = setmetatable({}, { __mode = "k" })

local function cacheKeyGet(value: any, schema: any, ctx: any): boolean
	local bySchema = validTableCache[value]
	if bySchema == nil then
		return false
	end
	local byCat = bySchema[schema]
	if byCat == nil then
		return false
	end
	local byPartial = byCat[if ctx.cat == nil then false else ctx.cat]
	if byPartial == nil then
		return false
	end
	return byPartial[if ctx.partial then "1" else "0"] == true
end

local function cacheKeySet(value: any, schema: any, ctx: any)
	local bySchema: any = validTableCache[value]
	if bySchema == nil then
		bySchema = {}
		validTableCache[value] = bySchema
	end
	local byCat: any = bySchema[schema]
	if byCat == nil then
		byCat = {}
		bySchema[schema] = byCat
	end
	local catKey = if ctx.cat == nil then false else ctx.cat
	local byPartial: any = byCat[catKey]
	if byPartial == nil then
		byPartial = {}
		byCat[catKey] = byPartial
	end
	byPartial[if ctx.partial then "1" else "0"] = true
end

-- Position check for a component element in a data slot: slots that admit
-- components ($ref / anyOf / oneOf members) are left unchecked, a slot
-- declaring a plain-data shape can never be satisfied by a component, and
-- unconstrained slots stay conservative.
local function validateElementPosition(
	element: any,
	s: { [string]: any },
	component: string,
	path: string,
	ctx: any
): boolean
	if isCompositeSchema(s) then
		return false
	end
	if Js.typeof(s["type"]) == "string" or Js.isArray(s["enum"]) or hasKey(s, "const") then
		pushValidationIssue(ctx, component, path, {
			code = "type-mismatch",
			expected = if Js.typeof(s["type"]) == "string" then s["type"] else "a literal value",
			actual = 'component "' .. element.typeName .. '"',
		})
		return true
	end
	return false
end

-- The `$ref` names a slot allows: one for `$ref`, several for anyOf/oneOf.
local function slotRefNames(s: { [string]: any }): { any }
	local options = Js.coalesce(s["anyOf"], Js.coalesce(s["oneOf"], Js.array({ s })))
	local names = Js.array({})
	for _, option in options do
		local n = refName(option)
		table.insert(names, if n ~= nil then n else MISSING_REF)
	end
	return names
end

-- True when every option of the slot is a `$ref` to a component.
local function isOnlyComponentSlot(s: { [string]: any }, ctx: any): boolean
	local names = slotRefNames(s)
	if #names == 0 then
		return false
	end
	local cat = ctx.cat
	if cat == nil then
		return false
	end
	for _, n in names do
		if n == MISSING_REF then
			return false
		end
		local has
		if type(cat.get) == "function" then
			has = cat:get(n) ~= nil
		else
			has = cat[n] ~= nil
		end
		if not has then
			return false
		end
	end
	return true
end

-- Validate an object-shaped slot: container type, required keys (absent/null
-- ones fill silently from their schema default), then each declared property
-- recursively, resolving invalid children via the edge rule. Copies the object
-- only when a key changes.
local function validateObjectValue(
	value: any,
	s: { [string]: any },
	component: string,
	path: string,
	ctx: any
): any
	if Js.typeof(value) ~= "object" or Js.isArray(value) then
		pushValidationIssue(ctx, component, path, {
			code = "type-mismatch",
			expected = "object",
			actual = jsType(value),
		})
		return INVALID
	end
	local obj = value
	local out: any = nil
	local props = if Js.truthy(s["properties"]) and Js.typeof(s["properties"]) == "object"
		then s["properties"]
		else NO_PROPS
	local required = if Js.isArray(s["required"]) then s["required"] else NO_REQUIRED
	local invalid = false
	-- Structural checks are streaming-sensitive — only run on complete input.
	if not ctx.partial then
		for _, key in required do
			local present = obj[key] ~= nil
			if not present or Js.isNullish(obj[key]) then
				local fallback = getSchemaDefaultValue(props[key])
				if fallback ~= nil then
					if out == nil then
						out = Js.clone(obj)
					end
					Js.set(out, key, fallback)
					continue
				end
				pushValidationIssue(ctx, component, path .. "/" .. key, {
					code = if present then "null-required" else "missing-required",
				})
				invalid = true
			end
		end
	end
	if next(props) ~= nil then
		for _, key in Js.keys(props) do
			if obj[key] == nil then
				continue
			end
			local sub = props[key]
			local nextValue = validateSchemaValue(obj[key], sub, component, path .. "/" .. key, ctx)
			if nextValue == INVALID then
				nextValue =
					resolveInvalidValue(includesSameValueZero(required, key), getSchemaDefaultValue(sub))
				if nextValue == INVALID then
					invalid = true
					continue
				end
			end
			if nextValue == obj[key] then
				continue
			end
			if out == nil then
				out = Js.clone(obj)
			end
			if nextValue == nil then
				out[key] = nil
			else
				Js.set(out, key, nextValue)
			end
		end
	end
	if invalid then
		return INVALID
	end
	return if out ~= nil then out else obj
end

-- Validate an array slot. Invalid items are pruned; error paths keep the
-- original indices. Copies the array only when an item changes.
local function validateArrayValue(
	value: any,
	s: { [string]: any },
	component: string,
	path: string,
	ctx: any
): any
	if not Js.isArray(value) then
		pushValidationIssue(ctx, component, path, {
			code = "type-mismatch",
			expected = "array",
			actual = jsType(value),
		})
		return INVALID
	end
	local items = s["items"]
	if not Js.truthy(items) or Js.typeof(items) ~= "object" or Js.isArray(items) then
		return value
	end
	local out: any = nil
	for i = 0, #value - 1 do
		local idx = i + 1
		local item = value[idx]
		local nextValue
		if
			type(item) == "table"
			and not isElementNode(item)
			and type(items) == "table"
			and cacheKeyGet(item, items, ctx)
		then
			nextValue = item
		else
			nextValue = validateSchemaValue(item, items, component, path .. "/" .. tostring(i), ctx)
		end
		if nextValue ~= value[idx] and out == nil then
			local copy = Js.array({})
			for k = 1, idx - 1 do
				table.insert(copy, value[k])
			end
			out = copy
		end
		if out ~= nil and nextValue ~= INVALID then
			table.insert(out, nextValue)
		end
	end
	return if out ~= nil then out else value
end

-- Validate a scalar/enum leaf. Enum membership defers while streaming — a
-- partial literal may still complete toward a valid member; scalar type
-- checks stay on (a wrong type won't become right with more input).
local function validateLeafValue(
	value: any,
	s: { [string]: any },
	component: string,
	path: string,
	ctx: any
): boolean
	local leaf = getScalarTypeInfo(s)
	if leaf.expectedType == nil and leaf.enumValues == nil then
		return false
	end
	if leaf.enumValues ~= nil and ctx.partial then
		return false
	end
	local mismatch = checkTypeMismatch(value, leaf)
	if mismatch ~= nil then
		pushValidationIssue(ctx, component, path, {
			code = "type-mismatch",
			expected = mismatch.expected,
			actual = mismatch.actual,
		})
		return true
	end
	return false
end

-- Recursively validate a materialized value against a JSON Schema fragment.
-- Dispatches on the schema shape: objects and arrays descend recursively
-- (reporting nested errors with JSON-pointer paths), leaf scalars check
-- type/enum, and component elements get a position check only (their own args
-- validate separately).
--
-- Every violation is reported, then the same rule (resolveInvalidValue)
-- applies at each recursion edge: schema default → substitute; REQUIRED edge →
-- parent invalid, caller repeats one level up; OPTIONAL edge → prune. ARRAY
-- ITEMS are always pruned. Absent/null required keys fill silently from their
-- schema default; reported violations keep their error even when a default steps in.
--
-- Never mutates: returns the value itself when nothing changes, a cleaned copy
-- when something does, or INVALID.
function validateSchemaValue(value: any, schema: any, component: string, path: string, ctx: any): any
	if not Js.truthy(schema) or Js.typeof(schema) ~= "object" or Js.isArray(schema) then
		return value
	end
	local s = schema
	-- Absence is handled by required checks on the parent; skip null/undefined.
	if Js.isNullish(value) then
		return value
	end
	-- Dynamic runtime expressions ($var, builtins) resolve later — don't flag.
	if isASTNode(value) then
		return value
	end
	-- Child components: only their position is checked here.
	if isElementNode(value) then
		return if validateElementPosition(value, s, component, path, ctx) then INVALID else value
	end
	if isCompositeSchema(s) then
		-- Data (an object, array, string, number or boolean) in a component-only slot is invalid.
		if not isOnlyComponentSlot(s, ctx) then
			return value
		end
		local refParts = {}
		for _, n in slotRefNames(s) do
			table.insert(refParts, if n == MISSING_REF then "" else n)
		end
		local actual = if Js.isArray(value)
			then "array"
			elseif Js.typeof(value) == "object" then "plain object"
			else Js.typeof(value)
		pushValidationIssue(ctx, component, path, {
			code = "type-mismatch",
			expected = table.concat(refParts, " | "),
			actual = actual,
		})
		return INVALID
	end

	-- Deviation from lang-core (streaming optimization): memoize successful,
	-- unchanged validations of table values across calls.
	local cacheable = type(value) == "table" and not isElementNode(value) and type(schema) == "table"
	if cacheable and cacheKeyGet(value, schema, ctx) then
		return value
	end
	local errorsBefore = #ctx.errors
	local schemaType = s["type"]
	local result
	if schemaType == "object" then
		result = validateObjectValue(value, s, component, path, ctx)
	elseif schemaType == "array" then
		result = validateArrayValue(value, s, component, path, ctx)
	else
		result = if validateLeafValue(value, s, component, path, ctx) then INVALID else value
	end
	if cacheable and result == value and #ctx.errors == errorsBefore then
		cacheKeySet(value, schema, ctx)
	end
	return result
end

return {
	getScalarTypeInfo = getScalarTypeInfo,
	getSchemaDefaultValue = getSchemaDefaultValue,
	getTypeFromSchema = getTypeFromSchema,
	buildParamsSignature = buildParamsSignature,
	pushValidationIssue = pushValidationIssue,
	INVALID = INVALID,
	resolveInvalidValue = resolveInvalidValue,
	validateSchemaValue = validateSchemaValue,
}
