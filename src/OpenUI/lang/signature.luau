--!strict
-- JSON Schema introspection and the one prompt signature builder for components,
-- functions and actions.

local Js = require("./js")
local Reactive = require("./reactive")

-- ─── Schema ID tagging ─────────────────────────────────────────────────────
-- WeakMap-based naming for schemas. defineComponent names component schemas
-- in prompts automatically. tagSchemaId names a shared prop type (e.g. Format)
-- in both the prompt and the library's JSON schema.

local function newWeakMap(): any
	local store: any = {}
	local methods: any = {}
	methods.get = function(a: any, b: any): any
		local key = if a == store then b else a
		return store[key]
	end
	methods.has = function(a: any, b: any): boolean
		local key = if a == store then b else a
		return store[key] ~= nil
	end
	methods.set = function(a: any, b: any, c: any): any
		if a == store then
			store[b] = c
		else
			store[a] = b
		end
		return nil
	end
	methods.delete = function(a: any, b: any): boolean
		local key = if a == store then b else a
		local existed = store[key] ~= nil
		store[key] = nil
		return existed
	end
	setmetatable(store, {
		__mode = "k",
		__index = function(_: any, key: any): any
			return methods[key]
		end,
	})
	return store
end

-- Every name a prompt signature prints: components, tagSchemaId types, `$variable`
local promptNames: any = newWeakMap()

-- Only tagSchemaId's names: the library's JSON schema puts these in $defs once and $refs them
local jsonSchemaNames: any = newWeakMap()

-- Name a shared prop type (e.g. Format). Signatures print the name, and the
-- library's JSON schema puts the type in $defs once and $refs it.
local function tagSchemaId(schema: any, id: string): ()
	promptNames[schema] = id
	jsonSchemaNames[schema] = id
end

-- Name a schema in prompt signatures only, e.g. a component's props or `$variable`.
local function tagPromptName(schema: any, id: string): ()
	promptNames[schema] = id
end

-- Action refs print as `@Name` in signatures: share?: @CopyToClipboard | @OpenUrl
local actionRefTags: any = newWeakMap()

-- actionRef("OpenUrl", data) -> `$defs.OpenUrl` = data in JSON, `@OpenUrl` in prompt signatures
local function actionRef(name: string, data: any): any
	actionRefTags[data] = name
	return data
end

-- A cloned schema keeps its prompt name: Card's clone still prints as Card, an action ref as @Name.
-- It does not keep a tagSchemaId $defs name: the clone is a different type, so its JSON is inlined.
local function copySchemaTags(from: any, to: any): ()
	local id = promptNames[from]
	if Js.truthy(id) then
		promptNames[to] = id
	end
	local action = actionRefTags[from]
	if Js.truthy(action) then
		actionRefTags[to] = action
	end
end

-- ─── Zod v3 detection ──────────────────────────────────────────────────────

local function assertV4Schema(schema: any, componentName: string): ()
	if
		schema ~= nil
		and type(schema) == "table"
		and schema ~= Js.null
		and rawget(schema, "_def") ~= nil
		and rawget(schema, "_zod") == nil
	then
		error(
			Js.Error(
				'[OpenUI] Component "'
					.. componentName
					.. '" was defined with a Zod 3 schema. '
					.. "OpenUI requires Zod 4 schemas. "
					.. 'If you\'re on zod@3.25+, import from "zod/v4" instead of "zod". '
					.. "See: https://zod.dev/v4/versioning"
			),
			0
		)
	end
end

-- ─── JSON Schema introspection ──────────────────────────────────────────────

local function getZodDef(schema: any): any
	if type(schema) == "table" and schema ~= Js.null then
		return schema
	end
	return nil
end

local function getZodType(schema: any): string?
	local def = getZodDef(schema)
	if def ~= nil and type(def.type) == "string" then
		return def.type
	end
	return nil
end

local function isOptionalWrapper(schema: any): boolean
	local def = getZodDef(schema)
	if def == nil then
		return false
	end
	if def.optional == true then
		return true
	end
	local schemaType = getZodType(schema)
	return schemaType == "optional" or schemaType == "default" or schemaType == "nullable"
