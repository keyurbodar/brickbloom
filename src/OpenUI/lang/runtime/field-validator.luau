--!strict
-- Ported from openui/packages/lang-core/src/runtime/field-validator.ts
-- (react-lang 1.2.0 hooks/useFormValidation.ts).

local Js = require("../js")
local Validation = require("../utils/validation")

export type ParsedRule = Validation.ParsedRule

-- A form's field errors by field name.
export type FieldErrors = { [string]: any }

-- Where a framework keeps the errors: read the current value, replace it (or update it).
export type FieldErrorsCell = {
	get: () -> FieldErrors,
	update: (any) -> (),
}

-- Validation for one form; the errors live in the framework's own cell.
export type FieldValidator = {
	getFieldError: (name: string) -> string?,
	validateField: (name: string, value: any, rules: { ParsedRule }) -> boolean,
	registerField: (name: string, rules: { ParsedRule }, getValue: () -> any) -> (),
	unregisterField: (name: string) -> (),
	validateForm: () -> boolean,
	clearFieldError: (name: string) -> (),
}

type FieldRegistration = {
	rules: { ParsedRule },
	getValue: () -> any,
}

local function createFieldValidator(cell: FieldErrorsCell): FieldValidator
	local fields: { [string]: FieldRegistration } = {}
	local order: { string } = {}

	return {
		getFieldError = function(name: string): string?
			return cell.get()[name]
		end,

		validateField = function(name: string, value: any, rules: { ParsedRule }): boolean
			local err = Validation.validate(value, rules)
			cell.update(function(prev: FieldErrors): FieldErrors
				if prev[name] == err then
					return prev
				end
				local nextErrors = Js.clone(prev)
				if err ~= nil then
					Js.set(nextErrors, name, err)
				else
					nextErrors[name] = nil
				end
				return nextErrors
			end)
			return not Js.truthy(err)
		end,

		registerField = function(name: string, rules: { ParsedRule }, getValue: () -> any)
			if fields[name] == nil then
				table.insert(order, name)
			end
			fields[name] = { rules = rules, getValue = getValue }
		end,

		unregisterField = function(name: string)
			if fields[name] ~= nil then
				fields[name] = nil
				for idx, n in order do
					if n == name then
						table.remove(order, idx)
						break
					end
				end
			end
		end,

		validateForm = function(): boolean
			local allValid = true
			local newErrors = Js.object({})

			for _, name in order do
				local reg = fields[name]
				if reg ~= nil then
					local value = reg.getValue()
					-- Normalize: form state stores { value, componentType }; extract actual value if needed
					if
						not Js.isNullish(value)
						and type(value) == "table"
						and value.value ~= nil
						and value.componentType ~= nil
					then
						value = value.value
					end
					local err = Validation.validate(value, reg.rules)
					if err ~= nil then
						Js.set(newErrors, name, err)
					end
					if Js.truthy(err) then
						allValid = false
					end
				end
			end

			cell.update(newErrors)
			return allValid
		end,

		clearFieldError = function(name: string)
			cell.update(function(prev: FieldErrors): FieldErrors
				if prev[name] == nil then
					return prev
				end
				local nextErrors = Js.clone(prev)
				nextErrors[name] = nil
				return nextErrors
			end)
		end,
	}
end

return {
	createFieldValidator = createFieldValidator,
}
