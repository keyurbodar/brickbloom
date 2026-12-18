--!strict
-- Server-side validation for game actions declared in JSON:
--
--   {
--     "actions": {
--       "Buy": {
--         "params": { "itemId": "string", "quantity?": "number" },
--         "description": "Buy an item"
--       }
--     }
--   }
--
-- A trailing `?` on a param name marks it optional. Supported types are
-- `string`, `number`, and `boolean`.

local Js = require("../lang/js")

local MAX_STRING_LENGTH = 200
local MAX_NUMBER = 1e9

local Actions = {}
Actions.__index = Actions

export type ParamSpec = {
	name: string,
	optional: boolean,
	type: string,
}

export type ActionSpec = {
	name: string,
	description: string?,
	params: { ParamSpec },
}

export type Declarations = {
	actions: { [string]: any },
}

local function isSupportedType(kind: any): boolean
	return kind == "string" or kind == "number" or kind == "boolean"
end

local function validValue(kind: string, value: any): boolean
	local valueType = type(value)
	if valueType ~= kind then
		return false
	end
	if kind == "string" then
		return #value <= MAX_STRING_LENGTH
	end
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return false
		end
		return value >= -MAX_NUMBER and value <= MAX_NUMBER
	end
	return true
end

-- Builds a validator from decoded declarations. Malformed entries are ignored.
function Actions.new(declared: any): any
	local self = setmetatable({}, Actions) :: any
	self._specs = {} :: { [string]: ActionSpec }
	self._order = {} :: { string }

	local rawActions: any = nil
	if type(declared) == "table" then
		rawActions = declared.actions
	end
	if type(rawActions) ~= "table" then
		return self
	end

	for _, actionName in ipairs(Js.keys(rawActions)) do
		local rawDef: any = rawActions[actionName]
		if type(actionName) == "string" and type(rawDef) == "table" then
			local params: { ParamSpec } = {}
			local rawParams: any = rawDef.params
			if type(rawParams) == "table" then
				for _, rawKey in ipairs(Js.keys(rawParams)) do
					if type(rawKey) == "string" then
						local name = rawKey
						local optional = false
						if string.sub(name, -1) == "?" then
							optional = true
							name = string.sub(name, 1, -2)
						end
						local kind: any = rawParams[rawKey]
						if name ~= "" and isSupportedType(kind) then
							table.insert(params, {
								name = name,
								optional = optional,
								type = kind,
							})
						end
					end
				end
			end
			local description: string? = nil
			if type(rawDef.description) == "string" then
				description = rawDef.description
			end
			self._specs[actionName] = {
				name = actionName,
				description = description,
				params = params,
			}
			table.insert(self._order, actionName)
		end
	end

	return self
end

-- Returns (true, cleanParams) for a valid action, or (false, errorCode) with
-- `unknown_action` or `bad_params`. Extra keys are dropped from cleanParams.
function Actions.validate(self: any, name: any, params: any): (boolean, any)
	if type(name) ~= "string" then
		return false, "unknown_action"
	end
	local spec: ActionSpec? = self._specs[name]
	if spec == nil then
		return false, "unknown_action"
	end
	if params == nil then
		params = {}
	end
	if type(params) ~= "table" then
		return false, "bad_params"
	end

	local clean: { [string]: any } = {}
	for _, param in ipairs(spec.params) do
		local value = params[param.name]
		if value == nil then
			if not param.optional then
				return false, "bad_params"
			end
		elseif not validValue(param.type, value) then
			return false, "bad_params"
		else
			clean[param.name] = value
		end
	end
	return true, clean
end

-- Lists the declared action signatures, one per line.
function Actions.prompt(self: any): string
	local lines: { string } = {}
	for _, name in ipairs(self._order) do
		local spec: ActionSpec = self._specs[name]
		local parts: { string } = {}
		for _, param in ipairs(spec.params) do
			local suffix = if param.optional then "?" else ""
			table.insert(parts, param.name .. suffix .. ": " .. param.type)
		end
		local signature = spec.name .. "(" .. table.concat(parts, ", ") .. ")"
		if spec.description ~= nil and spec.description ~= "" then
			signature ..= " — " .. spec.description
		end
		table.insert(lines, signature)
	end
	return table.concat(lines, "\n")
end

return Actions
