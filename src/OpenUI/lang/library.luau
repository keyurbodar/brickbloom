--!strict
-- Component library definitions and serialization for the lang-core port.
-- Mirrors library.ts without zod: prop schemas are plain JSON Schema tables.

local Js = require("./js")
local Signature = require("./signature")
local Reactive = require("./reactive")
local Builtins = require("./parser/builtins")

local Library = {}

local function props(list: { any }?): any
	local shape: { [string]: any } = {}
	local order: { any } = Js.array({})
	local required: { any } = Js.array({})
	local entries = list or {}
	for _, item in entries do
		local key = item[1]
		if key == nil then
			key = item.name
		end
		local schema = item[2]
		if schema == nil then
			schema = item.schema
		end
		if key ~= nil and schema ~= nil then
			if item.description ~= nil then
				Js.set(schema, "description", item.description)
			end
			shape[key] = schema
			table.insert(order, key)
			if Js.truthy(item.required) then
				table.insert(required, key)
			end
			if Js.truthy(item.reactive) then
				Reactive.markReactive(schema)
			end
			if item.signature ~= nil then
				Signature.tagPromptName(schema, item.signature)
			elseif
				type(schema) == "table"
				and schema ~= Js.null
				and schema.type == "object"
				and schema.properties == nil
				and schema.additionalProperties == nil
			then
				Signature.tagPromptName(schema, "{}")
			end
		end
	end
	return {
		shape = Js.ordered(shape, order),
		order = order,
		required = required,
	}
end

local function normalizeProps(params: any, name: string): any
	if params == nil then
		error(Js.Error(string.format('[OpenUI] "%s" params must be a z.object().', name)), 0)
	end
	if Js.isArray(params) then
		return props(params)
	end
	if type(params) ~= "table" or params == Js.null then
		error(Js.Error(string.format('[OpenUI] "%s" params must be a z.object().', name)), 0)
	end
	if params.shape ~= nil then
		return params
	end
	if params.type == "object" and type(params.properties) == "table" then
		return {
			shape = params.properties,
			order = params.order or Js.keys(params.properties),
			required = params.required or Js.array({}),
		}
	end
	error(Js.Error(string.format('[OpenUI] "%s" params must be a z.object().', name)), 0)
end

local function defineComponent(config: any): any
	local propsSchema = config.props
	if Js.isArray(propsSchema) then
		propsSchema = props(propsSchema)
	end
	if propsSchema == nil or type(propsSchema) ~= "table" or propsSchema == Js.null then
		error(Js.Error(string.format('[OpenUI] "%s" props must be an object schema.', config.name)), 0)
	end
	Signature.tagPromptName(propsSchema, config.name)
	local ref = Js.object({ ["$ref"] = "#/$defs/" .. config.name })
	Signature.tagPromptName(ref, config.name)
	local result = Js.clone(config)
	result.props = propsSchema
	Js.set(result, "ref", ref)
	return result
end

local function defineFunction(config: any): any
	local paramsSchema = normalizeProps(config.params, config.name)
	if Js.truthy(config.returns) then
		Signature.assertV4Schema(config.returns, config.name)
	end
	local result = Js.clone(config)
	result.params = paramsSchema
	return result
end

local function defineAction(config: any): any
	local paramsSchema = normalizeProps(config.params, config.name)
	local ref = Js.object({ ["$ref"] = "#/$defs/" .. config.name })
	Signature.actionRef(config.name, ref)
	local result = Js.clone(config)
	result.params = paramsSchema
	Js.set(result, "ref", ref)
	return result
end

local function toList(value: any): { any }
	if value == nil or value == Js.null then
		return {}
	end
	if Js.isArray(value) then
		return value
	end
	if type(value) ~= "table" then
		return {}
	end
	local out: { any } = {}
	local keys = Js.keys(value)
	if #keys == 0 then
		return out
	end
	local numeric = true
	for _, k in keys do
		if tonumber(k) == nil then
			numeric = false
			break
		end
	end
	if numeric then
		table.sort(keys, function(a: string, b: string): boolean
			return (tonumber(a) :: number) < (tonumber(b) :: number)
		end)
		for _, k in keys do
			table.insert(out, value[k])
		end
		return out
	end
	for _, k in keys do
		table.insert(out, value[k])
	end
	return out
