--!strict
-- Ported from react-lang 1.2.0 hooks/useOpenUIState.ts and context.ts.

local Js = require("../../js")
local Json = require("../../json")

-- Wrappers written by setFieldValue, including ones whose `value` is undefined (nil in Lua).
local wrappedValues: { [any]: boolean } = setmetatable({}, { __mode = "k" })

-- Unwrap { value, componentType } wrapper from form field entries. Returns raw value.
local function unwrapFieldValue(v: any): any
	if Js.truthy(v) and Js.isObject(v) and (v.value ~= nil or wrappedValues[v]) then
		return v.value
	end
	return v
end

export type GetFieldValue = (formName: string?, name: string) -> any
export type SetFieldValue = (
	formName: string?,
	componentType: string?,
	name: string,
	value: any,
	shouldTriggerSaveCallback: boolean?
) -> ()
export type FieldAccess = {
	getFieldValue: GetFieldValue,
	setFieldValue: SetFieldValue,
	getFormPayload: (formName: string?) -> any,
}

-- Field reads and writes over the store. `onStateUpdate` is read live on every write.
local function createFieldAccess(store: any, onStateUpdate: () -> ((state: any) -> ())?): FieldAccess
	local function getFieldValue(formName: string?, name: string): any
		if not Js.truthy(formName) then
			return unwrapFieldValue(store.get(name))
		end
		local formData = store.get(formName)
		if not Js.truthy(formData) or not Js.isObject(formData) then
			return nil
		end
		return unwrapFieldValue(formData[name])
	end

	local function setFieldValue(
		formName: string?,
		componentType: string?,
		name: string,
		value: any,
		shouldTriggerSaveCallback: boolean?
	)
		local trigger = if shouldTriggerSaveCallback == nil then true else shouldTriggerSaveCallback
		local wrapped = Js.object({ value = value, componentType = componentType })
		wrappedValues[wrapped] = true
		if not Js.truthy(formName) then
			store.set(name, wrapped)
		else
			local raw = store.get(formName)
			local formData: any = if Js.truthy(raw) and Js.isObject(raw) then raw else Js.object({})
			local nextData = Js.object({})
			for _, key in Js.keys(formData) do
				Js.set(nextData, key, formData[key])
			end
			Js.set(nextData, name, wrapped)
			store.set(formName, nextData)
		end
		if trigger then
			local listener = onStateUpdate()
			if listener ~= nil then
				listener(store.getSnapshot())
			end
		end
	end

	local function getFormPayload(formName: string?): any
		if Js.truthy(formName) then
			local formKey = formName :: string
			local raw = store.get(formKey)
			if Js.truthy(raw) and Js.isObject(raw) then
				return Js.object({ [formKey] = raw })
			end
		end
		return store.getSnapshot()
	end

	return {
		getFieldValue = getFieldValue,
		setFieldValue = setFieldValue,
		getFormPayload = getFormPayload,
	}
end

-- A component's default value, persisted once streaming finishes unless the user set one.
export type DefaultValueRequest = {
	formName: string?,
	componentType: string?,
	name: string,
	existingValue: any,
	defaultValue: any,
	-- Defaults to `false` (only local state, no message persistence).
	shouldTriggerSaveCallback: boolean?,
}

-- The set-default rule, gated on what components see as streaming (`blocked`).
local function createApplyDefault(blocked: boolean, setFieldValue: SetFieldValue): (DefaultValueRequest) -> ()
	return function(request: DefaultValueRequest)
		local shouldTriggerSaveCallback = request.shouldTriggerSaveCallback
		if shouldTriggerSaveCallback == nil then
			shouldTriggerSaveCallback = false
		end
		if not Js.truthy(blocked) and request.existingValue == nil and request.defaultValue ~= nil then
			setFieldValue(
				request.formName,
				request.componentType,
				request.name,
				request.defaultValue,
				shouldTriggerSaveCallback
			)
		end
	end
end

-- The store's lifecycle: declared defaults and restored state, and the onStateUpdate listener.
export type StoreLifecycle = {
	initialize: (store: any, stateDeclarations: any?, initialState: any?) -> (),
	listen: (store: any, onStateUpdate: () -> ((state: any) -> ())?) -> () -> (),
}

local function jsonStringifyForKey(v: any): string
	if v == nil or type(v) == "function" then
		return "undefined"
	end
	local ok, encoded = pcall(Json.encode, v)
	if not ok then
		error(encoded, 0)
	end
	return encoded :: string
end

local function createStoreLifecycle(): StoreLifecycle
	local initializing = false
	local initKey: any = {}
	local lastInitSnapshot: any = nil

	return {
		initialize = function(store: any, stateDeclarations: any?, initialState: any?)
			if not Js.truthy(stateDeclarations) and not Js.truthy(initialState) then
				return
			end
			local key = jsonStringifyForKey(stateDeclarations) .. "::" .. jsonStringifyForKey(initialState)
			if initKey == key then
				return
			end
			initKey = key

			initializing = true
			-- Split initialState: $-prefixed keys are bindings, everything else is form state
			local bindingDefaults = Js.object({})
			if Js.truthy(initialState) then
				for _, entry in Js.entries(initialState) do
					local keyName = entry[1]
					local value = entry[2]
					if string.sub(keyName, 1, 1) == "$" then
						Js.set(bindingDefaults, keyName, value)
					else
						-- Form state — restore as-is (preserves { value, componentType } wrapper)
						store.set(keyName, value)
					end
				end
			end
			store.initialize(Js.coalesce(stateDeclarations, Js.object({})), bindingDefaults)
			initializing = false
		end,

		listen = function(store: any, onStateUpdate: () -> ((state: any) -> ())?)
			lastInitSnapshot = store.getSnapshot()
			return store.subscribe(function()
				local currentSnapshot = store.getSnapshot()
				if initializing or currentSnapshot == lastInitSnapshot then
					return
				end
				lastInitSnapshot = nil
				local listener = onStateUpdate()
				if listener ~= nil then
					listener(currentSnapshot)
				end
			end)
		end,
	}
end

return {
	unwrapFieldValue = unwrapFieldValue,
	createFieldAccess = createFieldAccess,
	createApplyDefault = createApplyDefault,
	createStoreLifecycle = createStoreLifecycle,
}
