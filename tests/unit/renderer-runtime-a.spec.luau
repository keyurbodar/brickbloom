local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Memo = require("../../src/OpenUI/lang/runtime/renderer/memo")
local Functions = require("../../src/OpenUI/lang/runtime/renderer/functions")
local State = require("../../src/OpenUI/lang/runtime/renderer/state")
local Tools = require("../../src/OpenUI/lang/runtime/renderer/tools")
local Actions = require("../../src/OpenUI/lang/runtime/renderer/actions")
local Response = require("../../src/OpenUI/lang/runtime/renderer/response")
local Store = require("../../src/OpenUI/lang/runtime/store")

local parseResponseBundle = Response.parseResponseBundle

local program = '```openui-lang\nroot = Text("Hello")\n```\n'
-- The newline before a marker line is not part of the program (spec 7.2).
local body = string.sub(program, 1, #program - 1)
local script = { name = "sales_total", code = "async ({ tools }) => tools.get_sales({})" }

local function scriptsSection(values: any, count: any?): string
	local countValue = if count == nil then 1 else count
	return "]]>openui:scripts "
		.. Json.encode(Js.object({ count = countValue }))
		.. "\n"
		.. Json.encode(values)
		.. "\n"
end

local function trimEnd(s: string): string
	return (string.gsub(s, "%s+$", ""))
end

local function replaceNewlines(s: string): string
	return (string.gsub(s, "\n", "\r\n"))
end

local function expectNoError(bundle: any, label: string?)
	T.eq(bundle.error, nil, (label or "") .. " error")
end

local function match(actual: any, expected: any, label: string?)
	for key, value in expected do
		T.eq(actual[key], value, (label or "") .. "." .. tostring(key))
	end
end

local function copy(t: any): any
	return Js.clone(t)
end

local function newRecordingStore()
	local values = {}
	local sets = {}
	local store = {
		set = function(name: string, value: any, options: any?)
			table.insert(sets, { name = name, value = value, options = options })
			values[name] = value
		end,
		get = function(name: string)
			return values[name]
		end,
	}
	return store, sets, values
end

return function(it)
	-- ─── memo.ts ──────────────────────────────────────────────────────────────

	it("memo slot computes once while dependencies are Object.is-equal", function()
		local slot = Memo.slot()
		local computes = 0
		local function compute(v: string)
			computes += 1
			return { value = v }
		end
		local first = slot({ "a", 1 }, function()
			return compute("one")
		end)
		local second = slot({ "a", 1 }, function()
			error("should not recompute")
		end)
		T.ok(second == first)
		T.eq(computes, 1)
		local third = slot({ "a", 2 }, function()
			return compute("two")
		end)
		T.ok(third ~= first)
		T.eq((third :: any).value, "two")
		T.eq(computes, 2)

		local nanSlot = Memo.slot()
		local nanComputes = 0
		nanSlot({ 0 / 0 }, function()
			nanComputes += 1
			return "nan"
		end)
		nanSlot({ 0 / 0 }, function()
			nanComputes += 1
			return "nan2"
		end)
		T.eq(nanComputes, 1)
	end)

	it("memo step runs when its key changes and records the key before running", function()
		local step = Memo.step()
		local runs = {}
		step({ "a" }, function()
			table.insert(runs, 1)
		end)
		step({ "a" }, function()
			table.insert(runs, 2)
		end)
		T.eq(#runs, 1)
		local ok = pcall(function()
			step({ "b" }, function()
				error("boom", 0)
			end)
		end)
		T.ok(not ok)
		-- A step that threw is not retried with the same key.
		step({ "b" }, function()
			table.insert(runs, 3)
		end)
		T.eq(#runs, 1)
		step({ "c" }, function()
			table.insert(runs, 4)
		end)
		T.eq(#runs, 2)
		T.eq(runs[2], 4)
	end)

	-- ─── functions.ts ─────────────────────────────────────────────────────────

	it("libraryFunctions attaches implementation functions to schema entries", function()
		local fn = function(args: any)
			return args
		end
		local percentSchema = Js.ordered({
			description = "Percent",
			params = Js.object({ properties = Js.object({}) }),
			returns = Js.object({ type = "string" }),
		}, { "description", "params", "returns" })
		local schema = Js.object({
			functions = Js.ordered({
				Percent = percentSchema,
				Missing = Js.object({ params = Js.object({}) }),
			}, { "Percent", "Missing" }),
		})
		local result = Functions.libraryFunctions(schema, {
			Percent = { fn = fn },
			Missing = {},
			Extra = { fn = fn },
		})
		T.eq(Js.keys(result), { "Percent" })
		T.ok(result.Percent ~= percentSchema)
		T.eq(result.Percent.description, "Percent")
		T.eq(result.Percent.params, percentSchema.params)
		T.eq(result.Percent.fn, fn)
		T.eq(next(Functions.libraryFunctions(schema, nil)), nil)
		T.eq(Js.keys(Functions.libraryFunctions(Js.object({}), nil)), {})
	end)

	-- ─── state.ts ─────────────────────────────────────────────────────────────

	it("unwrapFieldValue unwraps wrappers and leaves other values alone", function()
		T.eq(State.unwrapFieldValue(Js.object({ value = "x", componentType = "input" })), "x")
		T.eq(State.unwrapFieldValue(Js.object({ value = false, label = "a" })), false)
		local other = Js.object({ label = "a" })
		T.ok(State.unwrapFieldValue(other) == other)
		local arr = Js.array({ 1, 2 })
		T.ok(State.unwrapFieldValue(arr) == arr)
		T.eq(State.unwrapFieldValue(nil), nil)
	end)

	it("createFieldAccess reads and writes field state and form payloads", function()
		local store = Store.createStore()
		local updates = {}
		local listener: any = function(state: any)
			table.insert(updates, state)
		end
		local fields = State.createFieldAccess(store, function()
			return listener
		end)
		T.eq(fields.getFieldValue(nil, "$x"), nil)

		fields.setFieldValue(nil, nil, "$x", 5)
		T.eq(fields.getFieldValue(nil, "$x"), 5)
		T.eq(#updates, 1)
		T.eq(updates[1]["$x"], { value = 5 })
		T.eq(store.get("$x").componentType, nil)

		fields.setFieldValue(nil, nil, "$x", 6, false)
		T.eq(fields.getFieldValue(nil, "$x"), 6)
		T.eq(#updates, 1)

		local seen: any = nil
		listener = function(state: any)
			seen = state
		end
		fields.setFieldValue(nil, nil, "$x", 7)
		T.eq(seen["$x"], { value = 7 })

		-- A value of undefined (nil) still unwraps to nil.
		fields.setFieldValue(nil, nil, "empty", nil, false)
		T.eq(fields.getFieldValue(nil, "empty"), nil)

		fields.setFieldValue("contact", "input", "email", "a@b.co", false)
		T.eq(fields.getFieldValue("contact", "email"), "a@b.co")
		local form = store.get("contact")
		T.eq(form.email.value, "a@b.co")
		T.eq(form.email.componentType, "input")

		fields.setFieldValue("contact", "input", "name", "Ada", false)
		form = store.get("contact")
		T.eq(form.email.value, "a@b.co")
		T.eq(form.name.value, "Ada")
		T.eq(Js.keys(form), { "email", "name" })

		local payload = fields.getFormPayload("contact")
		T.eq(payload.contact.email.value, "a@b.co")
		T.eq(payload.contact.name.value, "Ada")
		local snapshot = fields.getFormPayload(nil)
		T.eq(snapshot.contact.name.value, "Ada")
		T.ok(fields.getFormPayload("missing") == snapshot)

		store.set("arr", Js.array({ 1, 2 }))
		T.eq(fields.getFieldValue("arr", "email"), nil)
		T.ok(fields.getFormPayload("arr") == store.getSnapshot())
	end)

	it("createApplyDefault writes defaults only when unblocked, absent and defined", function()
		local calls = {}
		local function setFieldValue(
			formName: any,
			componentType: any,
			name: string,
			value: any,
			shouldTrigger: any?
		)
			table.insert(calls, {
				formName = formName,
				componentType = componentType,
				name = name,
				value = value,
				shouldTrigger = shouldTrigger,
			})
		end
		local streaming = State.createApplyDefault(true, setFieldValue)
		streaming({
			formName = "f",
			componentType = "Input",
			name = "x",
			existingValue = nil,
			defaultValue = "d",
		})
		T.eq(#calls, 0)

		local apply = State.createApplyDefault(false, setFieldValue)
		apply({
			formName = "f",
			componentType = "Input",
			name = "x",
			existingValue = nil,
			defaultValue = "d",
		})
		T.eq(#calls, 1)
		T.eq(calls[1].formName, "f")
		T.eq(calls[1].componentType, "Input")
		T.eq(calls[1].name, "x")
		T.eq(calls[1].value, "d")
		T.eq(calls[1].shouldTrigger, false)

		apply({
			formName = "f",
			componentType = "Input",
			name = "x",
			existingValue = "d",
			defaultValue = "e",
		})
		T.eq(#calls, 1)
		apply({
			formName = "f",
			componentType = "Input",
			name = "x",
			existingValue = nil,
			defaultValue = nil,
		})
		T.eq(#calls, 1)

		apply({
			name = "n",
			existingValue = nil,
			defaultValue = 0,
			shouldTriggerSaveCallback = true,
		})
		T.eq(#calls, 2)
		T.eq(calls[2].value, 0)
		T.eq(calls[2].shouldTrigger, true)

		apply({ name = "nullDefault", existingValue = nil, defaultValue = Js.null })
		T.eq(#calls, 3)
		T.ok(calls[3].value == Js.null)
	end)

	it("createStoreLifecycle restores state without notifying and dedupes initialization", function()
		local inner = Store.createStore()
		local directSets = {}
		local initCalls = {}
		local store = {
			get = function(name: string)
				return inner.get(name)
			end,
			set = function(name: string, value: any, options: any?)
				table.insert(directSets, { name = name, value = value, options = options })
				inner.set(name, value, options)
			end,
			subscribe = function(listener: () -> ())
				return inner.subscribe(listener)
			end,
			getSnapshot = function()
				return inner.getSnapshot()
			end,
			initialize = function(defaults: any, persisted: any)
				table.insert(initCalls, { defaults = defaults, persisted = persisted })
				inner.initialize(defaults, persisted)
			end,
		}
		local lifecycle = State.createStoreLifecycle()
		local updates = {}
		lifecycle.listen(store, function()
			return function(state: any)
				table.insert(updates, state)
			end
		end)

		-- Both nil: nothing happens.
		lifecycle.initialize(store, nil, nil)
		T.eq(#directSets, 0)
		T.eq(#initCalls, 0)

		local declarations = Js.object({ ["$count"] = 0, ["$title"] = "" })
		local initialState = Js.object({
			["$count"] = 3,
			form = Js.object({ f = Js.object({ value = 1 }) }),
		})
		lifecycle.initialize(store, declarations, initialState)
		T.eq(#directSets, 1)
		T.eq(directSets[1].name, "form")
		T.eq(directSets[1].value, initialState.form)
		T.eq(#initCalls, 1)
		T.eq(initCalls[1].defaults, declarations)
		T.eq(initCalls[1].persisted, { ["$count"] = 3 })
		T.eq(#updates, 0)
		T.eq(store.get("$count"), 3)
		T.eq(store.get("$title"), "")
		T.eq(store.get("form"), initialState.form)

		-- Same declarations and initialState content: no re-apply.
		lifecycle.initialize(
			store,
			Js.object({ ["$count"] = 0, ["$title"] = "" }),
			Js.object({ ["$count"] = 3, form = Js.object({ f = Js.object({ value = 1 }) }) })
		)
		T.eq(#directSets, 1)
		T.eq(#initCalls, 1)
		T.eq(#updates, 0)

		-- A new initialState is applied while initializing, so still no onStateUpdate.
		lifecycle.initialize(
			store,
			declarations,
			Js.object({ ["$count"] = 7, form = Js.object({ f = Js.object({ value = 2 }) }) })
		)
		T.eq(store.get("$count"), 7)
		T.eq(store.getSnapshot().form.f.value, 2)
		T.eq(#updates, 0)

		-- A user write notifies once with the new snapshot.
		store.set("form", Js.object({ f = Js.object({ value = 3 }) }))
		T.eq(#updates, 1)
		T.eq(updates[1].form.f.value, 3)
	end)

	it("createStoreLifecycle listen ignores unchanged snapshots and unsubscribes", function()
		local store = Store.createStore()
		local lifecycle = State.createStoreLifecycle()
		local updates = 0
		local unsubscribe = lifecycle.listen(store, function()
			return function()
				updates += 1
			end
		end)
		store.set("x", 1)
		T.eq(updates, 1)
		unsubscribe()
		store.set("x", 2)
		T.eq(updates, 1)

		local silent = State.createStoreLifecycle()
		local silentCalls = 0
		silent.listen(store, function()
			return nil
		end)
		store.set("x", 3) -- no error and no callback
		T.eq(silentCalls, 0)
	end)

	-- ─── tools.ts ─────────────────────────────────────────────────────────────

	it("createToolProvider reads the provider live and reports missing tools", function()
		local current: any = nil
		local provider = Tools.createToolProvider(function()
			return current
		end)
		local callTool = provider.callTool
		local function expectError(fn: () -> any)
			local ok, err = pcall(fn)
			T.ok(not ok, "expected an error")
			return err, Js.errorMessage(err)
		end

		local _, message = expectError(function()
			return callTool("load", {})
		end)
		T.eq(message, "[openui] toolProvider is null")
		current = Js.null
		local _, nullMessage = expectError(function()
			return callTool("load", {})
		end)
		T.eq(nullMessage, "[openui] toolProvider is null")

		local receivedArgs: any = nil
		current = {
			load = function(args: any)
				receivedArgs = args
				return { n = 1 }
			end,
		}
		local args = Js.object({ id = 7 })
		T.eq(callTool("load", args), { n = 1 })
		T.ok(receivedArgs == args)

		-- A map updated in place is read at call time.
		current.load = function(args: any)
			return { n = 2 }
		end
		T.eq(callTool("load", args).n, 2)

		local err, missingMessage = expectError(function()
			return callTool("nope", {})
		end)
		T.eq(missingMessage, '[openui] No handler for tool "nope". Available: load')
		T.eq(err.name, "ToolNotFoundError")
		T.eq(err.toolName, "nope")
		T.eq(err.availableTools, { "load" })

		current = {}
		local _, emptyMessage = expectError(function()
			return callTool("nope", {})
		end)
		T.eq(emptyMessage, '[openui] No handler for tool "nope". Available: (none)')
	end)

	it("createToolProvider wraps MCP clients with extractToolResult", function()
		local current: any = nil
		local provider = Tools.createToolProvider(function()
			return current
		end)
		local callTool = provider.callTool
		local mcpCalls = {}
		current = {
			callTool = function(params: any)
				table.insert(mcpCalls, params)
				return {
					structuredContent = Js.object({ ok = true }),
					content = Js.array({ Js.object({ type = "text", text = "ignored" }) }),
				}
			end,
		}
		local args = Js.object({ q = "hi" })
		T.eq(callTool("mcp_tool", args), { ok = true })
		T.eq(#mcpCalls, 1)
		T.eq(mcpCalls[1].name, "mcp_tool")
		T.ok(mcpCalls[1].arguments == args)

		current = {
			callTool = function()
				return {
					content = Js.array({ Js.object({ type = "text", text = '{"x":1}' }) }),
				}
			end,
		}
		T.eq(callTool("json_text", {}), { x = 1 })

		current = {
			callTool = function()
				return {
					content = Js.array({ Js.object({ type = "text", text = "plain text" }) }),
				}
			end,
		}
		T.eq(callTool("plain_text", {}), "plain text")

		current = {
			callTool = function()
				return {
					isError = true,
					content = Js.array({ Js.object({ type = "text", text = "boom" }) }),
				}
			end,
		}
		local ok, err = pcall(function()
			return callTool("failing", {})
		end)
		T.ok(not ok)
		T.eq(Js.errorMessage(err), "MCP tool error: boom")
		T.eq(err.name, "McpToolError")
		T.eq(err.toolErrorText, "boom")
	end)

	-- ─── actions.ts ───────────────────────────────────────────────────────────

	it("createTriggerAction handles legacy action configs and defaults", function()
		local events = {}
		local payloadCalls = 0
		local handler: any = function(event: any)
			table.insert(events, event)
		end
		local payload = Js.object({ note = "x" })
		local trigger = Actions.createTriggerAction({
			bundleBlocked = false,
			queryManager = {},
			evaluationContext = {},
			store = {},
			actions = { Copy = false },
			getFormPayload = function()
				payloadCalls += 1
				return payload
			end,
			onAction = function()
				return handler
			end,
			getParseResult = function()
				return nil
			end,
		})

		local legacy = {
			type = "",
			params = Js.object({ a = 1 }),
			url = "https://openui.com",
			context = Js.object({ k = 2 }),
		}
		trigger("Hello", "form", legacy)
		T.eq(#events, 1)
		T.eq(events[1].type, "continue_conversation")
		T.eq(events[1].humanFriendlyMessage, "Hello")
		T.eq(events[1].params.a, 1)
		T.eq(events[1].params.url, "https://openui.com")
		T.eq(events[1].params.context, { k = 2 })
		T.eq(events[1].formState, payload)
		T.eq(events[1].formName, "form")
		T.eq(legacy.params.url, nil)

		-- Falsy v0.1 url/context are not copied.
		trigger("Falsey", nil, { type = "CustomType", context = 0, url = "" })
		T.eq(#events, 2)
		T.eq(events[2].type, "CustomType")
		T.eq(events[2].params.context, nil)
		T.eq(events[2].params.url, nil)

		-- A legacy object cannot pose as a custom action.
		trigger("Copy", nil, { type = "Copy" })
		T.eq(#events, 2)

		-- Nothing: ContinueConversation with the label and empty params.
		trigger("Label", nil, nil)
		T.eq(#events, 3)
		T.eq(events[3].type, "continue_conversation")
		T.eq(events[3].humanFriendlyMessage, "Label")
		T.eq(events[3].params, {})
		T.eq(events[3].formState, payload)
		T.eq(events[3].formName, nil)

		-- No handler: no event and getFormPayload is not evaluated for the default path.
		handler = nil
		local before = payloadCalls
		trigger("NoHandler", nil, nil)
		T.eq(payloadCalls, before)
	end)

	it("createTriggerAction does nothing while the bundle is blocked", function()
		local calls = 0
		local trigger = Actions.createTriggerAction({
			bundleBlocked = true,
			queryManager = {},
			evaluationContext = {},
			store = {},
			actions = nil,
			getFormPayload = function()
				calls += 1
				return Js.object({})
			end,
			onAction = function()
				calls += 1
				return function() end
			end,
			getParseResult = function()
				return nil
			end,
		})
		trigger("hi", nil, nil)
		trigger("hi", nil, { steps = {} })
		T.eq(calls, 0)
	end)

	it("createTriggerAction runs action plan steps sequentially", function()
		local events = {}
		local store, sets, values = newRecordingStore()
		local payloadCalls = 0
		local parseResult: any = {
			stateDeclarations = { ["$x"] = "A", ["$y"] = 0 },
			mutationStatements = {},
		}
		local trigger = Actions.createTriggerAction({
			bundleBlocked = false,
			queryManager = {},
			evaluationContext = {
				getState = function(name: string)
					return values[name]
				end,
				resolveRef = function()
					return nil
				end,
			},
			store = store,
			actions = nil,
			getFormPayload = function()
				payloadCalls += 1
				local snapshot = Js.object({})
				for k, v in values do
					snapshot[k] = v
				end
				return snapshot
			end,
			onAction = function()
				return function(event: any)
					table.insert(events, event)
				end
			end,
			getParseResult = function()
				return parseResult
			end,
		})

		local plan = {
			steps = {
				{ type = "set", target = "$x", valueAST = { k = "Str", v = "new" } },
				{ type = "continue_conversation", message = "done", context = { a = 1 } },
				{ type = "open_url", url = "https://openui.com" },
				{ type = "custom_action", name = "Copy", params = { text = "hi" } },
				{ type = "continue_conversation", message = "zero", context = 0 },
				{ type = "continue_conversation", message = "null", context = Js.null },
				{ type = "reset", targets = { "$x", "$y", "$missing" } },
				{ type = "continue_conversation", message = "after" },
			},
		}
		trigger("clicked", "contact", plan)

		T.eq(#events, 6)
		T.eq(events[1].type, "continue_conversation")
		T.eq(events[1].humanFriendlyMessage, "done")
		T.eq(events[1].params, { context = { a = 1 } })
		T.eq(events[1].formState["$x"], "new")
		T.eq(events[1].formName, "contact")

		T.eq(events[2].type, "open_url")
		T.eq(events[2].humanFriendlyMessage, "")
		T.eq(events[2].params, { url = "https://openui.com" })

		T.eq(events[3].type, "Copy")
		T.eq(events[3].humanFriendlyMessage, "")
		T.eq(events[3].params, { text = "hi" })

		T.eq(events[4].type, "continue_conversation")
		T.eq(events[4].humanFriendlyMessage, "zero")
		T.eq(events[4].params.context, 0)

		T.eq(events[5].type, "continue_conversation")
		T.eq(events[5].humanFriendlyMessage, "null")
		T.ok(events[5].params.context == Js.null)

		T.eq(events[6].type, "continue_conversation")
		T.eq(events[6].humanFriendlyMessage, "after")

		-- Set then Reset: store writes in order; reset uses declared defaults or Js.null.
		T.eq(#sets, 4)
		T.eq(sets[1].name, "$x")
		T.eq(sets[1].value, "new")
		T.eq(sets[1].options, nil)
		T.eq(sets[2].name, "$x")
		T.eq(sets[2].value, "A")
		T.eq(sets[2].options, { pristine = true })
		T.eq(sets[3].name, "$y")
		T.eq(sets[3].value, 0)
		T.eq(sets[4].name, "$missing")
		T.ok(sets[4].value == Js.null)
		T.eq(sets[4].options, { pristine = true })
		T.eq(events[6].formState["$x"], "A")
		T.eq(payloadCalls, 6)

		-- An empty plan is a no-op, not the default ContinueConversation.
		local countBefore = #events
		trigger("empty", nil, { steps = {} })
		T.eq(#events, countBefore)

		-- Reset with no parse result falls back to Js.null.
		parseResult = Js.null
		sets = {}
		store, sets = newRecordingStore()
		local trigger2 = Actions.createTriggerAction({
			bundleBlocked = false,
			queryManager = {},
			evaluationContext = {},
			store = store,
			actions = nil,
			getFormPayload = function()
				return Js.object({})
			end,
			onAction = function()
				return nil
			end,
			getParseResult = function()
				return parseResult
			end,
		})
		trigger2("reset", nil, { steps = { { type = "reset", targets = { "$z" } } } })
		T.eq(#sets, 1)
		T.ok(sets[1].value == Js.null)
	end)

	it("createTriggerAction Run steps fire mutations, invalidate queries and halt on failure", function()
		local events = {}
		local invalidations = {}
		local mutations = {}
		local mutationResult = true
		local parseResult: any = {
			stateDeclarations = {},
			mutationStatements = {
				{
					statementId = "m1",
					argsAST = {
						k = "Obj",
						entries = Js.array({
							Js.array({ "title", { k = "Str", v = "Bug" } }),
						}),
					},
				},
				{ statementId = "m2" },
			},
		}
		local queryManager = {
			fireMutation = function(statementId: string, args: any)
				table.insert(mutations, { statementId = statementId, args = args })
				return mutationResult
			end,
			invalidate = function(statementIds: any)
				table.insert(invalidations, statementIds)
			end,
		}
		local trigger = Actions.createTriggerAction({
			bundleBlocked = false,
			queryManager = queryManager,
			evaluationContext = {
				getState = function()
					return nil
				end,
				resolveRef = function()
					return nil
				end,
			},
			store = { set = function() end },
			actions = nil,
			getFormPayload = function()
				return Js.object({})
			end,
			onAction = function()
				return function(event: any)
					table.insert(events, event)
				end
			end,
			getParseResult = function()
				return parseResult
			end,
		})

		trigger("go", nil, {
			steps = {
				{ type = "run", statementId = "m1", refType = "mutation" },
				{ type = "continue_conversation", message = "Created" },
			},
		})
		T.eq(#mutations, 1)
		T.eq(mutations[1].statementId, "m1")
		T.eq(mutations[1].args, { title = "Bug" })
		T.eq(#events, 1)
		T.eq(events[1].humanFriendlyMessage, "Created")

		-- Missing argsAST passes an empty object.
		trigger("go", nil, {
			steps = { { type = "run", statementId = "m2", refType = "mutation" } },
		})
		T.eq(#mutations, 2)
		T.eq(mutations[2].args, {})

		-- Unknown statement and no parse result also pass an empty object.
		parseResult = Js.null
		trigger("go", nil, {
			steps = { { type = "run", statementId = "missing", refType = "mutation" } },
		})
		T.eq(#mutations, 3)
		T.eq(mutations[3].args, {})

		-- A failed mutation halts the remaining steps.
		parseResult = {
			stateDeclarations = {},
			mutationStatements = { { statementId = "m1" } },
		}
		mutationResult = false
		local eventsBefore = #events
		trigger("go", nil, {
			steps = {
				{ type = "run", statementId = "m1", refType = "mutation" },
				{ type = "continue_conversation", message = "not reached" },
			},
		})
		T.eq(#events, eventsBefore)

		-- Query runs invalidate instead of firing a mutation.
		mutationResult = true
		trigger("go", nil, {
			steps = {
				{ type = "run", statementId = "q1", refType = "query" },
				{ type = "continue_conversation", message = "reloaded" },
			},
		})
		T.eq(#invalidations, 1)
		T.eq(#invalidations[1], 1)
		T.eq(invalidations[1][1], "q1")
		T.eq(events[#events].humanFriendlyMessage, "reloaded")
	end)

	-- ─── response.ts ──────────────────────────────────────────────────────────

	it("parseResponseBundle preserves unframed responses", function()
		local cases = {
			{ response = nil, expected = "" },
			{ response = "", expected = "" },
			{ response = "  \n", expected = "  \n" },
			{ response = 'root = Text("Hello")', expected = 'root = Text("Hello")' },
			{ response = program, expected = program },
		}
		for _, case in cases do
			for _, streaming in { false, true } do
				local bundle = parseResponseBundle(case.response, streaming)
				match(bundle, {
					program = case.expected,
					scripts = {},
					complete = true,
					isBundle = false,
				})
				expectNoError(bundle)
			end
		end
	end)

	it("parseResponseBundle separates the program from its envelope", function()
		local response = " \n]]>openui:content?v=2&name=Sales+%26+Growth+%E2%82%AC\n"
			.. program
			.. "]]>openui:end\n"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = body,
			scripts = {},
			complete = true,
			isBundle = true,
		})
		expectNoError(bundle)

		local noScripts = parseResponseBundle("]]>openui:content\n" .. program .. "]]>openui:end", false)
		match(noScripts, { program = body, complete = true })
		expectNoError(noScripts)
	end)

	it("parseResponseBundle handles Windows line endings", function()
		local response = "]]>openui:content?name=Sales\r\n"
			.. replaceNewlines(program)
			.. replaceNewlines(scriptsSection(Js.array({ script })))
			.. "]]>openui:end\r\n"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = replaceNewlines(body),
			scripts = { sales_total = true },
			complete = true,
		})
		expectNoError(bundle)
	end)

	it("parseResponseBundle uses the latest content section without retaining old scripts", function()
		local previous = "]]>openui:content?name=Previous\n"
			.. program
			.. scriptsSection(Js.array({ script }))
			.. "]]>openui:end\n"
		local replacement = 'root = Text("Updated")\n'
		local response = previous .. "]]>openui:content\n" .. replacement .. "]]>openui:end"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = trimEnd(replacement),
			scripts = {},
			complete = true,
			isBundle = true,
		})
		expectNoError(bundle)
	end)

	it("parseResponseBundle extracts script names without their definitions", function()
		local values = Js.array({
			script,
			{ name = "save_sales", code = "async () => null" },
		})
		local response = "]]>openui:content\n" .. program .. scriptsSection(values, 2) .. "]]>openui:end"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = body,
			scripts = { sales_total = true, save_sales = true },
			complete = true,
		})
		expectNoError(bundle)
		T.ok(type(bundle.scriptRevision) == "string")
		T.ok(string.find(bundle.scriptRevision :: string, '"name":"sales_total"', 1, true) ~= nil)

		local empty = parseResponseBundle(
			"]]>openui:content\n" .. program .. scriptsSection(Js.array({}), 0) .. "]]>openui:end",
			false
		)
		match(empty, {
			scripts = {},
			complete = true,
		})
		expectNoError(empty)
		T.eq(empty.scriptRevision, nil)

		local revisionA = bundle.scriptRevision
		local changedValues = Js.array({
			script,
			{ name = "save_sales", code = "async () => false" },
		})
		local changed = parseResponseBundle(
			"]]>openui:content\n" .. program .. scriptsSection(changedValues, 2) .. "]]>openui:end",
			false
		)
		T.ok(changed.scriptRevision ~= revisionA)
		local reordered = parseResponseBundle("]]>openui:content\n" .. program .. scriptsSection(
			Js.array({
				{ name = "save_sales", code = "async () => null" },
				script,
			}),
			2
		) .. "]]>openui:end", false)
		T.eq(reordered.scriptRevision, revisionA)
	end)

	it("parseResponseBundle accepts legacy script bundles with or without an end marker", function()
		for _, endMarker in { "", "]]>openui:end" } do
			local response = program .. scriptsSection(Js.array({ script })) .. endMarker
			local bundle = parseResponseBundle(response, false)
			match(bundle, {
				program = body,
				isBundle = true,
				scripts = { sales_total = true },
				complete = true,
			})
			expectNoError(bundle)
		end
	end)

	it("parseResponseBundle rejects invalid script sections after streaming finishes", function()
		local nonStringName = copy(script)
		nonStringName.name = 42
		local nonStringCode = copy(script)
		nonStringCode.code = 42
		local emptyName = copy(script)
		emptyName.name = ""
		local missingName = { code = "async () => null" }
		local missingCode = { name = "sales_total" }
		local cases = {
			{ label = "non-array payload", values = {}, count = 1 },
			{ label = "null payload", values = Js.null, count = 1 },
			{ label = "mismatched count", values = Js.array({ script }), count = 2 },
			{ label = "string count", values = Js.array({ script }), count = "1" },
			{ label = "fractional count", values = Js.array({ script }), count = 1.5 },
			{ label = "negative count", values = Js.array({}), count = -1 },
			{ label = "null entry", values = Js.array({ Js.null }), count = 1 },
			{ label = "missing name", values = Js.array({ missingName }), count = 1 },
			{ label = "empty name", values = Js.array({ emptyName }), count = 1 },
			{ label = "non-string name", values = Js.array({ nonStringName }), count = 1 },
			{ label = "missing code", values = Js.array({ missingCode }), count = 1 },
			{ label = "non-string code", values = Js.array({ nonStringCode }), count = 1 },
			{ label = "duplicate names", values = Js.array({ script, script }), count = 2 },
		}
		for _, case in cases do
			local response = "]]>openui:content\n"
				.. program
				.. scriptsSection(case.values, case.count)
				.. "]]>openui:end"
			local finished = parseResponseBundle(response, false)
			match(finished, {
				program = body,
				complete = false,
				error = "Invalid scripts bundle",
			}, case.label)
			local streaming = parseResponseBundle(response, true)
			match(streaming, {
				program = body,
				complete = false,
			}, case.label)
			T.eq(streaming.error, nil, case.label .. " streaming error")
		end
	end)

	it("parseResponseBundle rejects malformed script JSON", function()
		local sections = {
			"]]>openui:scripts {invalid}\n[]\n",
			']]>openui:scripts {"count":1}\n[{"name":\n',
		}
		for _, section in sections do
			local response = "]]>openui:content\n" .. program .. section .. "]]>openui:end"
			local bundle = parseResponseBundle(response, false)
			match(bundle, {
				program = body,
				complete = false,
				error = "Invalid scripts bundle",
			}, section)
		end
	end)

	it("parseResponseBundle keeps every streamed prefix error-free and progressive", function()
		local header = "]]>openui:content?name=Sales\n"
		local response = header .. program .. scriptsSection(Js.array({ script })) .. "]]>openui:end"
		for length = 1, #response do
			local label = "prefix length " .. tostring(length)
			local parsed = parseResponseBundle(string.sub(response, 1, length), true)
			T.eq(parsed.error, nil, label)
			-- A marker line, the end line included, is held back until its newline or the stream end.
			T.eq(parsed.isBundle, length >= #header, label)
			if parsed.isBundle then
				T.eq(parsed.complete, false, label)
			end
			local visibleLength = math.max(0, math.min(#program, length - #header))
			T.eq(trimEnd(parsed.program), trimEnd(string.sub(program, 1, visibleLength)), label)
		end
		local done = parseResponseBundle(response, false)
		match(done, { complete = true })
		expectNoError(done)
	end)

	it("parseResponseBundle holds back unfinished headers while streaming", function()
		for _, response in { "]]", "]]>openui:content?name=Sales" } do
			local parsed = parseResponseBundle(response, true)
			match(parsed, { program = "" }, response)
			expectNoError(parsed)
		end
		local complete = parseResponseBundle("]]>openui:content?name=Sales", false)
		match(complete, { program = "", complete = true })
		expectNoError(complete)
	end)

	it("parseResponseBundle renders stored messages without an end line", function()
		local tails = {
			"",
			scriptsSection(Js.array({ script })),
			"]]>openui:unknown",
		}
		for _, tail in tails do
			local response = "]]>openui:content\n" .. program .. tail
			local finished = parseResponseBundle(response, false)
			match(finished, {
				program = if tail ~= "" then body else program,
				complete = true,
			}, tail)
			expectNoError(finished)
			-- While streaming, the end line is what finishes a framed response.
			local streaming = parseResponseBundle(response, true)
			match(streaming, { complete = false }, tail)
		end
	end)

	it("parseResponseBundle rejects a scripts line without its JSON", function()
		local response = "]]>openui:content\n" .. program .. "]]>openui:scripts"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = body,
			complete = false,
			error = "Invalid scripts bundle",
		})
	end)

	it("parseResponseBundle preserves literal markers and comments in content", function()
		local contents = {
			'root = Text("]]>openui:scripts")\n',
			"root = Text(']]>openui:end')\n",
			[=[root = Text("An escaped quote: \" and marker: ]]>openui:end")]=] .. "\n",
			[=[root = Text("A trailing backslash: \\")]=] .. "\n",
			'// Ignore "]]>openui:scripts\nroot = Text("Hello")\n',
			'# Ignore \' ]]>openui:end\nroot = Text("Hello")\n',
		}
		for _, content in contents do
			local unframed = parseResponseBundle(content, false)
			match(unframed, {
				program = content,
				isBundle = false,
			}, content)
			expectNoError(unframed)
			local framed = parseResponseBundle("]]>openui:content\n" .. content .. "]]>openui:end", false)
			match(framed, {
				program = trimEnd(content),
				complete = true,
			}, content)
			expectNoError(framed)
		end
	end)

	it("parseResponseBundle does not treat marker text inside script code as an end", function()
		local code = [=[async () => "Escaped quote: \"; ]]>openui:end; ]]>openui:scripts"]=]
		local scriptWithCode = copy(script)
		scriptWithCode.code = code
		local response = "]]>openui:content\n"
			.. program
			.. scriptsSection(Js.array({ scriptWithCode }))
			.. "]]>openui:end"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = body,
			scripts = { sales_total = true },
			complete = true,
		})
		expectNoError(bundle)
	end)

	it("parseResponseBundle reads a content line that starts mid-line after a cut-off attempt", function()
		local header = "]]>openui:content?v=2"
		local response = header
			.. '\nroot = Text("Broken'
			.. header
			.. "\n"
			.. program
			.. scriptsSection(Js.array({ script }))
			.. "]]>openui:end"
		local bundle = parseResponseBundle(response, false)
		match(bundle, {
			program = body,
			scripts = { sales_total = true },
			complete = true,
		})
		expectNoError(bundle)
	end)
end
