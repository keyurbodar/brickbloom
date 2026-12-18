--!strict
-- Differential safety net for the incremental streaming parser: for every prefix of every
-- golden streaming program, every Brickbloom example, and the synthetic 300-statement bench
-- program, the incrementally-fed parser must produce the same result object as a fresh parser
-- that parses that prefix from scratch in a single call.
--
-- The fresh reference goes through the same public streaming entry point (a brand-new parser
-- with no cached completed statements) so the comparison isolates incremental reuse from the
-- language's documented streaming-only growing-global rule (a trailing `$name` is held back
-- until it finishes growing). At the final complete text we also compare against `parse`.

local fs = require("@lune/fs")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Parser = require("../../src/OpenUI/lang/parser/parser")
local Fixture = require("../support/fixture-library")

local CHUNK_SIZES = { 1, 3, 7, 24, 200 }

local function makeSynthetic(): string
	local lines: { string } = {}
	local function add(line: string)
		table.insert(lines, line)
	end

	add('root = Panel("Synthetic 300", [contentStack], "Benchmark program", "📈", "neutral")')
	add('contentStack = Stack([headerStack, tableCard, footerStack, nestedWrapper], "column")')
	add('headerStack = Stack([heading, metricA, metricB, metricC], "row")')
	add('heading = Title("Synthetic table", "300 statements")')
	add('metricA = Metric("Rows", 200, "primary")')
	add('metricB = Metric("Stacks", 81, "success")')
	add('metricC = Metric("Progress", 75, "info")')
	add('tableCard = Card("Generated rows", [dataTable])')
	local rowRefs: { string } = {}
	for i = 1, 200 do
		rowRefs[i] = "row" .. i
	end
	add("dataTable = Table([colName, colValue, colStatus], [" .. table.concat(rowRefs, ", ") .. "])")
	add('colName = Col("Name", null, "name")')
	add('colValue = Col("Value", null, "value")')
	add('colStatus = Col("Status", null, "status")')
	add('footerStack = Stack([footerCard, footerRow], "row")')
	add('footerCard = Card("Totals", [footerText])')
	add('footerText = Text("Synthetic benchmark footer", "body", "sm", "neutral")')
	add('footerRow = Stack([statusTag, progress, copyBtn], "row")')
	add('statusTag = Tag("Generated", "green", "success")')
	add('progress = Progress(75, 100, "Complete")')
	add('copyBtn = Button("Copy", @ToAssistant("Copy report"), "secondary")')
	for i = 1, 200 do
		local status = if i % 2 == 0 then "ok" else "pending"
		add(('row%d = {name: "Row %d", value: %d, status: "%s"}'):format(i, i, i, status))
	end
	local groupRefs: { string } = {}
	for i = 1, 40 do
		groupRefs[i] = "group" .. i
	end
	add("nestedWrapper = Stack([" .. table.concat(groupRefs, ", ") .. '], "column")')
	for i = 1, 40 do
		add(('group%d = Stack([leaf%d], "row")'):format(i, i))
	end
	for i = 1, 40 do
		add(('leaf%d = Text("Nested stack %d", "body", "sm", "neutral")'):format(i, i))
	end
	assert(#lines == 300, "synthetic program must have 300 statements")
	return table.concat(lines, "\n")
end

local function firstDifference(a: any, b: any, path: string): string?
	if type(a) ~= type(b) then
		return string.format("%s: type %s vs %s", path, type(a), type(b))
	end
	if type(a) ~= "table" then
		if a ~= b then
			return string.format("%s: %s vs %s", path, tostring(a), tostring(b))
		end
		return nil
	end
	for k, v in a do
		local diff = firstDifference(v, b[k], path .. "." .. tostring(k))
		if diff ~= nil then
			return diff
		end
	end
	for k in b do
		if a[k] == nil then
			return string.format("%s.%s: missing on left", path, tostring(k))
		end
	end
	return nil
end

local function assertSame(got: any, want: any, label: string)
	if not Js.deepEqual(got, want) then
		local a = Json.roundtrip(got)
		local b = Json.roundtrip(want)
		local diff = firstDifference(a, b, "result") or "deep inequality"
		error(label .. ": " .. diff, 0)
	end
end

return function(it)
	it("incremental streaming parser matches a fresh full prefix parse at every chunk boundary", function()
		local cases: { { name: string, text: string, cat: any, root: string } } = {}

		-- Every recorded golden streaming program (chunks joined to the full source).
		local fixtureCat = Parser.compileSchema(Fixture.schema)
		local golden = Json.decode(fs.readFile("tests/golden/streaming.json"))
		for _, c in golden do
			table.insert(cases, {
				name = "golden:" .. tostring(c.origin),
				text = table.concat(c.chunks, ""),
				cat = fixtureCat,
				root = Fixture.root,
			})
		end

		-- Every Brickbloom example program.
		local spec = Json.decode(fs.readFile("library/brickbloom.spec.json"))
		local brickbloomCat = Parser.compileSchema(spec.schema)
		local exampleNames: { string } = {}
		for _, name in fs.readDir("library/examples") do
			if string.sub(name, -4) == ".oui" then
				table.insert(exampleNames, name)
			end
		end
		table.sort(exampleNames)
		for _, name in exampleNames do
			table.insert(cases, {
				name = "example:" .. name,
				text = fs.readFile("library/examples/" .. name),
				cat = brickbloomCat,
				root = spec.root,
			})
		end

		-- The synthetic 300-statement benchmark program.
		table.insert(cases, {
			name = "synthetic-300",
			text = makeSynthetic(),
			cat = brickbloomCat,
			root = spec.root,
		})

		local function hasDuplicateIds(text: string): boolean
			local seen: { [string]: boolean } = {}
			for line in string.gmatch(text, "[^\n]+") do
				local id = string.match(line, "^%s*([%w_$]+)%s*=")
				if id ~= nil then
					if seen[id] then
						return true
					end
					seen[id] = true
				end
			end
			return false
		end

		for _, c in cases do
			local text = c.text
			-- Fresh full parse via Parser.parse when the prefix has no streaming-only
			-- growing-state-token or duplicate-statement count rule; otherwise use a
			-- fresh single-call streaming parse so both sides share those streaming rules.
			local hasDuplicates = hasDuplicateIds(text)
			local cacheable = #text <= 4096
			local referenceCache: { [string]: any } = {}
			local function reference(prefix: string, complete: boolean): any
				if cacheable then
					local cached = referenceCache[prefix]
					if cached ~= nil then
						return cached
					end
				end
				local result
				if not hasDuplicates and not complete and string.match(prefix, "%$[%w_]+$") == nil then
					result = Parser.parse(prefix, c.cat, c.root)
				else
					result = Parser.createStreamParser(c.cat, c.root).set(prefix, complete)
				end
				if cacheable and not complete then
					referenceCache[prefix] = result
				end
				return result
			end

			-- Drive all chunk sizes in lockstep over prefixes so each prefix's
			-- fresh reference is computed once while every chunk size is still streamed
			-- independently through its own incremental parser.
			local streams: { any } = {}
			for _, chunkSize in CHUNK_SIZES do
				table.insert(streams, {
					size = chunkSize,
					parser = Parser.createStreamParser(c.cat, c.root),
					nextBoundary = chunkSize,
				})
			end
			for pos = 1, #text do
				local want: any = nil
				local prefix: string? = nil
				-- Chunks end on whole characters, as streamed model text does (a boundary that
				-- falls inside a UTF-8 sequence moves to the end of that character).
				local nextByte = string.byte(text, pos + 1)
				local atCharEnd = nextByte == nil or nextByte < 0x80 or nextByte >= 0xC0
				for _, st in streams do
					if atCharEnd and (pos >= st.nextBoundary or pos == #text) then
						if prefix == nil then
							prefix = string.sub(text, 1, pos)
						end
						if want == nil then
							want = reference(prefix :: string, false)
						end
						local got = st.parser.set(prefix :: string, false)
						assertSame(got, want, string.format("%s chunk=%d prefix=%d", c.name, st.size, pos))
						st.nextBoundary = pos + st.size
					end
				end
			end
			for _, st in streams do
				local gotFinal = st.parser.set(text, true)
				local wantFinal = reference(text, true)
				assertSame(gotFinal, wantFinal, string.format("%s chunk=%d final", c.name, st.size))
			end
		end
	end)
end
