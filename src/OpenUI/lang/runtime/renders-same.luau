--!strict
-- Ported from react-lang 1.2.0 Renderer.tsx: port of runtime/renders-same.ts.

local Js = require("../js")
local Types = require("../parser/types")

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

-- Object.prototype / null in JS: unmarked tables and Js.object tables.
local function isPlainObject(value: any): boolean
	local mt = getmetatable(value)
	return mt == nil or (type(mt) == "table" and mt.__name == "object")
end

-- True when two values render the same: equal plain data, with elements compared on what a
-- renderer reads (typeName, statementId, componentId, props). `partial` is skipped: the parser sets it on
-- every element of a pass, so it flips for finished elements while later ones stream.
local function rendersSame(a: any, b: any, depth: number?): boolean
	local d = if depth == nil then 0 else depth
	if objectIs(a, b) then
		return true
	end
	if not Js.truthy(a) or not Js.truthy(b) or Js.typeof(a) ~= "object" or Js.typeof(b) ~= "object" then
		return false
	end
	-- Deeper than any program builds, e.g. a cyclic value from a library function: re-render
	if d > 64 then
		return false
	end
	if Js.isArray(a) then
		if not Js.isArray(b) or #a ~= #b then
			return false
		end
		for i = 1, #a do
			if not rendersSame(a[i], b[i], d + 1) then
				return false
			end
		end
		return true
	end
	if Js.isArray(b) then
		return false
	end
	-- Only real elements: plain data may have `type: "element"` too
	if Types.isElementNode(a) or Types.isElementNode(b) then
		return Types.isElementNode(a)
			and Types.isElementNode(b)
			and a.typeName == b.typeName
			and a.statementId == b.statementId
			and a.componentId == b.componentId
			and rendersSame(a.props, b.props, d + 1)
	end
	-- Class instances (dates, maps, values from library functions) compare by identity
	if not isPlainObject(a) or not isPlainObject(b) then
		return false
	end
	-- Same keys in the same order: components may iterate an object's keys
	local keys = Js.keys(a)
	local keysB = Js.keys(b)
	if #keys ~= #keysB then
		return false
	end
	for i = 1, #keys do
		local k = keys[i]
		if k ~= keysB[i] then
			return false
		end
		if not rendersSame(a[k], b[k], d + 1) then
			return false
		end
	end
	return true
end

return {
	rendersSame = rendersSame,
}
