--!strict
-- Lune test runner: `lune run tests/run [filter] [-- --json <path>]`.
-- Runs every tests/**/*.spec.luau. A spec returns function(it) and calls it(name, fn).
local fs = require("@lune/fs")
local process = require("@lune/process")

local filter: string? = nil
local jsonPath: string? = nil
do
	local args = process.args
	local i = if args[1] == "--" then 2 else 1
	local positional: { string } = {}
	while i <= #args do
		if args[i] == "--json" and args[i + 1] ~= nil then
			jsonPath = args[i + 1]
			i += 2
		else
			table.insert(positional, args[i])
			i += 1
		end
	end
	if #positional > 0 then
		filter = positional[1]
	end
end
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
local results: { any } = {}
for _, file in files do
	if filter and not string.find(file, filter, 1, true) then
		continue
	end
	local modPath = "./" .. string.sub(file, 7, -6) -- relative to tests/
	-- Globals a spec installs (mock game, task, datatypes) are removed or restored after it,
	-- so one spec can't change how later ones run.
	local env = getfenv(0)
	local savedGlobals: { [string]: any } = {}
	for key, value in env :: any do
		savedGlobals[key] = value
	end
	local function restoreGlobals()
		for key in env :: any do
			if savedGlobals[key] == nil then
				rawset(env, key, nil)
			end
		end
		for key, value in savedGlobals do
			if rawget(env, key) ~= value then
				rawset(env, key, value)
			end
		end
	end
	local ok, spec = pcall(require, modPath)
	if not ok then
		failed += 1
		local message = tostring(spec)
		table.insert(failures, file .. ": failed to load\n  " .. message)
		table.insert(results, { file = file, name = "(load)", ok = false, error = message })
		restoreGlobals()
		continue
	end
	spec(function(name: string, fn: () -> ())
		local ok2, err = xpcall(fn, debug.traceback)
		if ok2 then
			passed += 1
			table.insert(results, { file = file, name = name, ok = true })
		else
			failed += 1
			local message = tostring(err)
			table.insert(failures, file .. " > " .. name .. "\n  " .. message)
			table.insert(results, { file = file, name = name, ok = false, error = message })
		end
	end)
	restoreGlobals()
end
for _, f in failures do
	print("FAIL " .. f)
end
print(string.format("%d passed, %d failed", passed, failed))
if jsonPath ~= nil then
	local serde = require("@lune/serde")
	fs.writeFile(
		jsonPath,
		serde.encode("json", { results = results, passed = passed, failed = failed }) .. "\n"
	)
end
-- Exit explicitly: a thread a spec left scheduled (a timer, a delayed retry) must not keep
-- the run alive after the results are in.
process.exit(if failed > 0 then 1 else 0)
