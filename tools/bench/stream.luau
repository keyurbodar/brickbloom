--!strict
-- Streaming benchmark for the Brickbloom OpenUI Lang pipeline.
-- Run from the repo root: ~/.rokit/bin/lune run tools/bench/stream

local fs = require("@lune/fs")

local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Library = require("../../src/OpenUI/lang/library")
local Reactive = require("../../src/OpenUI/lang/reactive")
local RendererRuntime = require("../../src/OpenUI/lang/runtime/renderer/runtime")
local Response = require("../../src/OpenUI/lang/runtime/renderer/response")
local Parser = require("../../src/OpenUI/lang/parser/parser")
local EvaluateTree = require("../../src/OpenUI/lang/runtime/evaluate-tree")
local EvaluateProp = require("../../src/OpenUI/lang/runtime/evaluate-prop")
local Evaluator = require("../../src/OpenUI/lang/runtime/evaluator")

local CHUNK_SIZES = { 24, 200 }
local RUNS = 5
local EXAMPLES_DIR = "library/examples"
local SPEC_PATH = "library/brickbloom.spec.json"
local REPORT_PATH = "build/bench/stream.md"

-- ─────────────────────────────────────────────────────────────────────────────
-- Brickbloom library (built like tests/support/canonical.luau)
-- ─────────────────────────────────────────────────────────────────────────────

local spec = Json.decode(fs.readFile(SPEC_PATH))
local schema = spec.schema
local rootName = spec.root

-- Names of bindable props from the printed signature (`value?: $binding<string>`).
local bindableProps: { [string]: { [string]: boolean } } = {}
for _, name in Js.keys(spec.components) do
	local signature: string = spec.components[name].signature or ""
	local bindable: { [string]: boolean } = {}
	local i = 1
	while true do
		local at = string.find(signature, "$binding<", i, true)
		if at == nil then
			break
		end
		local j = at - 1
		if string.sub(signature, j, j) == " " then
			j -= 1
		end
		if string.sub(signature, j, j) == ":" then
			j -= 1
		end
		if string.sub(signature, j, j) == "?" then
			j -= 1
		end
		local e = j
		while j >= 1 and string.match(string.sub(signature, j, j), "[%w_]") ~= nil do
			j -= 1
		end
		if j < e then
			bindable[string.sub(signature, j + 1, e)] = true
		end
		i = at + #"$binding<"
	end
	bindableProps[name] = bindable
end

local function propFields(properties: any, bindable: { [string]: boolean }): any
	local fields = Js.array({}) :: { any }
	if properties ~= nil then
		for _, key in Js.keys(properties) do
			local s: any = Js.object({ type = "any" })
			if bindable[key] then
				Reactive.markReactive(s)
			end
			table.insert(fields, Js.array({ key, s }))
		end
	end
	return fields
end

local componentDefs = Js.array({}) :: { any }
for _, name in Js.keys(spec.components) do
	local info = spec.components[name]
	local bindable = bindableProps[name] or {}
	local def = schema["$defs"][name]
	local properties = if def ~= nil then def.properties else nil
	table.insert(
		componentDefs,
		Library.defineComponent({
			name = name,
			description = info.description or "",
			props = propFields(properties, bindable),
			-- Lang evaluation only renders props; the host component is not called.
			component = function(_props: any): any
				return nil
			end,
		})
	)
end

local actionDefs = Js.array({}) :: { any }
if schema.actions ~= nil then
	for _, name in Js.keys(schema.actions) do
		local a = schema.actions[name]
		local properties = if a.params ~= nil then a.params.properties else nil
		table.insert(
			actionDefs,
			Library.defineAction({
				name = name,
				description = a.description or "",
				params = propFields(properties, {}),
			})
		)
	end
end

local library: any = Library.createLibrary({
	components = componentDefs,
	actions = actionDefs,
	root = rootName,
})
library.toJSONSchema = function(): any
	return schema
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Inputs
-- ─────────────────────────────────────────────────────────────────────────────

