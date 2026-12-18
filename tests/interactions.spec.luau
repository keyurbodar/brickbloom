--!strict
-- interactions.json conformance cases through createRendererRuntime with a headless driver
-- (no framework), ported from runtime/renderer/__tests__/conformance.interactions.test.ts.

local fs = (require :: any)("@lune/fs")
local task = require("../src/OpenUI/lang/task")
local Js = require("../src/OpenUI/lang/js")
local Json = require("../src/OpenUI/lang/json")
local RendererRuntime = require("../src/OpenUI/lang/runtime/renderer/runtime")
local StateField = require("../src/OpenUI/lang/runtime/state-field")
local T = require("./t")
local Canonical = require("./support/canonical")

local FIXTURES = "tests/fixtures/1.0"
local library = Canonical.library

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

local function exists(path: string): boolean
	local ok = pcall(fs.readFile, path)
	return ok
end

local function str(v: any): string
	if v == nil then
		return "undefined"
	end
	return Json.encode(v)
end

-- ─── The headless driver (headless.ts) ───

type HeadlessInputs = {
	response: string?,
	isStreaming: boolean,
	library: any,
	initialState: any?,
	toolProvider: any?,
}

local function json(v: any): any
	if v == nil then
		return Js.null
	end
	return Json.roundtrip(v)
end

local function same(a: any, b: any): boolean
	return Js.deepEqual(json(a), json(b))
end

local function createHeadlessRenderer(callbacks: any): any
	local readCallbacks = if type(callbacks) == "function"
		then callbacks
		else function(): any
			return callbacks
		end
	local inputs: any = nil
	local runtime: any = nil
	local library: any = nil
	local stop: () -> () = function() end
	local out: any = nil
	local mounted = false
	local ended = false
	local pending = false
	local render: () -> any

	local function schedule()
		if ended or pending then
			return
		end
		pending = true
		task.defer(function()
			pending = false
			if not ended and inputs ~= nil then
				render()
			end
		end)
	end

	local function start(nextLibrary: any): any
		stop()
		if runtime ~= nil then
			runtime.unmount()
		end
		library = nextLibrary
		mounted = false
		local created = RendererRuntime.createRendererRuntime({
			library = nextLibrary,
			initialState = function(): any
				if inputs ~= nil then
					return inputs.initialState
				end
				return nil
			end,
			toolProvider = function(): any
				if inputs ~= nil then
					return inputs.toolProvider
				end
				return nil
			end,
			callbacks = readCallbacks,
		})
		stop = created.subscribe(schedule)
		runtime = created
		return created
	end

	render = function(): any
		local response = inputs.response
		local isStreaming = inputs.isStreaming
		local nextLibrary = inputs.library
		local rt = if library == nextLibrary and runtime ~= nil then runtime else start(nextLibrary)
		out = rt.render(response, isStreaming)
		if not mounted then
			mounted = true
			rt.mount()
		else
			rt.commit()
		end
		out = rt.render(response, isStreaming)
		return out.tree
	end

	return {
		runtime = function(): any
			return runtime
		end,
		update = function(next: HeadlessInputs): any
			if ended then
				return out.tree
			end
			inputs = next
			return render()
		end,
		view = function(): any
			if out == nil then
				return nil
			end
			return out.view
		end,
		tree = function(): any
			if out == nil then
				return nil
			end
			return out.tree
		end,
		settled = function()
			while pending do
				task.wait(0)
			end
		end,
		pending = function(): boolean
			return pending
		end,
		unmount = function()
			if ended then
				return
			end
			ended = true
			stop()
			if runtime ~= nil then
				runtime.unmount()
			end
		end,
	}
end

-- ─── Handlers react-lang's test renderers register, by statement id ───

local function handlersOf(view: any, root: any): any
	local clicks: { [any]: any } = {}
	local inputs: { [any]: any } = {}
	local function visit(value: any, formName: any)
		if Js.isArray(value) then
			for _, item in value do
				visit(item, formName)
			end
			return
		end
		if type(value) ~= "table" or value == Js.null or value.type ~= "element" then
			return
		end
		local node = value
		local p = node.props
		local id = node.statementId
		if node.typeName == "Form" then
			visit(p.children, p.name)
			return
		elseif node.typeName == "Input" then
			local field = StateField.resolveStateField(
				p.name,
				p.value,
				view.store,
				view.evaluationContext,
				function(fieldName: string): any
					return view.getFieldValue(formName, fieldName)
				end,
				function(fieldName: string, next: any)
					view.setFieldValue(formName, nil, fieldName, next)
				end
			)
			inputs[id] = function(text: string)
				if field.isReactive then
					field.setValue(text)
				else
					view.setFieldValue(formName, "input", p.name, text)
				end
			end
			return
		elseif node.typeName == "Button" then
			clicks[id] = function()
				return view.triggerAction(p.label, formName, p.action)
			end
			return
		end
		for _, entry in Js.entries(p) do
			visit(entry[2], formName)
		end
	end
	visit(root, nil)
	return { clicks = clicks, inputs = inputs }
