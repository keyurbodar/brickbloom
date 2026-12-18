--!strict
-- Memo plumbing with React `useMemo` semantics: dependencies compare with Object.is.

export type Deps = { any }

local function sameValue(a: any, b: any): boolean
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

local function sameDeps(a: Deps?, b: Deps): boolean
	if a == nil or #a ~= #b then
		return false
	end
	for i = 1, #a do
		if not sameValue(a[i], b[i]) then
			return false
		end
	end
	return true
end

-- One memo slot: `compute` runs again only when a dependency changed.
local function slot<T>(): (Deps, () -> T) -> T
	local deps: Deps? = nil
	local value: any = nil
	return function(next: Deps, compute: () -> T): T
		if sameDeps(deps, next) then
			return value :: T
		end
		value = compute()
		deps = next
		return value :: T
	end
end

-- One commit step: runs `run` when its key changed. Unlike `slot`, it holds no value and records
-- the key before running, so a step that throws is not retried with the same key.
local function step(): (Deps, () -> ()) -> ()
	local key: Deps? = nil
	return function(next: Deps, run: () -> ()): ()
		if sameDeps(key, next) then
			return
		end
		key = next
		run()
	end
end

return {
	slot = slot,
	step = step,
}
