local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local FakeTask = require("../support/fake-task")
local Runtime = require("../../src/OpenUI/lang/runtime/runtime")
local FixtureLibrary = require("../support/fixture-library")
local Reactive = require("../../src/OpenUI/lang/reactive")

local schema = FixtureLibrary.schema

local function makeLibrary(): any
	local components = {}
	for name in schema["$defs"] do
		if schema.properties and schema.properties[name] then
			components[name] = { name = name, props = { shape = {} } }
		end
	end
	return {
		root = FixtureLibrary.root,
		components = components,
		functions = {},
		toJSONSchema = function()
			return schema
		end,
	}
end

local library = makeLibrary()

local COUNTER = table.concat({
	"$count = 0",
	"root = Stack([t, b])",
	't = Text("Count: " + $count)',
	'b = Button("Add", @Set($count, $count + 1))',
}, "\n")

local function inputs(over: any?): any
	local result = {
		response = COUNTER,
		isStreaming = false,
		library = library,
	}
	if over then
		for k, v in over do
			result[k] = v
		end
	end
	return result
end

local function clone(t: any): any
	return Js.clone(t)
end

local function child(root: any, i: number): any
	T.ok(root ~= nil and root ~= Js.null, "expected a root")
	return root.props.children[i + 1]
end

local function listOfCodes(errors: { any }): { string }
	local codes = {}
	for _, err in errors do
		table.insert(codes, err.code)
	end
	return codes
end

local function joinCodes(errors: { any }): string
	return table.concat(listOfCodes(errors), ",")
end

local function listContains(list: { string }, value: string): boolean
	for _, item in list do
		if item == value then
			return true
		end
	end
	return false
end

local scheduler = FakeTask.new()

local function waitFor(predicate: () -> boolean, label: string?)
	for _ = 1, 100 do
		scheduler:flush()
		if predicate() then
			return
		end
	end
	error("waitFor timed out: " .. (label or ""), 0)
end

local function flush()
	scheduler:flush()
end

local function create(callbacks: any?, tools: any?, initialState: any?): any
	callbacks = callbacks or {}
	tools = tools or {}
	return Runtime.createRendererRuntime({
		library = library,
		task = scheduler,
		initialState = function()
			return initialState
		end,
		toolProvider = function()
			return tools.current
		end,
		callbacks = function()
			return callbacks
		end,
	})
end

local function createHeadlessRenderer(callbacks: any): any
	local read = if type(callbacks) == "function"
		then callbacks
		else function()
			return callbacks
		end
	local state: any = {
		inputs = nil,
		runtime = nil,
		library = nil,
		stop = function() end,
		out = nil,
		mounted = false,
		ended = false,
		pending = false,
	}

	local renderOnce: () -> any
	local function schedule()
		if state.ended or state.pending then
			return
		end
		state.pending = true
		scheduler.defer(function()
			state.pending = false
			if not state.ended and state.inputs ~= nil then
				renderOnce()
			end
		end)
	end

	renderOnce = function(): any
		local input = state.inputs
		local response, isStreaming, nextLibrary = input.response, input.isStreaming, input.library
		local rt
		if state.library == nextLibrary and state.runtime ~= nil then
			rt = state.runtime
		else
			state.stop()
			if state.runtime ~= nil then
				state.runtime.unmount()
			end
			state.library = nextLibrary
			state.mounted = false
			local created = Runtime.createRendererRuntime({
				library = nextLibrary,
				task = scheduler,
				initialState = function()
					return state.inputs and state.inputs.initialState
				end,
				toolProvider = function()
					return state.inputs and state.inputs.toolProvider
				end,
				callbacks = read,
			})
			state.stop = created.subscribe(schedule)
			state.runtime = created
			rt = created
		end
		state.out = rt.render(response, isStreaming)
		if not state.mounted then
			state.mounted = true
			rt.mount()
		else
			rt.commit()
		end
		state.out = rt.render(response, isStreaming)
		return state.out.tree
	end

	return {
		update = function(next: any): any
			if state.ended then
				return state.out.tree
			end
			state.inputs = next
			return renderOnce()
		end,
		runtime = function(): any
			return state.runtime
		end,
		view = function(): any
			if state.out == nil then
				return nil
			end
			return state.out.view
		end,
		tree = function(): any
			if state.out == nil then
				return nil
			end
			return state.out.tree
		end,
		settled = function()
			for _ = 1, 100 do
				scheduler:flush()
				if not state.pending then
					break
				end
			end
		end,
		unmount = function()
			if state.ended then
				return
			end
			state.ended = true
			state.stop()
			if state.runtime ~= nil then
				state.runtime.unmount()
			end
		end,
	}