end

-- ─── Running a case ───

local function runInteractions(program: string, caseSpec: any): { string }
	local steps = caseSpec.interactions
	local expected = caseSpec.expected
	local events: { any } = {}
	local toolCalls: { any } = {}
	local tools: { [string]: any } = {}

	local function setTool(name: string, result: any)
		tools[name] = function(args: any): any
			table.insert(toolCalls, { tool = name, args = json(args) })
			return json(result)
		end
	end

	-- Tool steps before the first user step apply before the program mounts.
	local i = 1
	while i <= #steps and steps[i].tool ~= nil do
		setTool(steps[i].tool, steps[i].result)
		i += 1
	end

	local renderer = createHeadlessRenderer({
		onAction = function(e: any)
			table.insert(events, e)
		end,
	})

	-- As react-lang's runner: a few task turns, each followed by the re-render it scheduled.
	local function settle()
		for _ = 1, 5 do
			task.wait(0)
			while renderer.pending() do
				task.wait(0)
			end
		end
	end

	renderer.update({
		response = program,
		library = library,
		isStreaming = false,
		toolProvider = tools,
	})
	settle()

	local diffs: { string } = {}
	while i <= #steps do
		local s = steps[i]
		if s.tool ~= nil then
			setTool(s.tool, s.result)
			i += 1
			continue
		end
		local handlers: any = handlersOf(renderer.view(), renderer.tree().root)
		local id: any
		local text = ""
		if s.type ~= nil then
			id = s.type[1]
			text = s.type[2]
		else
			id = s.click
		end
		local handler: ((string) -> any)? = if s.type ~= nil then handlers.inputs[id] else handlers.clicks[id]
		if handler == nil then
			table.insert(diffs, string.format("step %d: nothing rendered for %s", i - 1, tostring(id)))
			break
		end
		handler(text)
		settle()
		i += 1
	end

	-- Each expected event is compared on the keys it lists; null means absent or null.
	local want = if expected.events ~= nil then expected.events else {}
	local eventsOk = #want == #events
	if eventsOk then
		for k = 1, #want do
			local w = want[k]
			local got = events[k]
			for _, entry in Js.entries(w) do
				if not same(entry[2], got[entry[1]]) then
					eventsOk = false
					break
				end
			end
			if not eventsOk then
				break
			end
		end
	end
	if not eventsOk then
		table.insert(diffs, string.format("events: expected %s, got %s", str(want), str(json(events))))
	end
	local expectedState = if expected.state ~= nil then expected.state else {}
	for _, entry in Js.entries(expectedState) do
		local key = entry[1]
		local v = entry[2]
		local got = renderer.view().store.get(key)
		if not same(v, got) then
			table.insert(diffs, string.format("state %s: expected %s, got %s", key, str(v), str(got)))
		end
	end
	-- Consecutive identical calls count once.
	local calls: { any } = {}
	for k = 1, #toolCalls do
		if k == 1 or not same(toolCalls[k], toolCalls[k - 1]) then
			table.insert(calls, toolCalls[k])
		end
	end
	if expected.toolCalls ~= nil and not same(expected.toolCalls, calls) then
		table.insert(
			diffs,
			string.format("toolCalls: expected %s, got %s", str(expected.toolCalls), str(calls))
		)
	end
	renderer.unmount()
	return diffs
end

-- ─── Registration ───

local cases: { { string } } = {}
for _, area in dirs(FIXTURES) do
	for _, name in dirs(FIXTURES, area) do
		if exists(FIXTURES .. "/" .. area .. "/" .. name .. "/interactions.json") then
			table.insert(cases, { area, name })
		end
	end
end

return function(it)
	it("finds the interaction cases", function()
		T.ok(#cases > 0, "interaction cases")
	end)

	for _, c in cases do
		local area = c[1]
		local name = c[2]
		local id = area .. "/" .. name .. "#interactions"
		it(id, function()
			local program = read(FIXTURES, area, name, "input.oui")
			local decoded = Json.decode(read(FIXTURES, area, name, "interactions.json"))
			local diffs = runInteractions(program, decoded)
			if #diffs > 0 then
				error(id .. "\n  " .. table.concat(diffs, "\n  "), 0)
			end
		end)
	end
end