end

local function unwrap(schema: any): any
	local s = schema
	local def = getZodDef(s)
	while def ~= nil and (def.type == "optional" or def.type == "default" or def.type == "nullable") do
		s = def.innerType
		def = getZodDef(s)
	end
	return s
end

local function isArrayType(schema: any): boolean
	local s = unwrap(schema)
	return getZodType(s) == "array"
end

local function getArrayInnerType(schema: any): any
	local s = unwrap(schema)
	local def = getZodDef(s)
	if def ~= nil and def.type == "array" then
		local inner = def.items
		if inner == nil then
			inner = def.element
		end
		if inner == nil then
			inner = def.innerType
		end
		return inner
	end
	return nil
end

local function getEnumValues(schema: any): any
	local s = unwrap(schema)
	local def = getZodDef(s)
	if def == nil then
		return nil
	end
	if def.type == "enum" then
		if Js.isArray(def.values) then
			return def.values
		end
		if type(def.entries) == "table" and def.entries ~= Js.null then
			return Js.keys(def.entries)
		end
		return nil
	end
	if Js.isArray(def.enum) then
		return def.enum
	end
	return nil
end

local function registryGet(reg: any, schema: any): any
	if reg == nil or Js.isNull(reg) or schema == nil then
		return nil
	end
	if type(reg) == "table" then
		local direct = reg[schema]
		if direct ~= nil then
			return direct
		end
		local getFn = reg.get
		if type(getFn) == "function" then
			local ok, meta = pcall(getFn, schema)
			if ok and meta ~= nil then
				return meta
			end
			local ok2, meta2 = pcall(function()
				return getFn(reg, schema)
			end)
			if ok2 then
				return meta2
			end
		end
	end
	return nil
end

export type SchemaRegistry = any

local function getSchemaId(schema: any, reg: any): string?
	-- Check per-library registry first
	local meta = registryGet(reg, schema)
	if type(meta) == "table" and meta ~= Js.null and Js.truthy(meta.id) then
		return meta.id
	end
	-- Fallback: WeakMap tags from defineComponent / tagSchemaId
	if type(schema) == "table" and schema ~= Js.null then
		return promptNames[schema]
	end
	return nil
end

local function getUnionOptions(schema: any): any
	local def = getZodDef(schema)
	if def == nil then
		return nil
	end
	if def.type == "union" and Js.isArray(def.options) then
		return def.options
	end
	if Js.isArray(def.anyOf) then
		return def.anyOf
	end
	if Js.isArray(def.oneOf) then
		return def.oneOf
	end
	return nil
end

local function getObjectShape(schema: any): any
	local def = getZodDef(unwrap(schema))
	if def == nil then
		return nil
	end
	if def.type ~= "object" and def.type ~= nil then
		return nil
	end
	local props = def.properties
	if props == nil then
		props = def.shape
	end
	if type(props) == "table" and props ~= Js.null then
		return props
	end
	return nil
end

