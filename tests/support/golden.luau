--!strict
-- Replays tests/golden/<name>.json (written by tools/oracle/gen.mjs from @openuidev/lang-core)
-- against the Luau port. Offsets in goldens are UTF-16 code units; the port uses 0-based byte
-- offsets, so `utf16ToByte` converts expected offsets before comparing.
local fs = require("@lune/fs")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local T = require("../t")

local Golden = {}

function Golden.load(name: string): { any }
	return Json.decode(fs.readFile("tests/golden/" .. name .. ".json"))
end

-- Map from 0-based UTF-16 offset to 0-based byte offset for `src`.
function Golden.utf16ToByte(src: string): (number) -> number
	local map: { [number]: number } = {}
	local u = 0
	for byte, cp in utf8.codes(src) do
		map[u] = byte - 1
		u += if cp >= 0x10000 then 2 else 1
	end
	map[u] = #src
	return function(off: number): number
		return map[off] or off
	end
end

-- Rewrite every numeric `start`/`end` field in `v` through `conv` (in place on a decoded copy).
function Golden.convertOffsets(v: any, conv: (number) -> number): any
	if type(v) ~= "table" or v == Js.null then
		return v
	end
	for k, x in v do
		if (k == "start" or k == "end") and type(x) == "number" then
			v[k] = conv(x)
		else
			Golden.convertOffsets(x, conv)
		end
	end
	return v
end

-- Calls fn() and compares with a golden `{ ok = value }` or `{ throws = message }`.
-- Returns nil when they agree, else a description of the difference.
function Golden.check(expected: any, fn: () -> any): string?
	local ok, result = pcall(fn)
	if expected.throws ~= nil then
		if ok then
			return "expected an error (" .. expected.throws .. "), got " .. T.show(Json.roundtrip(result))
		end
		return nil
	end
	if not ok then
		return "threw " .. tostring(result)
	end
	local actual = Json.roundtrip(result)
	if not Js.deepEqual(actual, expected.ok) then
		return "expected " .. Json.encode(expected.ok) .. "\n     got " .. Json.encode(actual)
	end
	return nil
end

-- Runs every case; fails with the first `limit` differences and a pass count.
function Golden.run(name: string, cases: { any }, each: (case: any) -> string?, limit: number?)
	local fails = {}
	local passed = 0
	for i, c in cases do
		local ok, diff = pcall(each, c)
		if not ok then
			diff = "harness error: " .. tostring(diff)
		end
		if diff then
			table.insert(
				fails,
				string.format("#%d [%s]\n    src: %s\n    %s", i, tostring(c.origin), T.show(c.src), diff)
			)
		else
			passed += 1
		end
	end
	if #fails > 0 then
		local shown = {}
		for i = 1, math.min(#fails, limit or 3) do
			table.insert(shown, fails[i])
		end
		error(string.format("%s: %d/%d passed\n  %s", name, passed, #cases, table.concat(shown, "\n  ")), 0)
	end
end

return Golden