local function readExamples(): { { name: string, text: string, bytes: number } }
	local names: { string } = {}
	for _, name in fs.readDir(EXAMPLES_DIR) do
		if string.sub(name, -4) == ".oui" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	local out = {}
	for _, name in names do
		local text = fs.readFile(EXAMPLES_DIR .. "/" .. name)
		table.insert(out, { name = name, text = text, bytes = #text })
	end
	return out
end

-- 300 statements: a 200-row table plus nested stacks.
local function makeSynthetic(specName: string): { name: string, text: string, bytes: number }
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

	assert(#lines == 300, "synthetic program must have 300 statements, got " .. #lines)
	local text = table.concat(lines, "\n")
	return { name = specName, text = text, bytes = #text }
end

local inputs = readExamples()
table.insert(inputs, makeSynthetic("synthetic-300"))

-- ─────────────────────────────────────────────────────────────────────────────
-- Measurement helpers
-- ─────────────────────────────────────────────────────────────────────────────

local function makeRuntime(): any
	local callbacks = {
		onError = function(_errors: any) end,
	}
	return RendererRuntime.createRendererRuntime({
		library = library,
		initialState = function(): any
			return nil
		end,
		toolProvider = function(): any
			return nil
		end,
		callbacks = function(): any
			return callbacks
		end,
	})
end

local function percentile(sorted: { number }, p: number): number
	if #sorted == 0 then
		return 0
	end
	local index = math.max(1, math.ceil(p * #sorted))
	return sorted[index]
end

local function median(values: { number }): number
	local copy = table.clone(values)
	table.sort(copy)
	local n = #copy
	if n == 0 then
		return 0
	end
	local mid = math.floor((n + 1) / 2)
	if n % 2 == 1 then
		return copy[mid]
	end
	return (copy[mid] + copy[mid + 1]) / 2
end

local function runOnce(program: string, chunkSize: number): any
	local response = ""
	local rt = makeRuntime()
	rt.mount()

	local chunkMs: { number } = {}
	local totalStreamMs = 0
	local allocKB = 0
	local index = 1
	while index <= #program do
		local chunk = string.sub(program, index, index + chunkSize - 1)
		local memBefore = collectgarbage("count")
		local t0 = os.clock()
		response ..= chunk
		rt.render(response, true)
		rt.commit()
		local elapsedMs = (os.clock() - t0) * 1000
		local memAfter = collectgarbage("count")
		table.insert(chunkMs, elapsedMs)
		totalStreamMs += elapsedMs
		if memAfter > memBefore then
			allocKB += memAfter - memBefore
		end
		index += chunkSize
	end

	local memBeforeFinal = collectgarbage("count")
	local tFinal = os.clock()
	rt.render(response, false)
	rt.commit()
	local finalMs = (os.clock() - tFinal) * 1000
	local memAfterFinal = collectgarbage("count")
	if memAfterFinal > memBeforeFinal then
		allocKB += memAfterFinal - memBeforeFinal
	end
	rt.unmount()

	local sorted = table.clone(chunkMs)
	table.sort(sorted)
	return {
		chunks = #chunkMs,
		meanMs = totalStreamMs / #chunkMs,
		p95Ms = percentile(sorted, 0.95),
		maxMs = sorted[#sorted],
		totalMs = totalStreamMs + finalMs,
		finalMs = finalMs,
		allocMB = allocKB / 1024,
	}
end

local function benchmark(program: string, chunkSize: number): any
	local runs: { any } = {}
	for _ = 1, RUNS do
		table.insert(runs, runOnce(program, chunkSize))
	end
	local function pick(field: string): number
		local values: { number } = {}
		for _, run in runs do
			table.insert(values, run[field])
		end
		return median(values)
	end
	return {
		chunks = runs[1].chunks,
		meanMs = pick("meanMs"),
		p95Ms = pick("p95Ms"),
		maxMs = pick("maxMs"),
		totalMs = pick("totalMs"),
		finalMs = pick("finalMs"),
		allocMB = pick("allocMB"),
	}
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Run benchmarks
-- ─────────────────────────────────────────────────────────────────────────────

local results: { [number]: { any } } = {}
for _, chunkSize in CHUNK_SIZES do
	results[chunkSize] = {}
	for _, input in inputs do
		local row = benchmark(input.text, chunkSize)
		row.name = input.name
		row.bytes = input.bytes
		results[chunkSize][input.name] = row
	end
end

-- Pick the slowest measured input/chunk-size combination.
local slowestChunkSize = CHUNK_SIZES[1]
local slowestInput = inputs[1]
local slowestTotal = -1
for _, chunkSize in CHUNK_SIZES do
	for _, input in inputs do
		local row = results[chunkSize][input.name]
		if row.totalMs > slowestTotal then
			slowestTotal = row.totalMs
			slowestChunkSize = chunkSize
			slowestInput = input
		end
	end
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Profiling: monkey-patch module tables for one pass over the slowest input
-- ─────────────────────────────────────────────────────────────────────────────

type Stat = {
	name: string,
	file: string,
	fn: string,
	calls: number,
	inclusive: number,
	exclusive: number,
}

local stats: { [string]: Stat } = {}
local stack: { { name: string, child: number } } = {}
local profileEnabled = false

local function statFor(name: string, file: string, fn: string): Stat
	local s = stats[name]
	if s == nil then
		s = { name = name, file = file, fn = fn, calls = 0, inclusive = 0, exclusive = 0 }
		stats[name] = s
	end
	return s
end

local function wrapTimed(name: string, file: string, fn: string, original: any): any
	local s = statFor(name, file, fn)
	return function(...: any): any
		if not profileEnabled then
			return original(...)
		end
		s.calls += 1
		local start = os.clock()
		local frame = { name = name, child = 0 }
		table.insert(stack, frame)
		local packed = table.pack(pcall(original, ...))
		local elapsed = os.clock() - start
		local top = table.remove(stack)
		local parent = stack[#stack]
		if parent ~= nil then
			parent.child += elapsed
		end
		s.inclusive += elapsed
		s.exclusive += elapsed - (if top ~= nil then top.child else 0)
		if not packed[1] then
			error(packed[2], 0)
		end
		return table.unpack(packed, 2, packed.n)
	end
end

-- Save originals so the monkey-patching is temporary.
local originals = {
	parseResponseBundle = Response.parseResponseBundle,
	createStreamingParser = Parser.createStreamingParser,
	evaluateRoot = EvaluateTree.evaluateRoot,
	evaluatePropCore = EvaluateProp.evaluatePropCore,
	evaluatorEvaluate = Evaluator.evaluate,
	jsClone = Js.clone,
	jsEntries = Js.entries,
	createRendererRuntime = RendererRuntime.createRendererRuntime,
}

Response.parseResponseBundle = wrapTimed(
	"response",
	"runtime/renderer/response.luau",
	"parseResponseBundle",
	originals.parseResponseBundle
)

Parser.createStreamingParser = function(cat: any, rootNameArg: any): any
	local parser = originals.createStreamingParser(cat, rootNameArg)
	local originalSet = parser.set
	parser.set = wrapTimed("parser.set", "parser/parser.luau", "StreamParser.set", originalSet)
	return parser
end

EvaluateTree.evaluateRoot =
	wrapTimed("evaluateRoot", "runtime/evaluate-tree.luau", "evaluateRoot", originals.evaluateRoot)

EvaluateProp.evaluatePropCore = wrapTimed(
	"evaluatePropCore",
	"runtime/evaluate-prop.luau",
	"evaluatePropCore",
	originals.evaluatePropCore
)

Evaluator.evaluate =
	wrapTimed("evaluator.evaluate", "runtime/evaluator.luau", "evaluate", originals.evaluatorEvaluate)

Js.clone = wrapTimed("js.clone", "js.luau", "clone", originals.jsClone)
Js.entries = wrapTimed("js.entries", "js.luau", "entries", originals.jsEntries)

RendererRuntime.createRendererRuntime = function(options: any): any
	local rt = originals.createRendererRuntime(options)
	local originalRender = rt.render
	local originalCommit = rt.commit
	rt.render = wrapTimed("runtime.render", "runtime/renderer/runtime.luau", "render", originalRender)
	rt.commit = wrapTimed("runtime.commit", "runtime/renderer/runtime.luau", "commit", originalCommit)
	return rt
end

local function profileRun(program: string, chunkSize: number): any
	local response = ""
	local rt = makeRuntime()
	rt.mount()
	profileEnabled = true
	local totalMs = 0
	local appendMs = 0
	local index = 1
	while index <= #program do
		local chunk = string.sub(program, index, index + chunkSize - 1)
		local tAppend = os.clock()
		response ..= chunk
		appendMs += (os.clock() - tAppend) * 1000
		local t0 = os.clock()
		rt.render(response, true)
		rt.commit()
		totalMs += (os.clock() - t0) * 1000
		index += chunkSize
	end
	local tFinal = os.clock()
	rt.render(response, false)
	rt.commit()
	local finalMs = (os.clock() - tFinal) * 1000
	profileEnabled = false
	rt.unmount()
	return {
		totalMs = totalMs + finalMs + appendMs,
		appendMs = appendMs,
		finalMs = finalMs,
	}
end

local profileTotals = profileRun(slowestInput.text, slowestChunkSize)

-- Restore module tables.
Response.parseResponseBundle = originals.parseResponseBundle
Parser.createStreamingParser = originals.createStreamingParser
EvaluateTree.evaluateRoot = originals.evaluateRoot
EvaluateProp.evaluatePropCore = originals.evaluatePropCore
Evaluator.evaluate = originals.evaluatorEvaluate
Js.clone = originals.jsClone
Js.entries = originals.jsEntries
RendererRuntime.createRendererRuntime = originals.createRendererRuntime

local ws = 0
for _ in pairs(stats) do
	ws += 1
end

local orderedStats: { Stat } = {}
for _, s in stats do
	table.insert(orderedStats, s)
end
table.sort(orderedStats, function(a, b)
	if a.exclusive == b.exclusive then
		return a.inclusive > b.inclusive
	end
	return a.exclusive > b.exclusive
end)

local profileTotalSeconds = profileTotals.totalMs / 1000
local function ms(seconds: number): number
	return seconds * 1000
end
local function pct(seconds: number): number
	if profileTotalSeconds <= 0 then
		return 0
	end
	return (seconds / profileTotalSeconds) * 100
end

local function findStat(name: string): Stat
	return stats[name] :: Stat
end

local phases = {
	{ label = "Parse (StreamParser.set)", seconds = findStat("parser.set").inclusive },
	{ label = "Evaluate (evaluateRoot)", seconds = findStat("evaluateRoot").inclusive },
	{ label = "Response bundle parse", seconds = findStat("response").inclusive },
	{
		label = "Runtime render bookkeeping (rest)",
		seconds = findStat("runtime.render").exclusive,
	},
	{ label = "Runtime commit", seconds = findStat("runtime.commit").inclusive },
	{ label = "Response append / loop", seconds = profileTotals.appendMs / 1000 },
}
local accounted = 0
for _, phase in phases do
	accounted += phase.seconds
end
table.insert(phases, {
	label = "Instrumentation / unaccounted",
	seconds = math.max(0, profileTotalSeconds - accounted),
})

-- ─────────────────────────────────────────────────────────────────────────────
-- Report
-- ─────────────────────────────────────────────────────────────────────────────

local lines: { string } = {}
local function out(line: string?)
	table.insert(lines, if line == nil then "" else line)
end

out("# Brickbloom streaming benchmark")
out()
out("Run: `~/.rokit/bin/lune run tools/bench/stream`")
out()
out(
	string.format(
		"Inputs: %d Brickbloom examples + a synthetic 300-statement program (200-row table, 40 nested stack groups).",
		#inputs - 1
	)
)
out(
	string.format(
		"Each run streams a fresh runtime through `render(response, true)` + `commit()` per chunk, then one final `render(response, false)` + `commit()`. %d runs per row; table reports the median.",
		RUNS
	)
)
out(
	'Timing uses `os.clock()`. `Total ms` includes all streaming chunks plus the final render. Allocations are the sum of positive `collectgarbage("count")` deltas (Lune exposes no GC controls); this approximates allocation volume in MB.'
)
out()

local function addTable(chunkSize: number)
	out(string.format("## %d-byte chunks", chunkSize))
	out()
	out("| Input | Bytes | Chunks | Mean ms | p95 ms | Max ms | Total ms | Final ms | Alloc MB |")
	out("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
	for _, input in inputs do
		local row = results[chunkSize][input.name]
		out(
			string.format(
				"| %s | %d | %d | %.3f | %.3f | %.3f | %.3f | %.3f | %.2f |",
				row.name,
				row.bytes,
				row.chunks,
				row.meanMs,
				row.p95Ms,
				row.maxMs,
				row.totalMs,
				row.finalMs,
				row.allocMB
			)
		)
	end
	out()
end

for _, chunkSize in CHUNK_SIZES do
	addTable(chunkSize)
end

out(string.format("## Profile: %s (%d-byte chunks)", slowestInput.name, slowestChunkSize))
out()
out(
	string.format(
		"One profiled pass, total %.3f ms (final render %.3f ms, append %.3f ms). Module tables were wrapped only in this script and restored afterwards; instrumentation overhead is included.",
		profileTotals.totalMs,
		profileTotals.finalMs,
		profileTotals.appendMs
	)
)
out()
out("| Phase | ms | Share |")
out("| --- | ---: | ---: |")
for _, phase in phases do
	out(string.format("| %s | %.3f | %.1f%% |", phase.label, ms(phase.seconds), pct(phase.seconds)))
end
out()
out("### Top hot spots by exclusive time")
out()
out("Exclusive time excludes wrapped child calls, so nested phases do not double-count.")
out()
out("| # | File:Function | Calls | Exclusive ms | Exclusive share | Inclusive ms | Inclusive share |")
out("| ---: | --- | ---: | ---: | ---: | ---: | ---: |")
for i = 1, math.min(3, #orderedStats) do
	local s = orderedStats[i]
	out(
		string.format(
			"| %d | `src/OpenUI/lang/%s:%s` | %d | %.3f | %.1f%% | %.3f | %.1f%% |",
			i,
			s.file,
			s.fn,
			s.calls,
			ms(s.exclusive),
			pct(s.exclusive),
			ms(s.inclusive),
			pct(s.inclusive)
		)
	)
end
out()
out("### All instrumented functions")
out()
out("| File:Function | Calls | Exclusive ms | Exclusive share | Inclusive ms | Inclusive share |")
out("| --- | ---: | ---: | ---: | ---: | ---: |")
for _, s in orderedStats do
	out(
		string.format(
			"| `src/OpenUI/lang/%s:%s` | %d | %.3f | %.1f%% | %.3f | %.1f%% |",
			s.file,
			s.fn,
			s.calls,
			ms(s.exclusive),
			pct(s.exclusive),
			ms(s.inclusive),
			pct(s.inclusive)
		)
	)
end
out()

local report = table.concat(lines, "\n")
pcall(fs.writeDir, "build")
pcall(fs.writeDir, "build/bench")
fs.writeFile(REPORT_PATH, report)

print(report)