local function getRequiredSet(schema: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local def = getZodDef(unwrap(schema))
	if def == nil or type(def.required) ~= "table" or def.required == Js.null then
		return set
	end
	if Js.isArray(def.required) then
		for _, name in def.required do
			if type(name) == "string" then
				set[name] = true
			end
		end
	else
		for name, value in def.required do
			if type(name) == "string" and Js.truthy(value) then
				set[name] = true
			end
		end
	end
	return set
end

local function getPropertyOrder(schema: any, properties: any): { string }
	local def = getZodDef(unwrap(schema))
	if def ~= nil then
		local order = def.order
		if order == nil then
			order = def.paramOrder
		end
		if order == nil then
			order = def.propertyOrder
		end
		if Js.isArray(order) then
			return order
		end
	end
	return Js.keys(properties)
end

-- Resolve the type annotation for a schema field.
-- Returns a human-readable type string for the schema.
-- If the schema is marked reactive(), prefixes with "$binding<...>".
local resolveTypeAnnotation: (any, any) -> string?
local resolveBaseType: (any, any) -> string?

resolveBaseType = function(inner: any, reg: any): string?
	if type(inner) == "table" and inner ~= Js.null then
		local actionRefName = actionRefTags[inner]
		if Js.truthy(actionRefName) then
			return "@" .. actionRefName
		end
	end
	local directId = getSchemaId(inner, reg)
	if Js.truthy(directId) then
		return directId
	end

	local unionOpts = getUnionOptions(inner)
	if unionOpts ~= nil then
		local names: { string } = {}
		for _, option in unionOpts do
			local resolved = resolveTypeAnnotation(option, reg)
			if Js.truthy(resolved) then
				table.insert(names, resolved :: string)
			end
		end
		if #names > 0 then
			return table.concat(names, " | ")
		end
	end

	if isArrayType(inner) then
		local arrayInner = getArrayInnerType(inner)
		if arrayInner == nil then
			return nil
		end
		local innerType = resolveTypeAnnotation(arrayInner, reg)
		if type(innerType) == "string" and innerType ~= "" then
			local isUnion = getUnionOptions(unwrap(arrayInner)) ~= nil
			if isUnion then
				return "(" .. innerType .. ")[]"
			end
			return innerType .. "[]"
		end
		return nil
	end

	local enumVals = getEnumValues(inner)
	if enumVals ~= nil then
		local parts: { string } = {}
		for _, value in enumVals do
			table.insert(parts, '"' .. Js.String(value) .. '"')
		end
		return table.concat(parts, " | ")
	end

	local def = getZodDef(inner)
	if def ~= nil then
		local hasLiteral = false
		local literalValue: any = nil
		if def.const ~= nil then
			hasLiteral = true
			literalValue = def.const
		elseif Js.isArray(def.values) and #def.values == 1 then
			hasLiteral = true
			literalValue = def.values[1]
		end
		if hasLiteral then
			if type(literalValue) == "string" then
				return '"' .. literalValue .. '"'
			end
			return Js.String(literalValue)
		end
	end

	local zodType = getZodType(inner)
	if zodType == "string" then
		return "string"
	elseif zodType == "number" then
		return "number"
	elseif zodType == "boolean" then
		return "boolean"
	elseif zodType == "any" then
		return "any"
	end

	if zodType == "record" then
		local keyType = "string"
		if def ~= nil and def.keyType ~= nil then
			keyType = resolveTypeAnnotation(def.keyType, reg) or "string"
		end
		local valueType = "any"
		if def ~= nil and def.valueType ~= nil then
			valueType = resolveTypeAnnotation(def.valueType, reg) or "any"
		elseif def ~= nil and def.additionalProperties ~= nil then
			valueType = resolveTypeAnnotation(def.additionalProperties, reg) or "any"
		end
		return "Record<" .. keyType .. ", " .. valueType .. ">"
	end

	if
		zodType == "object"
		and def ~= nil
		and def.additionalProperties ~= nil
		and getObjectShape(inner) == nil
	then
		local keyType = "string"
		if def.keyType ~= nil then
			keyType = resolveTypeAnnotation(def.keyType, reg) or "string"
		end
		local valueType = "any"
		if def.valueType ~= nil then
			valueType = resolveTypeAnnotation(def.valueType, reg) or "any"
		elseif def.additionalProperties ~= nil then
			valueType = resolveTypeAnnotation(def.additionalProperties, reg) or "any"
		end
		return "Record<" .. keyType .. ", " .. valueType .. ">"
	end

	local shape = getObjectShape(inner)
	if shape ~= nil then
		local required = getRequiredSet(inner)
		local order = getPropertyOrder(inner, shape)
		local fields: { string } = {}
		for _, name in order do
			local fieldSchema = shape[name]
			if fieldSchema ~= nil then
				local opt = ""
				if
					not required[name]
					or isOptionalWrapper(fieldSchema)
					or (
						type(fieldSchema) == "table"
						and fieldSchema ~= Js.null
						and fieldSchema.optional == true
					)
				then
					opt = "?"
				end
				local fieldType = resolveTypeAnnotation(fieldSchema, reg)
				if type(fieldType) == "string" and fieldType ~= "" then
					table.insert(fields, name .. opt .. ": " .. fieldType)
				else
					table.insert(fields, name .. opt)
				end
			end
		end
		return "{" .. table.concat(fields, ", ") .. "}"
	end

	-- Fallback for unrecognized schema types (tuples, dates, etc.)
	-- "any" is safer than undefined — the LLM sees `param: any` instead of bare `param`
	return "any"
end

resolveTypeAnnotation = function(schema: any, reg: any): string?
	local isReactive = Reactive.isReactiveSchema(schema)
	local inner = unwrap(schema)

	local baseType = resolveBaseType(inner, reg)
	if type(baseType) ~= "string" or baseType == "" then
		return nil
	end
	if isReactive then
		return "$binding<" .. baseType .. ">"
	end
	return baseType
end

-- ─── Field analysis & signature generation ──────────────────────────────────

type FieldInfo = {
	name: string,
	isOptional: boolean,
	isArray: boolean,
	typeAnnotation: string?,
}

local function analyzeFields(params: any, reg: any): { FieldInfo }
	local fields: { FieldInfo } = {}
	if params == nil or Js.isNull(params) then
		return fields
	end
	local shape = getObjectShape(params)
	if shape == nil then
		return fields
	end
	local required = getRequiredSet(params)
	local order = getPropertyOrder(params, shape)
	local seen: { [string]: boolean } = {}
	for _, name in order do
		if not seen[name] and shape[name] ~= nil then
			seen[name] = true
			local schema = shape[name]
			local isOptional = not required[name]
				or isOptionalWrapper(schema)
				or (type(schema) == "table" and schema ~= Js.null and schema.optional == true)
			local typeAnnotation = resolveTypeAnnotation(schema, reg)
			local field: any = {
				name = name,
				isOptional = isOptional,
				isArray = isArrayType(schema),
			}
			if typeAnnotation ~= nil then
				field.typeAnnotation = typeAnnotation
			end
			table.insert(fields, field)
		end
	end
	return fields
end

local function buildSignature(componentName: string, fields: { any }): string
	local params: { string } = {}
	for _, f in fields do
		if Js.truthy(f.typeAnnotation) then
			if f.isOptional then
				table.insert(params, f.name .. "?: " .. f.typeAnnotation)
			else
				table.insert(params, f.name .. ": " .. f.typeAnnotation)
			end
		elseif f.isArray then
			if f.isOptional then
				table.insert(params, "[" .. f.name .. "]?")
			else
				table.insert(params, "[" .. f.name .. "]")
			end
		else
			if f.isOptional then
				table.insert(params, f.name .. "?")
			else
				table.insert(params, f.name)
			end
		end
	end
	return componentName .. "(" .. table.concat(params, ", ") .. ")"
end

-- Prompt signature of a component, function or action: `Name(a: T, b?: U)`,
-- plus ` → R` when it declares a return type. Key order is the positional order.
local function schemaSignature(name: string, params: any, returns: any?, reg: any?): string
	local signature = buildSignature(name, analyzeFields(params, reg))
	local returnType: string? = nil
	if Js.truthy(returns) then
		returnType = resolveTypeAnnotation(returns, reg)
	end
	if type(returnType) == "string" and returnType ~= "" then
		return signature .. " → " .. returnType
	end
	return signature
end

return {
	jsonSchemaNames = jsonSchemaNames,
	tagSchemaId = tagSchemaId,
	tagPromptName = tagPromptName,
	actionRef = actionRef,
	copySchemaTags = copySchemaTags,
	assertV4Schema = assertV4Schema,
	getZodDef = getZodDef,
	unwrap = unwrap,
	getUnionOptions = getUnionOptions,
	buildSignature = buildSignature,
	schemaSignature = schemaSignature,
}
