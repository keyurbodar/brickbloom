--!strict
-- Minimal assertions for the Lune test runner.
local Js = require("../src/OpenUI/lang/js")
local Json = require("../src/OpenUI/lang/json")

local T = {}

local function show(v: any): string
	if type(v) == "table" then
		local ok, s = pcall(Json.encode, v)
		return if ok then s else tostring(v)
	end
	return if type(v) == "string" then string.format("%q", v) else tostring(v)
end
T.show = show

function T.eq(actual: any, expected: any, label: string?)
	if not Js.deepEqual(actual, expected) then
		error(
			string.format(
				"%sexpected %s\n  got      %s",
				if label then label .. ": " else "",
				show(expected),
				show(actual)
			),
			2
		)
	end
end

function T.ok(cond: any, label: string?)
	if not cond then
		error("assertion failed" .. (if label then ": " .. label else ""), 2)
	end
end

function T.throws(fn: () -> (), pattern: string?)
	local ok, err = pcall(fn)
	if ok then
		error("expected an error", 2)
	end
	if pattern and not string.find(tostring(err), pattern) then
		error("error " .. tostring(err) .. " does not match " .. pattern, 2)
	end
end

return T
