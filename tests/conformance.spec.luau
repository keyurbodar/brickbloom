--!strict
-- The spec/fixtures/1.0 conformance cases (program, streaming, editing, validation),
-- ported from lang-core's __tests__/conformance.test.ts.

local fs = (require :: any)("@lune/fs")
local Js = require("../src/OpenUI/lang/js")
local Json = require("../src/OpenUI/lang/json")
local Parser = require("../src/OpenUI/lang/parser/parser")
local Merge = require("../src/OpenUI/lang/parser/merge")
local Serialize = require("../src/OpenUI/lang/parser/serialize")
local Validation = require("../src/OpenUI/lang/utils/validation")
local Canonical = require("./support/canonical")

local FIXTURES = "tests/fixtures/1.0"

local function read(...: string): string
	return fs.readFile(table.concat({ ... }, "/"))
end

local function dirs(...: string): { string }
	local path = table.concat({ ... }, "/")
	local out: { string } = {}
	for _, name in fs.readDir(path) do
		if fs.isDir(path .. "/" .. name) then
			table.insert(out, name)
		end
	end
	table.sort(out)
	return out
end

local function stringify(v: any): string
	if v == nil then
		return "undefined"
	end
	local ok, s = pcall(Json.encode, v)
	return if ok then s else tostring(v)
end

-- ─── Comparison (README, "Comparison") ───

local function json(v: any): any
	if v == nil then
		return nil
	end
	return Json.roundtrip(v)
end

local function same(a: any, b: any): boolean
	return Js.deepEqual(json(a), json(b))
end

-- Each expected entry claims its own actual entry that agrees on the keys it lists.
local function claims(expected: { any }, actual: { any }): boolean
	local pool: { any } = {}
	for i = 1, #actual do
		pool[i] = actual[i]
	end
	local order: { number } = {}
	for i = 1, #expected do
		order[i] = i
	end
	table.sort(order, function(i: number, j: number): boolean
		local li = #Js.keys(expected[i])
		local lj = #Js.keys(expected[j])
		if li ~= lj then
			return li > lj
		end
		return i < j
	end)
	for _, idx in order do
		local e = expected[idx]
		local found: number? = nil
		for i = 1, #pool do
			local a = pool[i]
			local agrees = true
			for _, entry in Js.entries(e) do
				local key = entry[1]
				local value = entry[2]
				local got = a[key]
				if Js.isNullish(got) then
					got = Js.null
				end
				if not same(value, got) then
					agrees = false
					break
				end
			end
			if agrees then
				found = i
				break
			end
		end
		if found == nil then
			return false
		end
		table.remove(pool, found)
	end
	return true
end

local function asSet(xs: any): any
	if not Js.isArray(xs) then
		return xs
	end
	local seen: { [any]: boolean } = {}
	local out: { any } = {}
	for _, x in xs do
		if not seen[x] then
			seen[x] = true
			table.insert(out, x)
		end
	end
	table.sort(out, function(a: any, b: any): boolean
		return tostring(a) < tostring(b)
	end)
	return Js.array(out)
end

local COMPARE: { [string]: (any, any) -> boolean } = {
	root = same,
	errors = function(w: any, g: any): boolean
		local wl = if w == nil then 0 else #w
		local gl = if g == nil then 0 else #g
		return wl == gl and claims(w, g)
	end,
	unresolved = function(w: any, g: any): boolean
		return same(asSet(w), asSet(g))
	end,
	orphans = function(w: any, g: any): boolean
		return same(asSet(w), asSet(g))
	end,
	incomplete = same,
	state = same,
	statements = same,
	errorObjects = function(w: any, g: any): boolean
		return claims(w, g)
	end,
}
local ORDER = {
	"root",
	"errors",
	"unresolved",
	"orphans",
	"incomplete",
	"state",
	"statements",
	"errorObjects",
}
local OPTIONAL: { [string]: boolean } = {
	state = true,
	statements = true,
	errorObjects = true,
}