end

return function(it)
	local run = it
	it = function(name: string, fn: () -> ())
		run(name, function()
			scheduler = FakeTask.new()
			fn()
		end)
	end

	it("render is pure and memoized", function()
		local onStateUpdateCalls = 0
		local onStateUpdate = function()
			onStateUpdateCalls += 1
		end
		local rt = create({ onStateUpdate = onStateUpdate })
		local notified = 0
		rt.subscribe(function()
			notified += 1
		end)
		local a = rt.render(COUNTER, false)
		local b = rt.render(COUNTER, false)
		T.ok(b == a, "render should be memoized")
		T.eq(a.view.store.getSnapshot(), {})
		T.eq(notified, 0)
		T.eq(onStateUpdateCalls, 0)
	end)

	it("keeps the view while text streams in and after a store change", function()
		local rt = create()
		local first = rt.render(string.sub(COUNTER, 1, 30), true)
		local second = rt.render(string.sub(COUNTER, 1, 60), true)
		T.ok(second ~= first)
		T.ok(second.view == first.view)
		local done = rt.render(COUNTER, false)
		T.ok(done.view ~= first.view, "isStreaming changed")
		done.view.setFieldValue(nil, nil, "$count", 5, false)
		local after = rt.render(COUNTER, false)
		T.ok(after.view == done.view)
		T.ok(after.tree ~= done.tree)
	end)

	it("does nothing on commit before mount", function()
		local parseResults = 0
		local rt = create({
			onParseResult = function()
				parseResults += 1
			end,
		})
		rt.render(COUNTER, false)
		rt.commit()
		T.eq(parseResults, 0)
	end)

	it("commit is keyed: a repeated commit delivers the parse result once", function()
		local parseResults = 0
		local lastResult = nil
		local rt = create({
			onParseResult = function(result)
				parseResults += 1
				lastResult = result
			end,
		})
		rt.render(COUNTER, false)
		rt.mount()
		rt.commit()
		rt.commit()
		T.eq(parseResults, 1)
		T.ok(lastResult == rt.getParseResult())
	end)

	it("reads callbacks live", function()
		local calls = 0
		local callbacks: any = { onParseResult = function() end }
		local rt = create(callbacks)
		rt.render(COUNTER, false)
		rt.mount()
		callbacks.onParseResult = function()
			calls += 1
		end
		rt.render(COUNTER .. "\n", false)
		rt.commit()
		T.eq(calls, 1)
	end)

	it("ignores render errors while streaming and reports them after", function()
		local calls: { any } = {}
		local rt = create({
			onError = function(errors)
				table.insert(calls, errors)
			end,
		})
		local failure = { component = "Chart", error = Js.Error("boom") }
		local function hasChartError()
			for _, errors in calls do
				for _, err in errors do
					if err.message == "Component Chart render failed: boom" then
						return true
					end
				end
			end
			return false
		end
		rt.render(COUNTER, true)
		rt.mount()
		rt.setRenderError({}, failure)
		rt.render(COUNTER, false)
		rt.commit()
		T.ok(not hasChartError())

		rt.setRenderError({}, failure)
		rt.render(COUNTER .. "\n", false)
		rt.commit()
		local last = calls[#calls]
		local found = false
		for _, err in last do
			if err.message == "Component Chart render failed: boom" then
				found = true
			end
		end
		T.ok(found, "expected the render error in the last report")
	end)

	it("a remount registers mutations and queries again", function()
		local program = table.concat({
			"root = Stack([t])",
			'q = Query("load", {}, {n: 0})',
			'm = Mutation("save", {})',
			't = Text("n=" + q.n)',
		}, "\n")
		local LoadCalls = 0
		local SaveCalls = 0
		local load = function()
			LoadCalls += 1
			return { n = 1 }
		end
		local save = function()
			SaveCalls += 1
			return { ok = true }
		end
		local rt = create({}, { current = { load = load, save = save } })
		local rendered = rt.render(program, false)
		local view = rendered.view
		rt.mount()
		rt.unmount()
		rt.mount()
		local ok = view.queryManager.fireMutation("m", {})
		T.ok(ok == true, "fireMutation should succeed")
		T.eq(SaveCalls, 1)
		view.queryManager.invalidate()
		waitFor(function()
			return LoadCalls == 2
		end, "load called twice")
		rt.unmount()
	end)

	it("the commit reports what the render saw: an edit that removes a failed query", function()
		local log = {}
		local msg = createHeadlessRenderer({
			onError = function(errors)
				table.insert(log, "onError " .. joinCodes(errors))
			end,
			onParseResult = function()
				table.insert(log, "onParseResult")
			end,
		})
		msg.update(inputs({
			response = 'q = Query("missing", {}, {n: 0})',
			toolProvider = {},
		}))
		waitFor(function()
			return log[#log] == "onError no-root,tool-not-found"
		end, "first error report")
		table.clear(log)
		msg.update(inputs({ response = "root = Stack([])", toolProvider = {} }))
		msg.settled()
		T.eq(log, { "onError tool-not-found", "onParseResult", "onError " })
		msg.unmount()
	end)

	it("applies state defaults at mount without firing onStateUpdate", function()
		local updates = 0
		local msg = createHeadlessRenderer({
			onStateUpdate = function()
				updates += 1
			end,
		})
		local tree = msg.update(inputs())
		T.eq(child(tree.root, 0).props.text, "Count: 0")
		T.eq(updates, 0)
		msg.unmount()
	end)

	it("runs an action through the view and re-renders after the store change", function()
		local updates: { any } = {}
		local msg = createHeadlessRenderer({
			onStateUpdate = function(state)
				table.insert(updates, state)
			end,
		})
		local tree = msg.update(inputs())
		local button = child(tree.root, 1)
		msg.view().triggerAction("Add", nil, button.props.action)
		msg.settled()
		T.eq(child(msg.tree().root, 0).props.text, "Count: 1")
		T.eq(#updates, 1)
		T.eq(updates[1]["$count"], 1)
		msg.unmount()
	end)

	it("keeps static elements identical across a store change", function()
		local msg = createHeadlessRenderer({})
		local before = msg.update(inputs())
		local button = child(before.root, 1)
		msg.view().triggerAction("Add", nil, button.props.action)
		msg.settled()
		local after = msg.tree()
		T.ok(Runtime.rendersSame(child(after.root, 1), button))
		T.ok(not Runtime.rendersSame(child(after.root, 0), child(before.root, 0)))
		msg.unmount()
	end)

	it("calls a query's tool once, re-renders with its result and reads a swapped provider", function()
		local program = table.concat({
			"root = Stack([t])",
			'data = Query("load", {}, {n: 0})',
			't = Text("n=" + data.n)',
		}, "\n")
		local firstCalls = 0
		local secondCalls = 0
		local first = function()
			firstCalls += 1
			return { n = 1 }
		end
		local second = function()
			secondCalls += 1
			return { n = 2 }
		end
		local msg = createHeadlessRenderer({})
		msg.update(inputs({ response = program, toolProvider = { load = first } }))
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=1"
		end, "first query result")
		T.eq(firstCalls, 1)
		local manager = msg.view().queryManager

		msg.update(inputs({ response = program, toolProvider = { load = second } }))
		T.ok(msg.view().queryManager == manager, "provider object should keep the manager")
		T.eq(secondCalls, 0)
		manager.invalidate()
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=2"
		end, "second query result")
		T.eq(firstCalls, 1)
		T.eq(secondCalls, 1)
		msg.unmount()
	end)

	it("ignores updates after unmount", function()
		local parseResults = 0
		local msg = createHeadlessRenderer({
			onParseResult = function()
				parseResults += 1
			end,
		})
		local tree = msg.update(inputs())
		msg.unmount()
		T.ok(msg.update(inputs({ response = COUNTER .. "\n" })) == tree)
		T.eq(parseResults, 1)
	end)

	it("applyDefault writes a default once and never while streaming", function()
		local updates = 0
		local msg = createHeadlessRenderer({
			onStateUpdate = function()
				updates += 1
			end,
		})
		local streaming = createHeadlessRenderer({})
		local request = {
			formName = "f",
			componentType = "Input",
			name = "x",
			existingValue = nil,
			defaultValue = "d",
		}
		streaming.update(inputs({ isStreaming = true }))
		streaming.view().applyDefault(request)
		T.eq(streaming.view().getFieldValue("f", "x"), nil)

		msg.update(inputs())
		msg.view().applyDefault(request)
		T.eq(msg.view().getFieldValue("f", "x"), "d")
		local second = clone(request)
		second.existingValue = "d"
		second.defaultValue = "e"
		msg.view().applyDefault(second)
		T.eq(msg.view().getFieldValue("f", "x"), "d")
		T.eq(updates, 1)
		msg.unmount()
		streaming.unmount()
	end)

	it("createFieldValidator validates registered fields on submit with the raw field value", function()
		local value: any = {}
		local cell = {
			get = function()
				return value
			end,
			update = function(next: any)
				value = if type(next) == "function" then next(value) else next
			end,
		}
		local v = Runtime.createFieldValidator(cell)
		local email: any = { value = "nope", componentType = "Input" }
		v.registerField("email", { { type = "email" } }, function()
			return email
		end)
		T.ok(v.validateForm() == false)
		T.ok(v.getFieldError("email"))
		email = { value = "a@b.co", componentType = "Input" }
		T.ok(v.validateForm() == true)
		T.eq(v.getFieldError("email"), nil)
	end)

	it("createFieldValidator keeps the same record when clearing an absent error", function()
		local value: any = {}
		local cell = {
			get = function()
				return value
			end,
			update = function(next: any)
				value = if type(next) == "function" then next(value) else next
			end,
		}
		local v = Runtime.createFieldValidator(cell)
		local before = cell.get()
		v.clearFieldError("x")
		T.ok(cell.get() == before)
	end)

	it("tool lookup calls a function map tool", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local msg = createHeadlessRenderer({})
		msg.update(inputs({
			response = program,
			toolProvider = {
				load = function()
					return { n = 7 }
				end,
			},
		}))
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=7"
		end, "tool lookup")
		msg.unmount()
	end)

	it("tool lookup calls an own tool named constructor", function()
		local program = 'root = Stack([t])\nq = Query("constructor", {}, {n: 0})\nt = Text("n=" + q.n)'
		local msg = createHeadlessRenderer({})
		msg.update(inputs({
			response = program,
			toolProvider = {
				constructor = function()
					return { n = 3 }
				end,
			},
		}))
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=3"
		end, "constructor tool")
		msg.unmount()
	end)

	it("a render error set after the commit reaches onError", function()
		local calls: { any } = {}
		local msg = createHeadlessRenderer({
			onError = function(errors)
				table.insert(calls, errors)
			end,
		})
		msg.update(inputs())
		local rt = msg.runtime()
		local before = #calls
		local owner = {}
		local boom = { component = "Chart", error = Js.Error("boom") }
		local bang = { component = "Table", error = "bang" }
		local boomError = {
			source = "runtime",
			code = "render-error",
			component = "Chart",
			message = "Component Chart render failed: boom",
		}
		local bangError = {
			source = "runtime",
			code = "render-error",
			component = "Table",
			message = "Component Table render failed: bang",
		}
		rt.setRenderError(owner, boom)
		rt.setRenderError({}, bang)
		T.eq(#calls, before)
		flush()
		T.eq(#calls, before + 1)
		T.eq(calls[#calls], { boomError, bangError })

		rt.setRenderError(owner, clone(boom))
		flush()
		T.eq(#calls, before + 1)

		rt.setRenderError(owner, nil)
		flush()
		T.eq(calls[#calls], { bangError })
		msg.unmount()
	end)

	it("an element that failed while streaming is not reported when it renders", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local nullMap = {
			component = "Text",
			error = Js.Error("Cannot read properties of null (reading 'map')", "TypeError"),
		}
		local function start()
			local lists: { any } = {}
			local rt = create({
				onError = function(errors)
					table.insert(lists, listOfCodes(errors))
				end,
			}, {
				current = {
					load = function()
						coroutine.yield()
						return nil
					end,
				},
			})
			local owner = {}
			rt.render(program, true)
			rt.mount()
			rt.setRenderError(owner, nullMap)
			local function reported()
				for _, list in lists do
					if listContains(list, "render-error") then
						return true
					end
				end
				return false
			end
			return { rt = rt, owner = owner, lists = lists, reported = reported }
		end

		local a = start()
		a.rt.render(program, false)
		a.rt.setRenderError(a.owner, nullMap)
		a.rt.commit()
		flush()
		a.rt.render(program, false)
		a.rt.setRenderError(a.owner, nil)
		a.rt.commit()
		flush()
		T.ok(not a.reported())
		T.eq(a.lists[#a.lists], {})
		a.rt.unmount()

		local bState = start()
		bState.rt.render(program, false)
		bState.rt.commit()
		bState.rt.setRenderError(bState.owner, nullMap)
		flush()
		bState.rt.render(program, false)
		bState.rt.setRenderError(bState.owner, nil)
		bState.rt.commit()
		flush()
		T.ok(not bState.reported())
		bState.rt.unmount()

		local c = start()
		c.rt.render(program, false)
		c.rt.setRenderError(c.owner, nullMap)
		c.rt.commit()
		flush()
		T.eq(c.lists[#c.lists], {})
		c.rt.render(program, false)
		c.rt.setRenderError(c.owner, nullMap)
		c.rt.commit()
		flush()
		T.eq(c.lists[#c.lists], { "render-error" })
		c.rt.unmount()
	end)

	it("drops the element's earlier error when it fails while streaming", function()
		local lists: { any } = {}
		local rt = create({
			onError = function(errors)
				table.insert(lists, listOfCodes(errors))
			end,
		})
		local owner = {}
		local nullMap = {
			component = "Text",
			error = Js.Error("Cannot read properties of null (reading 'map')", "TypeError"),
		}
		rt.render(COUNTER, false)
		rt.mount()
		rt.setRenderError(owner, nullMap)
		flush()
		T.eq(lists[#lists], { "render-error" })
		rt.render(COUNTER, true)
		rt.commit()
		rt.setRenderError(owner, nullMap)
		rt.render(COUNTER .. "\n", false)
		rt.setRenderError(owner, nil)
		rt.commit()
		flush()
		T.eq(lists[#lists], {})
		rt.unmount()
	end)

	it("is reported when it fails after a stream that registers nothing", function()
		local lists: { any } = {}
		local rt = create({
			onError = function(errors)
				table.insert(lists, listOfCodes(errors))
			end,
		})
		local owner = {}
		local nullMap = {
			component = "Text",
			error = Js.Error("Cannot read properties of null (reading 'map')", "TypeError"),
		}
		rt.render(COUNTER, true)
		rt.mount()
		rt.setRenderError(owner, nullMap)
		rt.render(COUNTER, false)
		rt.setRenderError(owner, nullMap)
		rt.commit()
		flush()
		T.eq(lists[#lists], { "render-error" })
		rt.unmount()
	end)

	it("an unmounted runtime reports nothing", function()
		local calls = 0
		local msg = createHeadlessRenderer({
			onError = function()
				calls += 1
			end,
		})
		msg.update(inputs())
		local before = calls
		msg.unmount()
		msg.runtime().setRenderError({}, { component = "Table", error = "bang" })
		flush()
		T.eq(calls, before)
	end)

	it("notifies when the store changed between render and mount", function()
		local rt = create()
		local view = rt.render('root = Stack([Text("static")])', false).view
		view.setFieldValue("f", "Input", "x", "default")
		local notified = 0
		rt.subscribe(function()
			notified += 1
		end)
		rt.mount()
		T.ok(notified > 0)
		T.eq(view.getFieldValue("f", "x"), "default")
		rt.unmount()
	end)

	it("does not notify when nothing changed before mount", function()
		local rt = create()
		rt.render('root = Stack([Text("static")])', false)
		local notified = 0
		rt.subscribe(function()
			notified += 1
		end)
		rt.mount()
		T.eq(notified, 0)
		rt.unmount()
	end)

	it("the same provider object keeps its results; a map updated in place is read at call time", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local provider: any = {
			load = function()
				return { n = 1 }
			end,
		}
		local msg = createHeadlessRenderer({})
		msg.update(inputs({ response = program, toolProvider = provider }))
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=1"
		end, "first provider value")
		local manager = msg.view().queryManager
		provider.load = function()
			return { n = 5 }
		end
		msg.update(inputs({ response = program, toolProvider = provider }))
		T.ok(msg.view().queryManager == manager)
		manager.invalidate()
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=5"
		end, "updated map value")
		msg.unmount()
	end)

	it("an inline provider recreated on every update fetches once and keeps one query manager", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local calls = 0
		local function provider()
			return {
				load = function()
					calls += 1
					return { n = 1 }
				end,
			}
		end
		local msg = createHeadlessRenderer({})
		msg.update(inputs({ response = program, toolProvider = provider() }))
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=1"
		end, "inline provider query")
		local manager = msg.view().queryManager
		for _ = 1, 5 do
			msg.update(inputs({ response = program, toolProvider = provider() }))
			flush()
		end
		msg.settled()
		T.ok(msg.view().queryManager == manager)
		T.eq(calls, 1)
		msg.unmount()
	end)

	it("a provider that becomes null and back gets a new query manager", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local msg = createHeadlessRenderer({})
		msg.update(inputs({
			response = program,
			toolProvider = {
				load = function()
					return { n = 1 }
				end,
			},
		}))
		local manager = msg.view().queryManager
		msg.update(inputs({ response = program, toolProvider = Js.null }))
		T.ok(msg.view().queryManager ~= manager)
		msg.unmount()
	end)

	it("restored form entries and declared defaults fire no onStateUpdate", function()
		local updates = 0
		local msg = createHeadlessRenderer({
			onStateUpdate = function()
				updates += 1
			end,
		})
		msg.update(inputs({
			initialState = {
				["$count"] = 3,
				form = { f = { value = 1 } },
			},
		}))
		T.eq(updates, 0)
		T.eq(msg.view().store.get("form"), { f = { value = 1 } })
		msg.view().setFieldValue("form", "Input", "g", "x", false)
		T.eq(updates, 1)
		msg.unmount()
	end)

	it("a new initialState on a mounted renderer fires no onStateUpdate", function()
		local updates = 0
		local msg = createHeadlessRenderer({
			onStateUpdate = function()
				updates += 1
			end,
		})
		msg.update(inputs({
			initialState = {
				["$count"] = 3,
				form = { f = { value = 1 } },
			},
		}))
		msg.update(inputs({
			initialState = {
				["$count"] = 7,
				form = { f = { value = 2 } },
			},
		}))
		T.eq(updates, 0)
		T.eq(msg.view().store.getSnapshot(), {
			["$count"] = 7,
			form = { f = { value = 2 } },
		})
		msg.unmount()
	end)

	it("reportOnServer delivers the parse result and the errors once, with no mount", function()
		local parseResults = 0
		local errorsCalls = 0
		local updates = 0
		local lastErrors = nil
		local rt = create({
			onParseResult = function()
				parseResults += 1
			end,
			onError = function(errors)
				errorsCalls += 1
				lastErrors = errors
			end,
			onStateUpdate = function()
				updates += 1
			end,
		})
		local out = rt.render('root = Stack([Nope("x")])', false)
		rt.reportOnServer()
		T.eq(parseResults, 1)
		T.eq(errorsCalls, 1)
		T.ok(#lastErrors > 0)
		T.eq(updates, 0)
		T.eq(out.view.store.getSnapshot(), {})
	end)

	it("reportOnServer passes the parse result to onParseResult", function()
		local gotResult = nil
		local rt = create({
			onParseResult = function(result)
				gotResult = result
			end,
		})
		rt.render(COUNTER, false)
		rt.reportOnServer()
		T.ok(gotResult == rt.getParseResult())
	end)

	it("reactive marks the schema it returns", function()
		local schemaValue = { type = "string" }
		T.ok(Runtime.reactive(schemaValue) == schemaValue)
		T.ok(Reactive.isReactiveSchema(schemaValue))
	end)

	it("exported parameter types: setRenderError", function()
		local failure = { component = "Chart", error = Js.Error("boom") }
		local rt = create()
		rt.render(COUNTER, false)
		rt.mount()
		rt.setRenderError({}, failure)
		rt.unmount()
	end)

	it("retry refetches the failed queries", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local fail = true
		local calls = 0
		local load = function()
			calls += 1
			if fail then
				error(Js.Error("down"), 0)
			end
			return { n = 4 }
		end
		local msg = createHeadlessRenderer({ onError = function() end })
		msg.update(inputs({ response = program, toolProvider = { load = load } }))
		waitFor(function()
			return #msg.tree().queryErrors == 1
		end, "query error")
		fail = false
		msg.runtime().retry()
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=4"
		end, "retried query")
		T.eq(#msg.tree().queryErrors, 0)
		T.eq(calls, 2)
		msg.unmount()
	end)

	it("a provider switched to null and back gets a new manager in the same render, with no error", function()
		local program = 'root = Stack([t])\nq = Query("load", {}, {n: 0})\nt = Text("n=" + q.n)'
		local reported: { any } = {}
		local calls = 0
		local load = function()
			calls += 1
			return { n = 1 }
		end
		local msg = createHeadlessRenderer({
			onError = function(errors)
				for _, err in errors do
					table.insert(reported, err)
				end
			end,
		})
		msg.update(inputs({ response = program, toolProvider = { load = load } }))
		waitFor(function()
			return child(msg.tree().root, 0).props.text == "n=1"
		end, "initial live provider")
		local first = msg.view().queryManager
		msg.update(inputs({ response = program, toolProvider = Js.null }))
		local none = msg.view().queryManager
		T.ok(none ~= first)
		msg.update(inputs({ response = program, toolProvider = { load = load } }))
		T.ok(msg.view().queryManager ~= none)
		waitFor(function()
			return calls == 2
		end, "reloaded after provider returns")
		msg.settled()
		for _, err in reported do
			T.ok(not string.find(tostring(err.message), "toolProvider is null", 1, true))
		end
		msg.unmount()
	end)

	it("an initialState echoed back from onStateUpdate keeps the view and the typed state", function()
		local initial: any = { ["$count"] = 3 }
		local msg = createHeadlessRenderer({
			onStateUpdate = function(state)
				initial = Js.clone(state)
			end,
		})
		local function update()
			return msg.update(inputs({ initialState = initial }))
		end
		update()
		local view = msg.view()
		local button = child(msg.tree().root, 1)
		view.triggerAction("Add", nil, button.props.action)
		msg.settled()
		T.eq(initial["$count"], 4)
		update()
		T.ok(msg.view() == view)
		T.eq(child(msg.tree().root, 0).props.text, "Count: 4")
		msg.unmount()
	end)

	it("an initialState with new content is applied again", function()
		local msg = createHeadlessRenderer({})
		msg.update(inputs({ initialState = { form = { f = { value = 1 } } } }))
		msg.update(inputs({ initialState = { form = { f = { value = 2 } } } }))
		T.eq(msg.view().store.get("form"), { f = { value = 2 } })
		msg.unmount()
	end)

	it("a new library starts a new runtime with a fresh store", function()
		local msg = createHeadlessRenderer({})
		msg.update(inputs())
		local first = msg.runtime()
		local button = child(msg.tree().root, 1)
		msg.view().triggerAction("Add", nil, button.props.action)
		msg.settled()
		T.eq(child(msg.tree().root, 0).props.text, "Count: 1")
		msg.update(inputs({ library = makeLibrary() }))
		T.ok(msg.runtime() ~= first)
		T.eq(child(msg.tree().root, 0).props.text, "Count: 0")
		msg.unmount()
	end)

	it("a render error set before the commit never mixes with the previous frame's errors", function()
		local lists: { any } = {}
		local rt = create({
			onError = function(errors)
				table.insert(lists, listOfCodes(errors))
			end,
		})
		rt.render('root = Stack([Nope("x")])', false)
		rt.mount()
		T.ok(not listContains(lists[#lists], "render-error"))
		T.ok(#lists[#lists] > 0)
		local aCodes = clone(lists[#lists])

		rt.render(COUNTER, false)
		rt.setRenderError({}, { component = "Text", error = Js.Error("boom") })
		flush()
		rt.commit()

		for _, list in lists do
			local mixed = listContains(list, "render-error")
			if mixed then
				local hasOld = false
				for _, code in aCodes do
					if listContains(list, code) then
						hasOld = true
					end
				end
				mixed = hasOld
			end
			T.ok(not mixed)
		end
		T.eq(lists[#lists], { "render-error" })
		rt.unmount()
	end)

	it(
		"a callback that throws inside mount still attaches the onStateUpdate listener and rethrows",
		function()
			local updates = 0
			local rt = create({
				onStateUpdate = function()
					updates += 1
				end,
				onError = function()
					error(Js.Error("onError failed"), 0)
				end,
			})
			local view = rt.render('$count = 0\nroot = Stack([Nope("x")])', false).view
			T.throws(function()
				rt.mount()
			end, "onError failed")
			view.setFieldValue(nil, nil, "$count", 5, false)
			T.eq(updates, 1)
			rt.unmount()
		end
	)

	it("restored state and declared defaults fire no onStateUpdate: render then mount", function()
		local restored = {
			["$count"] = 3,
			form = { f = { value = 1 } },
		}
		local updates = 0
		local rt = create({
			onStateUpdate = function()
				updates += 1
			end,
		}, {}, restored)
		rt.render(COUNTER, false)
		rt.mount()
		T.eq(updates, 0)
		T.eq(rt.render(COUNTER, false).view.store.get("form"), restored.form)
		rt.render(COUNTER, false).view.setFieldValue("form", "Input", "g", "x", false)
		T.eq(updates, 1)
		rt.unmount()
	end)

	it("restored state and declared defaults fire no onStateUpdate: mount then render", function()
		local restored = {
			["$count"] = 3,
			form = { f = { value = 1 } },
		}
		local updates = 0
		local rt = create({
			onStateUpdate = function()
				updates += 1
			end,
		}, {}, restored)
		rt.mount()
		rt.render(COUNTER, false)
		rt.commit()
		T.eq(updates, 0)
		T.eq(rt.render(COUNTER, false).view.store.get("form"), restored.form)
		rt.render(COUNTER, false).view.setFieldValue("form", "Input", "g", "x", false)
		T.eq(updates, 1)
		rt.unmount()
	end)

	local cloudProgram = table.concat({
		"root = Stack([a, b])",
		'q = Query("sales_total", {}, {n: 0})',
		'r = Query("plain", {}, {n: 0})',
		'a = Text("q=" + q.n)',
		'b = Text("r=" + r.n)',
	}, "\n")
	local function bundle(code: string, endFlag: boolean?): string
		local values = Js.array({
			Js.object({ name = "sales_total", code = code }),
		})
		local endLine = if endFlag == nil or endFlag then "]]>openui:end\n" else ""
		return table.concat({
			"]]>openui:content\n",
			cloudProgram,
			'\n]]>openui:scripts {"count":1}\n',
			Json.encode(values),
			"\n",
			endLine,
		})
	end

	it("a script revision change refetches the query that uses the script, not the others", function()
		local salesCalls = 0
		local plainCalls = 0
		local toolProvider = {
			sales_total = function()
				salesCalls += 1
				return { n = 1 }
			end,
			plain = function()
				plainCalls += 1
				return { n = 2 }
			end,
		}
		local msg = createHeadlessRenderer({})
		msg.update(inputs({ response = bundle("async () => 1"), toolProvider = toolProvider }))
		waitFor(function()
			return child(msg.tree().root, 1).props.text == "r=2"
		end, "initial bundle queries")
		T.eq(salesCalls, 1)
		msg.update(inputs({ response = bundle("async () => 2"), toolProvider = toolProvider }))
		waitFor(function()
			return salesCalls == 2
		end, "script query refetched")
		msg.settled()
		T.eq(plainCalls, 1)
		msg.unmount()
	end)

	it("isQueryLoading is true while a framed bundle with queries streams", function()
		local msg = createHeadlessRenderer({})
		local toolProvider = {
			sales_total = function()
				return { n = 1 }
			end,
			plain = function()
				return { n = 2 }
			end,
		}
		local streaming = msg.update(inputs({
			response = bundle("async () => 1", false),
			isStreaming = true,
			toolProvider = toolProvider,
		}))
		T.ok(streaming.isQueryLoading)
		local bare = createHeadlessRenderer({})
		local bareTree =
			bare.update(inputs({ response = cloudProgram, isStreaming = true, toolProvider = toolProvider }))
		T.ok(not bareTree.isQueryLoading)
		msg.unmount()
		bare.unmount()
	end)

	it("triggerAction and retry do nothing while the bundle is blocked", function()
		local fail = true
		local salesCalls = 0
		local sales_total = function()
			salesCalls += 1
			if fail then
				error(Js.Error("down"), 0)
			end
			return { n = 1 }
		end
		local plain = function()
			return { n = 2 }
		end
		local actions = 0
		local msg = createHeadlessRenderer({
			onAction = function()
				actions += 1
			end,
			onError = function() end,
		})
		local toolProvider = { sales_total = sales_total, plain = plain }
		msg.update(inputs({ response = bundle("async () => 1"), toolProvider = toolProvider }))
		waitFor(function()
			return #msg.tree().queryErrors == 1
		end, "initial bundle error")
		fail = false

		msg.update(inputs({
			response = bundle("async () => 1", false),
			isStreaming = true,
			toolProvider = toolProvider,
		}))
		msg.view().triggerAction("hi")
		msg.runtime().retry()
		flush()
		T.eq(actions, 0)
		T.eq(salesCalls, 1)

		msg.update(inputs({ response = bundle("async () => 1"), toolProvider = toolProvider }))
		msg.view().triggerAction("hi")
		T.eq(actions, 1)
		msg.runtime().retry()
		waitFor(function()
			return salesCalls == 2
		end, "retry after bundle completes")
		msg.unmount()
	end)
end
