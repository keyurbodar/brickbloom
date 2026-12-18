--!strict
-- Enrich parser validation errors with hints — port of parser/enrich-errors.ts.

local Js = require("../js")

-- Build a signature hint like "Header(title*, subtitle, icon)" from JSON schema.
local function buildSignatureHint(componentName: string, schema: any): string?
	if type(schema) ~= "table" or schema == Js.null then
		return nil
	end
	if not Js.truthy(schema.properties) then
		return nil
	end
	local required: { [string]: boolean } = {}
	if Js.isArray(schema.required) then
		for _, k in schema.required do
			required[k] = true
		end
	end
	local params = {}
	for _, k in Js.keys(schema.properties) do
		table.insert(params, if required[k] then k .. "*" else k)
	end
	return "Signature: " .. componentName .. "(" .. table.concat(params, ", ") .. ") — * marks required"
end

-- Convert parser ValidationErrors into enriched OpenUIErrors with hints.
local function enrichErrors(validationErrors: { any }, schema: any, componentNames: { string }): { any }
	local out = Js.array({})
	for _, ve in validationErrors do
		local err = Js.object({})
		Js.set(err, "source", "parser")
		Js.set(err, "code", ve.code)
		Js.set(err, "message", ve.message)
		Js.set(err, "component", ve.component)
		if Js.truthy(ve.path) then
			Js.set(err, "path", ve.path)
		end
		if ve.statementId ~= nil then
			Js.set(err, "statementId", ve.statementId)
		end
		if Js.truthy(ve.severity) then
			Js.set(err, "severity", ve.severity)
		end
		if ve.code == "unknown-component" and #componentNames > 0 then
			Js.set(err, "hint", "Available components: " .. table.concat(componentNames, ", "))
		elseif ve.code == "missing-required" or ve.code == "null-required" then
			local defs = schema and schema["$defs"]
			local def = if defs ~= nil then defs[ve.component] else nil
			local hint = buildSignatureHint(ve.component, def)
			if hint ~= nil then
				Js.set(err, "hint", hint)
			end
		elseif ve.code == "inline-reserved" then
			Js.set(err, "hint", "Declare as a top-level statement: myVar = " .. ve.component .. "(...)")
		end
		table.insert(out, err)
	end
	return out
end

return {
	enrichErrors = enrichErrors,
}