local function check(id: string, expected: any, result: any, statements: any?): { string }
	local evaluated = Canonical.evaluateResult(result)
	local actual: any = {
		tree = evaluated.tree,
		root = evaluated.root,
		errors = evaluated.errors,
		errorObjects = evaluated.errorObjects,
		unresolved = evaluated.unresolved,
		orphans = evaluated.orphans,
		incomplete = evaluated.incomplete,
		state = evaluated.state,
		statements = statements,
	}
	local diffs: { string } = {}
	for _, k in ORDER do
		if expected[k] ~= nil or not OPTIONAL[k] then
			local ok = COMPARE[k]
			if not ok(expected[k], actual[k]) then
				table.insert(
					diffs,
					string.format("%s: expected %s, got %s", k, stringify(expected[k]), stringify(actual[k]))
				)
			end
		end
	end
	if string.find(id, "-roundtrip-", 1, true) ~= nil and not Js.isNullish(actual.tree) then
		local text = Serialize.jsonToOpenUI(actual.tree, Canonical.library)
		local again = Canonical.evaluateResult(Canonical.parse(text)).root
		if not same(again, expected.root) then
			table.insert(
				diffs,
				string.format("roundtrip: %s parses to %s", stringify(text), stringify(again))
			)
		end
	end
	return diffs
end

-- ─── Running a case ───

local function statementNames(merged: string): any
	local out = Js.array({}) :: { any }
	local start = 1
	while true do
		local nl = string.find(merged, "\n", start, true)
		local line = if nl ~= nil then string.sub(merged, start, nl - 1) else string.sub(merged, start)
		local idx = 1
		if string.sub(line, 1, 1) == "$" then
			idx = 2
		end
		local j = idx
		while j <= #line and string.match(string.sub(line, j, j), "[%w_]") ~= nil do
			j += 1
		end
		if j > idx then
			local k = j
			while k <= #line and string.match(string.sub(line, k, k), "%s") ~= nil do
				k += 1
			end
			if string.sub(line, k, k) == "=" and string.sub(line, k + 1, k + 1) ~= "=" then
				table.insert(out, string.sub(line, 1, j - 1))
			end
		end
		if nl == nil then
			break
		end
		start = nl + 1
	end
	return out
end

local function runProgram(id: string, files: { [string]: string }): { string }
	local expected = Json.decode(files["expected.json"])

	if files["chunks.json"] ~= nil then
		local chunks = Json.decode(files["chunks.json"])
		local parser = Parser.createStreamingParser(Canonical.schema, Canonical.root)
		for i = 1, #chunks do
			parser.push(chunks[i], i == #chunks)
		end
		local diffs: { string } = {}
		for _, d in check(id, expected, parser.getResult(true)) do
			table.insert(diffs, "streamed " .. d)
		end
		for _, d in check(id, expected, Canonical.parse(table.concat(chunks, ""))) do
			table.insert(diffs, "batch " .. d)
		end
		return diffs
	end

	local patch = files["patch.oui"]
	if patch == nil then
		return check(id, expected, Canonical.parse(files["input.oui"]))
	end
	local merged = Merge.mergeStatements(files["input.oui"], patch)
	local statements = statementNames(merged)
	return check(id, expected, Canonical.parse(merged), statements)
end

local function runValidation(files: { [string]: string }): { string }
	local decoded = Json.decode(files["validation.json"])
	local diffs: { string } = {}
	for i = 1, #decoded.cases do
		local c = decoded.cases[i]
		local err = Validation.validate(c.value, Validation.parseStructuredRules(c.rules))
		if (err == nil) ~= c.valid then
			table.insert(
				diffs,
				string.format(
					"case %d %s %s: got %s",
					i - 1,
					stringify(c.rules),
					stringify(c.value),
					stringify(if err == nil then Js.null else err)
				)
			)
		end
	end
	return diffs
end

return function(it)
	for _, area in dirs(FIXTURES) do
		for _, name in dirs(FIXTURES, area) do
			local id = area .. "/" .. name
			it(id, function()
				local files: { [string]: string } = {}
				for _, f in fs.readDir(FIXTURES .. "/" .. id) do
					files[f] = read(FIXTURES, id, f)
				end
				local diffs = if files["validation.json"] ~= nil
					then runValidation(files)
					else runProgram(id, files)
				if #diffs > 0 then
					error(id .. "\n  " .. table.concat(diffs, "\n  "), 0)
				end
			end)
		end
	end
end
