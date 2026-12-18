--!strict
-- Reactive state store for openui-lang: port of runtime/store.ts.

local Js = require("../js")

export type Store = {
	get: (name: string) -> any,
	-- `pristine: true` restores a declared default that a later parse may still replace.
	set: (name: string, value: any, options: { pristine: boolean }?) -> (),
	subscribe: (listener: () -> ()) -> () -> (),
	getSnapshot: () -> Js.Object,
	initialize: (defaults: Js.Object, persisted: Js.Object) -> (),
	dispose: () -> (),
}

local function objectIs(a: any, b: any): boolean
	if a == nil and b == nil then
		return true
	end
	if type(a) == "number" and type(b) == "number" then
		if a ~= a and b ~= b then
			return true
		end
		if a == 0 and b == 0 then
			return (1 / a) == (1 / b)
		end
		return a == b
	end
	return a == b
end

local function createStore(): Store
	local state: { [string]: any } = {}
	-- Map.has, since a stored undefined is indistinguishable from a missing key in state.
	local has: { [string]: boolean } = {}
	local order: { string } = {}
	-- Keys still holding their declared default; a later parse may replace it.
	local pristine: { [string]: boolean } = {}
	local listeners: { [any]: boolean } = {}
	local listenerOrder: { () -> () } = {}
	local snapshot: Js.Object = Js.object({})

	local function notify()
		local currentListeners = table.clone(listenerOrder)
		for _, listener in currentListeners do
			listener()
		end
	end

	local function rebuildSnapshot()
		snapshot = Js.object({})
		for _, key in order do
			local value = state[key]
			if value ~= nil then
				Js.set(snapshot, key, value)
			end
		end
	end

	local function rawSet(name: string, value: any)
		if not has[name] then
			has[name] = true
			table.insert(order, name)
		end
		state[name] = value
	end

	local function get(name: string): any
		return state[name]
	end

	local function set(name: string, value: any, options: { pristine: boolean }?)
		if options and Js.truthy(options.pristine) then
			pristine[name] = true
		else
			pristine[name] = nil
		end
		local existing = state[name]
		if objectIs(existing, value) then
			return
		end
		-- Shallow-compare plain objects (form data)
		if
			Js.truthy(value)
			and Js.truthy(existing)
			and Js.typeof(value) == "object"
			and Js.typeof(existing) == "object"
			and not Js.isArray(value)
			and not Js.isArray(existing)
		then
			local nk = Js.keys(value)
			local ok = Js.keys(existing)
			if #nk == #ok then
				local same = true
				for _, k in nk do
					if not objectIs(value[k], existing[k]) then
						same = false
						break
					end
				end
				if same then
					return
				end
			end
		end
		rawSet(name, value)
		rebuildSnapshot()
		notify()
	end

	local function subscribe(listener: () -> ()): () -> ()
		if not listeners[listener] then
			listeners[listener] = true
			table.insert(listenerOrder, listener)
		end
		return function()
			if listeners[listener] then
				listeners[listener] = nil
				for i, l in listenerOrder do
					if l == listener then
						table.remove(listenerOrder, i)
						break
					end
				end
			end
		end
	end

	local function getSnapshot(): Js.Object
		return snapshot
	end

	local function initialize(defaults: Js.Object, persisted: Js.Object)
		-- Defaults replace a pristine value (e.g. one read from a truncated statement
		-- while streaming). User-set and persisted values are never overwritten, and
		-- keys are never deleted: declarations can briefly disappear while streaming.
		local changed = false
		for _, key in Js.keys(persisted) do
			pristine[key] = nil
			if not has[key] or not objectIs(state[key], persisted[key]) then
				rawSet(key, persisted[key])
				changed = true
			end
		end
		for _, key in Js.keys(defaults) do
			if not has[key] then
				rawSet(key, defaults[key])
				pristine[key] = true
				changed = true
			elseif pristine[key] and not objectIs(state[key], defaults[key]) then
				rawSet(key, defaults[key])
				changed = true
			end
		end
		if changed then
			rebuildSnapshot()
			notify()
		end
	end

	local function dispose()
		state = {}
		has = {}
		order = {}
		pristine = {}
		listeners = {}
		listenerOrder = {}
		snapshot = Js.object({})
	end

	return {
		get = get,
		set = set,
		subscribe = subscribe,
		getSnapshot = getSnapshot,
		initialize = initialize,
		dispose = dispose,
	}
end

return {
	createStore = createStore,
}