end

local function refSchema(name: string): any
	return Js.object({ ["$ref"] = "#/$defs/" .. name })
end

local function orderedSchema(fields: { any }, keys: { string }): any
	local t: any = {}
	for _, field in fields do
		t[field[1]] = field[2]
	end
	return Js.ordered(t, keys)
end

-- Built-in action $defs (ACTION_DEFS in TS). Written directly as JSON Schema so the
-- serialized library matches zod's output.
local function builtinActionDefs(): { [string]: any }
	local openUrl = orderedSchema({
		{ "type", "object" },
		{
			"properties",
			orderedSchema({
				{
					"type",
					orderedSchema({ { "type", "string" }, { "const", "open_url" } }, { "type", "const" }),
				},
				{ "url", orderedSchema({ { "type", "string" } }, { "type" }) },
			}, { "type", "url" }),
		},
		{ "required", Js.array({ "type", "url" }) },
	}, { "type", "properties", "required" })

	local toAssistant = orderedSchema({
		{ "type", "object" },
		{
			"properties",
			orderedSchema({
				{
					"type",
					orderedSchema(
						{ { "type", "string" }, { "const", "continue_conversation" } },
						{ "type", "const" }
					),
				},
				{ "context", orderedSchema({ { "type", "string" } }, { "type" }) },
			}, { "type", "context" }),
		},
		{ "required", Js.array({ "type" }) },
	}, { "type", "properties", "required" })

	local generic = orderedSchema({
		{ "type", "object" },
		{
			"properties",
			orderedSchema({
				{ "type", orderedSchema({ { "type", "string" } }, { "type" }) },
				{ "params", orderedSchema({ { "type", "object" } }, { "type" }) },
			}, { "type", "params" }),
		},
		{ "required", Js.array({ "type" }) },
	}, { "type", "properties", "required" })

	local actionExpression = orderedSchema({
		{ "anyOf", Js.array({ openUrl, toAssistant, generic }) },
	}, { "anyOf" })

	return {
		ActionExpression = actionExpression,
		OpenUrl = openUrl,
		ToAssistant = toAssistant,
	}
end

local BUILTIN_ACTION_ORDER = { "ActionExpression", "OpenUrl", "ToAssistant" }
local function prepareSchema(schema: any, actionNames: { [string]: boolean })
	if type(schema) ~= "table" or schema == Js.null then
		return
	end
	if Js.isArray(schema) then
		for _, item in schema do
			prepareSchema(item, actionNames)
		end
		return
	end
	local ref = schema["$ref"]
	if type(ref) == "string" then
		local name = string.match(ref, "([^/]+)$")
		if name ~= nil then
			if actionNames[name] then
				Signature.actionRef(name, schema)
			else
				Signature.tagPromptName(schema, name)
			end
		end
		return
	end
	for _, key in Js.keys(schema) do
		local value = schema[key]
		if type(value) == "table" and value ~= Js.null then
			prepareSchema(value, actionNames)
		end
	end
end

