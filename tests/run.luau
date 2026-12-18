--!strict
-- Lune test runner: `lune run tests/run [filter]`.
-- Runs every tests/**/*.spec.luau. A spec returns function(it) and calls it(name, fn).
local fs = require("@lune/fs")
local process = require("@lune/process")

local filter = process.args[1]
local files: { string } = {}
local function walk(dir: string)
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif string.sub(name, -10) == ".spec.luau" then
			table.insert(files, path)
		end
	end
end
walk("tests")
table.sort(files)

local passed, failed = 0, 0
local failures: { string } = {}
for _, file in files do
	if filter and not string.find(file, filter, 1, true) then
		continue
	end
	local modPath = "./" .. string.sub(file, 7, -6) -- relative to tests/
	local ok, spec = pcall(require, modPath)
	if not ok then
		failed += 1
		table.insert(failures, file .. ": failed to load\n  " .. tostring(spec))
		continue
	end
	spec(function(name: string, fn: () -> ())
		local ok2, err = xpcall(fn, debug.traceback)
		if ok2 then
			passed += 1
		else
			failed += 1
			table.insert(failures, file .. " > " .. name .. "\n  " .. tostring(err))
		end
	end)
end
for _, f in failures do
	print("FAIL " .. f)
end
print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
