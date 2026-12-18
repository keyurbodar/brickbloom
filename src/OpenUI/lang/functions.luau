--!strict

local Js = require("./js")
local Signature = require("./signature")

export type DefinedFunction<T = any, R = any> = any
export type DefinedAction<T = any, N = any> = any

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

local function assertParamsObject(params: any, name: string): ()
	Signature.assertV4Schema(params, name)
	local defType: any = nil
	if type(params) == "table" and params ~= Js.null then
		defType = params.type
	end
	if defType ~= "object" then
		error(Js.Error(string.format('[OpenUI] "%s" params must be a z.object().', name)), 0)
	end
end

-- defineFunction({name: "Percent", params, fn}) -> called as @Percent(done, total)
local function defineFunction(config: any): any
	assertParamsObject(config.params, config.name)
	if Js.truthy(config.returns) then
		Signature.assertV4Schema(config.returns, config.name)
	end
	return config
end

-- Define a library action for `createLibrary({ actions })`.
local function defineAction(config: any): any
	assertParamsObject(config.params, config.name)
	-- copy.ref in JSON: {type: "CopyToClipboard", params: {text: string}}
	local data = schemaObject({
		{ name = "type", schema = Js.object({ type = "string", const = config.name }) },
		{ name = "params", schema = config.params },
	})
	local result = Js.clone(config)
	Js.set(result, "ref", Signature.actionRef(config.name, data))
	return result
end

return {
	defineFunction = defineFunction,
	defineAction = defineAction,
}