local function createLibrary(input: any): any
	local componentsList = toList(input.components)
	local functionsList = toList(input.functions)
	local actionsList = toList(input.actions)

	local componentsRecord = Js.object({})
	local componentOrder: { string } = Js.array({}) :: any
	local reg: any = {}
	for _, comp in componentsList do
		Js.set(componentsRecord, comp.name, comp)
		table.insert(componentOrder, comp.name)
		reg[comp.props] = { id = comp.name }
		if comp.ref ~= nil then
			reg[comp.ref] = { id = comp.name }
		end
	end

	if Js.truthy(input.root) and componentsRecord[input.root] == nil then
		local available = table.concat(table.clone(componentOrder), ", ")
		error(
			Js.Error(
				string.format(
					'[createLibrary] Root component "%s" was not found in components. Available components: %s',
					input.root,
					available
				)
			),
			0
		)
	end

	local names: { [string]: boolean } = {}
	for _, name in componentOrder do
		names[name] = true
	end
	local function claim(kind: string, name: string)
		if Builtins.isBuiltin(name) or Builtins.isReservedCall(name) or names[name] then
			error(
				Js.Error(
					string.format(
						'[createLibrary] %s "%s" collides with a built-in, component, function, or action of the same name. Rename it.',
						kind,
						name
					)
				),
				0
			)
		end
		names[name] = true
	end

	local functionsRecord = Js.object({})
	local functionOrder: { string } = Js.array({}) :: any
	for _, fn in functionsList do
		claim("Function", fn.name)
		Js.set(functionsRecord, fn.name, fn)
		table.insert(functionOrder, fn.name)
	end

	local actionsRecord = Js.object({})
	local actionOrder: { string } = Js.array({}) :: any
	for _, action in actionsList do
		claim("Action", action.name)
		Js.set(actionsRecord, action.name, action)
		table.insert(actionOrder, action.name)
		if action.ref ~= nil then
			reg[action.ref] = { id = action.name }
		end
	end

	local actionNames: { [string]: boolean } = {
		OpenUrl = true,
		ToAssistant = true,
	}
	for _, name in actionOrder do
		actionNames[name] = true
	end

	-- Tag component refs and action refs in prop schemas so signatures resolve them.
	for _, name in componentOrder do
		local comp = componentsRecord[name]
		local shape = if comp.props ~= nil then comp.props.shape else nil
		if type(shape) == "table" and shape ~= Js.null then
			for _, key in Js.keys(shape) do
				prepareSchema(shape[key], actionNames)
			end
		end
	end

	local builtins = builtinActionDefs()

	local function buildComponentSpecs(): any
		local specs = Js.object({})
		for _, name in componentOrder do
			local def = componentsRecord[name]
			local spec: any = {}
			local keys: { string } = {}
			spec.signature = Signature.schemaSignature(name, def.props, nil, reg)
			table.insert(keys, "signature")
			if def.description ~= nil then
				spec.description = def.description
				table.insert(keys, "description")
			end
			Js.set(specs, name, Js.ordered(spec, keys))
		end
		return specs
	end

	local function buildCallSpecs(calls: any, callOrder: { string }): any
		if #callOrder == 0 then
			return nil
		end
		local specs = Js.object({})
		for _, name in callOrder do
			local def = calls[name]
			local returns = if def.returns ~= nil then def.returns else nil
			local spec: any = {}
			local keys: { string } = {}
			spec.signature = Signature.schemaSignature(name, def.params, returns, reg)
			table.insert(keys, "signature")
			if def.description ~= nil then
				spec.description = def.description
				table.insert(keys, "description")
			end
			Js.set(specs, name, Js.ordered(spec, keys))
		end
		return specs
	end

	local function propsRawSchema(propsSchema: any): any
		local shape = if propsSchema ~= nil and type(propsSchema) == "table" then propsSchema.shape else nil
		local order = if propsSchema ~= nil and type(propsSchema) == "table" then propsSchema.order else nil
		if shape == nil or type(shape) ~= "table" or shape == Js.null then
			shape = {}
		end
		local propertyMap = Js.object({})
		local propertyKeys: { string } = {}
		local seen: { [string]: boolean } = {}
		if type(order) == "table" and order ~= Js.null and #order > 0 then
			for _, key in order do
				if not seen[key] and shape[key] ~= nil then
					seen[key] = true
					propertyMap[key] = shape[key]
					table.insert(propertyKeys, key)
				end
			end
		end
		for _, key in Js.keys(shape) do
			if not seen[key] and shape[key] ~= nil then
				seen[key] = true
				propertyMap[key] = shape[key]
				table.insert(propertyKeys, key)
			end
		end
		local properties = Js.ordered(propertyMap, propertyKeys)

		local requiredRaw = if propsSchema ~= nil and type(propsSchema) == "table"
			then propsSchema.required
			else nil
		local required = Js.array({})
		if type(requiredRaw) == "table" and requiredRaw ~= Js.null then
			if Js.isArray(requiredRaw) or #requiredRaw > 0 then
				for _, key in requiredRaw do
					table.insert(required, key)
				end
			else
				for _, key in Js.keys(requiredRaw) do
					if Js.truthy(requiredRaw[key]) then
						table.insert(required, key)
					end
				end
			end
		end
		local out: any = { type = "object", properties = properties }
		local keys: { string } = { "type", "properties" }
		if #required > 0 then
			out.required = required
			table.insert(keys, "required")
		end
		return Js.ordered(out, keys)
	end

	local function actionDataSchema(action: any): any
		local typeSchema = orderedSchema({
			{ "type", "string" },
			{ "const", action.name },
		}, { "type", "const" })
		local properties = orderedSchema({
			{ "type", typeSchema },
			{ "params", propsRawSchema(action.params) },
		}, { "type", "params" })
		return orderedSchema({
			{ "type", "object" },
			{ "properties", properties },
			{ "required", Js.array({ "type", "params" }) },
		}, { "type", "properties", "required" })
	end

	local function jsonSchemaNameOf(schema: any): string?
		local ok, name = pcall(function()
			return Signature.jsonSchemaNames.get(schema)
		end)
		if ok and type(name) == "string" then
			return name
		end
		return nil
	end

	local function buildJSONSchema(): any
		local state: any = {
			defs = {},
			defOrder = {},
			referenced = {},
			tagOwners = {},
			taken = {},
		}
		for _, name in componentOrder do
			state.taken[name] = true
		end
		for _, name in BUILTIN_ACTION_ORDER do
			state.taken[name] = true
		end
		for _, name in actionOrder do
			state.taken[name] = true
		end

		local serializeValue: (any, boolean?) -> any
		serializeValue = function(value: any, skipTag: boolean?): any
			if type(value) ~= "table" or value == Js.null then
				return value
			end
			if not skipTag then
				local tag = jsonSchemaNameOf(value)
				if tag ~= nil and not state.taken[tag] then
					local owner = state.tagOwners[tag]
					if owner == nil then
						state.tagOwners[tag] = value
						state.defs[tag] = Js.object({})
						table.insert(state.defOrder, tag)
						state.defs[tag] = serializeValue(value, true)
						return refSchema(tag)
					elseif owner == value then
						return refSchema(tag)
					end
				end
			end
			if Js.isArray(value) then
				local arr = Js.array({})
				for i, item in value do
					arr[i] = serializeValue(item, false)
				end
				return arr
			end
			local out = Js.object({})
			for _, key in Js.keys(value) do
				local skip = key == "order"
					and value.type == "object"
					and type(value.properties) == "table"
					and value.properties ~= Js.null
				if not skip then
					local child = value[key]
					if child ~= nil then
						Js.set(out, key, serializeValue(child, false))
					end
				end
			end
			local ref = value["$ref"]
			if type(ref) == "string" then
				local name = string.match(ref, "([^/]+)$")
				if name ~= nil then
					state.referenced[name] = true
				end
			end
			return out
		end

		for _, name in componentOrder do
			local comp = componentsRecord[name]
			local propsSchema = propsRawSchema(comp.props)
			local defObj: any = { type = "object" }
			local keys: { string } = { "type" }
			if Js.truthy(comp.description) then
				defObj.description = comp.description
				table.insert(keys, "description")
			end
			defObj.properties = propsSchema.properties
			table.insert(keys, "properties")
			if propsSchema.required ~= nil then
				defObj.required = propsSchema.required
				table.insert(keys, "required")
			end
			state.defs[name] = Js.object({})
			table.insert(state.defOrder, name)
			state.defs[name] = serializeValue(Js.ordered(defObj, keys), false)
		end

		local function callSchemas(calls: any, callOrder: { string }): any
			if #callOrder == 0 then
				return nil
			end
			local out = Js.object({})
			for _, name in callOrder do
				local def = calls[name]
				local entry: any = {}
				local keys: { string } = {}
				if def.description ~= nil then
					entry.description = def.description
					table.insert(keys, "description")
				end
				entry.params = serializeValue(propsRawSchema(def.params), false)
				table.insert(keys, "params")
				if Js.truthy(def.returns) then
					entry.returns = serializeValue(def.returns, false)
					table.insert(keys, "returns")
				end
				Js.set(out, name, Js.ordered(entry, keys))
			end
			return out
		end

		local functionsSchema = callSchemas(functionsRecord, functionOrder)
		local actionsSchema = callSchemas(actionsRecord, actionOrder)

		local actionDefOrder: { string } = {}
		for _, name in BUILTIN_ACTION_ORDER do
			table.insert(actionDefOrder, name)
		end
		for _, name in actionOrder do
			table.insert(actionDefOrder, name)
		end

		local function actionDefFor(name: string): any
			if builtins[name] ~= nil then
				return builtins[name]
			end
			local action = actionsRecord[name]
			if action ~= nil then
				return actionDataSchema(action)
			end
			return nil
		end

		local changed = true
		while changed do
			changed = false
			for _, name in actionDefOrder do
				if state.referenced[name] and state.defs[name] == nil then
					local raw = actionDefFor(name)
					if raw ~= nil then
						changed = true
						state.defs[name] = Js.object({})
						table.insert(state.defOrder, name)
						state.defs[name] = serializeValue(raw, false)
					end
				end
			end
		end

		local properties = Js.object({})
		for _, name in componentOrder do
			Js.set(properties, name, refSchema(name))
		end

		local defs = Js.object({})
		for _, name in state.defOrder do
			if state.defs[name] ~= nil then
				defs[name] = state.defs[name]
			end
		end
		defs = Js.ordered(defs, state.defOrder)

		local schema: any = { properties = properties, ["$defs"] = defs }
		local keys: { string } = { "properties", "$defs" }
		if functionsSchema ~= nil then
			schema.functions = functionsSchema
			table.insert(keys, "functions")
		end
		if actionsSchema ~= nil then
			schema.actions = actionsSchema
			table.insert(keys, "actions")
		end
		return Js.ordered(schema, keys)
	end

	local lib = {
		components = componentsRecord,
		componentGroups = input.componentGroups,
		functions = functionsRecord,
		actions = actionsRecord,
		root = input.root,
		id = input.id,
	}

	function lib.toJSONSchema(): any
		return buildJSONSchema()
	end

	function lib.toSpec(): any
		local spec: any = {}
		local keys: { string } = {}
		if input.root ~= nil then
			spec.root = input.root
			table.insert(keys, "root")
		end
		spec.components = buildComponentSpecs()
		table.insert(keys, "components")
		if input.componentGroups ~= nil then
			spec.componentGroups = input.componentGroups
			table.insert(keys, "componentGroups")
		end
		local functions = buildCallSpecs(functionsRecord, functionOrder)
		if functions ~= nil then
			spec.functions = functions
			table.insert(keys, "functions")
		end
		local actions = buildCallSpecs(actionsRecord, actionOrder)
		if actions ~= nil then
			spec.actions = actions
			table.insert(keys, "actions")
		end
		spec.schema = buildJSONSchema()
		table.insert(keys, "schema")
		if input.id ~= nil then
			spec.id = input.id
			table.insert(keys, "id")
		end
		return Js.ordered(spec, keys)
	end

	return lib
end

Library.props = props
Library.defineComponent = defineComponent
Library.defineFunction = defineFunction
Library.defineAction = defineAction
Library.createLibrary = createLibrary
Library.buildSignature = Signature.buildSignature
Library.tagSchemaId = Signature.tagSchemaId

return Library
