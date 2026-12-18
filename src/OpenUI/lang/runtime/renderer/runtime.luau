--!strict
-- Ported from react-lang 1.2.0 hooks/useOpenUIState.ts and Renderer.tsx.
--
-- One runtime per message. It owns every gate (blocked, bundle, streaming) and every lifetime
-- (store, query manager, error list). Views call it; they never branch on its state.
-- `__tests__/headless.ts` is the reference driver.

local Js = require("../../js")
local Task = require("../../task")
local Parser = require("../../parser/parser")
local EvaluateTree = require("../evaluate-tree")
local Evaluator = require("../evaluator")
local QueryManager = require("../queryManager")
local Store = require("../store")
local Actions = require("./actions")
local Errors = require("./errors")
local Functions = require("./functions")
local Memo = require("./memo")
local Response = require("./response")
local State = require("./state")
local Tools = require("./tools")
local Types = require("./types")

type RendererOptions = Types.RendererOptions
type RendererCallbacks = Types.RendererCallbacks
type RendererRuntime = Types.RendererRuntime
type RendererTree = Types.RendererTree
type RendererView = Types.RendererView

local function isNullish(v: any): boolean
	return v == nil or v == Js.null
end

-- Arrays passed to memo slots must not hold nil (JS undefined would leave a hole).
local function dep(v: any): any
	if v == nil then
		return Js.null
	end
	return v
end

local function setHas(setValue: any, key: string): boolean
	if setValue == nil or setValue == Js.null or type(setValue) ~= "table" then
		return false
	end
	return setValue[key] ~= nil and setValue[key] ~= false
end

-- The response's parse: the result, and the parser failure when it crashed.
local function parse(parser: any, bundle: any, isStreaming: boolean): { result: any, parseError: any }
	local parseError: any = Js.null
	if Js.truthy(bundle.error) then
		parseError = Js.object({
			source = "parser",
			code = "parse-failed",
			message = bundle.error,
		})
	end
	if not Js.truthy(bundle.program) then
		return { result = Js.null, parseError = parseError }
	end
	local ok, res = pcall(parser.set, bundle.program, not isStreaming)
	if ok then
		return { result = res, parseError = parseError }
	end
	local msg = Js.errorMessage(res)
	parseError = Js.object({
		source = "parser",
		code = "parse-exception",
		message = `Parser crashed: {msg}`,
		hint = "The response may contain syntax the parser cannot handle",
	})
	return { result = Js.null, parseError = parseError }
end

local function queryErrorsOf(snapshot: any): { any }
	local out = Js.array({}) :: { any }
	local errors = snapshot.__openui_errors
	if errors then
		for _, err in errors do
			if err.source == "query" then
				table.insert(out, err)
			end
		end
	end
	return out
end

local function createRendererRuntime(options: RendererOptions): RendererRuntime
	local taskOption = options.task
	local taskLib: any = if taskOption ~= nil then taskOption else Task
	local function scheduleMicrotask(fn: () -> ())
		taskLib.defer(fn)
	end
	local library = options.library
	local function callbacks(): RendererCallbacks
		local getCallbacks = options.callbacks
		if getCallbacks ~= nil then
			local value = getCallbacks()
			if value ~= nil then
				return value
			end
		end
		return {}
	end
	local function onStateUpdate(): any
		return callbacks().onStateUpdate
	end

	-- Fixed for the runtime's life, as the library is.
	local schema = library.toJSONSchema()
	local parser = Parser.createStreamingParser(schema, library.root)
	local functions = Functions.libraryFunctions(schema, library.functions)
	local store = Store.createStore()
	local fields = State.createFieldAccess(store, onStateUpdate)
	-- One stable adapter that reads the current provider on every call: a new provider object
	-- keeps the query manager and its results.
	local toolProvider = Tools.createToolProvider(function()
		local getProvider = options.toolProvider
		if getProvider ~= nil then
			return getProvider()
		end
		return nil
	end)

	local lifecycle = State.createStoreLifecycle()
	local reporter = Errors.createErrorReporter()
	-- `settled` is the last completed Cloud script revision (kept while an edit streams its base
	-- and patches).
	local settled: { revision: any, names: any } = { revision = Js.null, names = {} }
	local runtimeErrors: { any } = Js.array({}) :: { any }
	local last: any = nil
	-- The latest render's output pair, and the one the last commit acted on.
	local lastOut: any = nil
	local committedOut: any = nil

	local memo: any = {
		bundle = Memo.slot(),
		parsed = Memo.slot(),
		queryManager = Memo.slot(),
		context = Memo.slot(),
		scriptDeps = Memo.slot(),
		trigger = Memo.slot(),
		applyDefault = Memo.slot(),
		view = Memo.slot(),
		evaluated = Memo.slot(),
		queryErrors = Memo.slot(),
		tree = Memo.slot(),
		out = Memo.slot(),
	}

	-- Unmemoized prop evaluation.
	local function evaluateTree(frame: any): any
		local result = frame.result
		if isNullish(result) or (not Js.truthy(result.root) and not Js.truthy(result.rootExpression)) then
			local root = Js.null
			if not isNullish(result) and result.root ~= nil then
				root = result.root
			end
			return { root = root, result = result, runtimeErrors = runtimeErrors }
		end
		-- Fresh errors array each pass — avoids mutating memoized context
		local errors = Js.array({}) :: { any }
		local evalCtx: EvaluateTree.EvalContext =
			{ ctx = frame.view.evaluationContext, library = library, store = store, errors = errors }
		local ok, evaluatedRoot = pcall(EvaluateTree.evaluateRoot, result, evalCtx)
		if ok then
			if evaluatedRoot == nil then
				evaluatedRoot = Js.null
			end
			runtimeErrors = errors
			local nextResult = Js.clone(result)
			nextResult.root = evaluatedRoot
			return { root = evaluatedRoot, result = nextResult, runtimeErrors = runtimeErrors }
		end
		-- Safety net — per-prop catch in evaluateElementProps handles most cases
		local msg = Js.errorMessage(evaluatedRoot)
		table.insert(
			errors,
			Js.object({
				source = "runtime",
				code = "runtime-error",
				message = `Prop evaluation failed: {msg}`,
			})
		)
		runtimeErrors = errors
		local root = result.root
		if root == nil then
			root = Js.null
		end
		return { root = root, result = result, runtimeErrors = runtimeErrors }
	end

	-- The store and query snapshots the last evaluation read, compared again at mount.
	local evaluatedSnapshots: any = nil

	local function evaluateFrame(frame: any): any
		local queryManager = frame.view.queryManager
		local evaluationContext = frame.view.evaluationContext
		local snapshot = queryManager.getSnapshot()
		local storeSnapshot = store.getSnapshot()
		evaluatedSnapshots = { store = storeSnapshot, queries = snapshot }
		local evaluated = memo.evaluated(
			{ dep(frame.result), evaluationContext, storeSnapshot, snapshot },
			function()
				return evaluateTree(frame)
			end
		)
		local queryStatements = if not isNullish(frame.result) and frame.result.queryStatements
			then frame.result.queryStatements
			else nil
		local statementCount = if queryStatements then #queryStatements else 0
		local isQueryLoading = #snapshot.__openui_loading > 0
			or (Js.truthy(frame.inputStreaming) and Js.truthy(frame.bundleBlocked) and statementCount > 0)
		local queryErrors = memo.queryErrors({ snapshot }, function()
			return queryErrorsOf(snapshot)
		end)
		local tree = memo.tree({ evaluated, isQueryLoading, queryErrors }, function()
			return {
				root = evaluated.root,
				isQueryLoading = isQueryLoading,
				queryErrors = queryErrors,
			}
		end)
		return { evaluated = evaluated, tree = tree, snapshot = snapshot }
	end

	-- ─── render: one memo slot per part (react-lang 1.2's dependency lists) ───

	local function render(response: string?, isStreaming: boolean): { view: RendererView, tree: RendererTree }
		local bundle = memo.bundle({ dep(response), isStreaming }, function()
			return Response.parseResponseBundle(response, isStreaming)
		end)
		local blocked = isStreaming or not bundle.complete or Js.truthy(bundle.error)
		-- Bare DSL keeps its existing manager, cached results and imperative actions while streaming.
		local bundleBlocked = Js.truthy(bundle.isBundle) and blocked
		if not blocked then
			settled = {
				revision = if bundle.scriptRevision ~= nil then bundle.scriptRevision else Js.null,
				names = if bundle.scripts ~= nil then bundle.scripts else {},
			}
		end
		local scripts = settled
		local parsed = memo.parsed({ dep(bundle.program), dep(bundle.error), isStreaming }, function()
			return parse(parser, bundle, isStreaming)
		end)
		-- Switching to or from no provider builds a new manager, as react-lang does.
		local provider: any = nil
		local getProvider = options.toolProvider
		if getProvider ~= nil then
			local value = getProvider()
			if not isNullish(value) then
				provider = toolProvider
			end
		end
		local queryManager = memo.queryManager({ dep(provider) }, function()
			return QueryManager.createQueryManager(
				provider,
				if taskOption ~= nil then { task = taskOption } else nil
			)
		end)
		local evaluationContext = memo.context({ queryManager }, function(): any
			return {
				getState = function(name: string)
					return State.unwrapFieldValue(store.get(name))
				end,
				resolveRef = function(name: string)
					local mutResult = queryManager.getMutationResult(name)
					if Js.truthy(mutResult) then
						return mutResult
					end
					return queryManager.getResult(name)
				end,
				functions = functions,
				actions = schema.actions,
			}
		end)
		-- A query calling a Cloud script refetches when the settled scripts change.
		local scriptDeps = memo.scriptDeps({ scripts.revision, scripts.names }, function()
			local revision = scripts.revision
			local names = scripts.names
			return function(toolName: string): any
				if setHas(names, toolName) then
					return { __openuiScriptRevision = revision }
				end
				return nil
			end
		end)
		local triggerAction = memo.trigger({ bundleBlocked, queryManager, evaluationContext }, function()
			return Actions.createTriggerAction({
				bundleBlocked = bundleBlocked,
				queryManager = queryManager,
				evaluationContext = evaluationContext,
				store = store,
				actions = schema.actions,
				getFormPayload = fields.getFormPayload,
				onAction = function()
					return callbacks().onAction
				end,
				getParseResult = function()
					if last ~= nil and not isNullish(last.result) then
						return last.result
					end
					return Js.null
				end,
			})
		end)
		local applyDefault = memo.applyDefault({ blocked }, function()
			return State.createApplyDefault(blocked, fields.setFieldValue)
		end)
		local view: RendererView = {
			isStreaming = blocked,
			store = store,
			queryManager = queryManager,
			evaluationContext = evaluationContext,
			triggerAction = triggerAction,
			getFieldValue = fields.getFieldValue,
			setFieldValue = fields.setFieldValue,
			applyDefault = applyDefault,
		}
		local function getInitialState(): any
			local getter = options.initialState
			if getter ~= nil then
				return getter()
			end
			return nil
		end
		local inputs = {
			view = memo.view({
				blocked,
				store,
				queryManager,
				evaluationContext,
				triggerAction,
				fields.getFieldValue,
				fields.setFieldValue,
				applyDefault,
			}, function()
				return view
			end),
			program = bundle.program,
			result = parsed.result,
			parseError = parsed.parseError,
			inputStreaming = isStreaming,
			bundleBlocked = bundleBlocked,
			scriptDeps = scriptDeps,
			initialState = getInitialState(),
		}
		local frameResult = evaluateFrame(inputs)
		local frame = {
			view = inputs.view,
			program = inputs.program,
			result = inputs.result,
			parseError = inputs.parseError,
			inputStreaming = inputs.inputStreaming,
			bundleBlocked = inputs.bundleBlocked,
			scriptDeps = inputs.scriptDeps,
			initialState = inputs.initialState,
			evaluated = frameResult.evaluated,
			querySnapshot = frameResult.snapshot,
		}
		last = frame
		-- A new pair whenever anything commit reads changed, so the port commits again.
		lastOut = memo.out({
			frameResult.tree,
			frame.view,
			frame.program,
			dep(frame.result),
			dep(frame.parseError),
			frame.inputStreaming,
			frame.bundleBlocked,
			frame.scriptDeps,
			dep(frame.initialState),
			frame.evaluated,
			frame.querySnapshot,
		}, function()
			return { view = frame.view, tree = frameResult.tree }
		end)
		return lastOut
	end

	-- ─── Lifecycle: keyed commit steps ───

	local mounted = false
	local listeners: { [any]: boolean } = {}
	local listenerOrder: { () -> () } = {}
	local function notify()
		local snapshot = table.clone(listenerOrder)
		for _, listener in snapshot do
			if listeners[listener] then
				listener()
			end
		end
	end
	local attached: { queryManager: any, release: () -> () }? = nil
	local releaseStore: (() -> ())? = nil
	local stopListening: (() -> ())? = nil
	local steps = {
		initState = Memo.step(),
		syncQueries = Memo.step(),
		syncMutations = Memo.step(),
		errors = Memo.step(),
		parseResult = Memo.step(),
	}

	local function reconcileQueries(queryManager: any)
		if attached ~= nil and attached.queryManager == queryManager then
			return
		end
		if attached ~= nil then
			attached.release()
		end
		queryManager.activate()
		local unsubscribe = queryManager.subscribe(notify)
		attached = {
			queryManager = queryManager,
			release = function()
				unsubscribe()
				queryManager.dispose()
			end,
		}
	end

	local function deliverParseResult(frame: any)
		local cb = callbacks().onParseResult
		if cb ~= nil then
			local result = frame.result
			if result == nil then
				result = Js.null
			end
			cb(result)
		end
	end

	local committed: any = nil
	local reportQueued = false
	local reportSkipped = false

	-- A query the render read before it was registered (its reference read null) is registered now.
	local function registeredSinceRender(frame: any): boolean
		local read = frame.querySnapshot
		local now = frame.view.queryManager.getSnapshot()
		if now == read then
			return false
		end
		local stmts = if not isNullish(frame.result) and frame.result.queryStatements
			then frame.result.queryStatements
			else {}
		for _, stmt in stmts do
			local statementId = stmt.statementId
			if read[statementId] == nil and now[statementId] ~= nil then
				return true
			end
		end
		return false
	end

	local function reportFor(frame: any)
		reporter.report({
			response = frame.program,
			isStreaming = frame.inputStreaming,
			result = frame.result,
			library = library,
			parseError = frame.parseError,
			runtimeErrors = frame.evaluated.runtimeErrors,
			queryErrors = frame.querySnapshot.__openui_errors,
			settled = not registeredSinceRender(frame),
		}, callbacks().onError)
	end

	local function commitFrame(frame: any): ()
		local view = frame.view
		local result = frame.result
		reconcileQueries(view.queryManager)
		local stateDeclarations = if not isNullish(result) then result.stateDeclarations else nil
		steps.initState({ dep(stateDeclarations), dep(frame.initialState) }, function()
			lifecycle.initialize(store, stateDeclarations, frame.initialState)
		end)
		local queryStatements = if not isNullish(result) then result.queryStatements else nil
		steps.syncQueries({
			view.isStreaming,
			dep(queryStatements),
			view.queryManager,
			view.evaluationContext,
			frame.scriptDeps,
			store.getSnapshot(),
		}, function()
			-- Keep the existing query lifecycle until streaming finishes and the bundle is ready.
			if view.isStreaming then
				return
			end
			-- Always call: an empty list clears removed queries and their errors. The context reads
			-- the store and query results live: the manager evaluates a query again after a fetch it
			-- waits on.
			local statements = if queryStatements ~= nil and queryStatements ~= Js.null
				then queryStatements
				else Js.array({})
			view.queryManager.evaluateStatements(statements, view.evaluationContext, {
				extraDeps = frame.scriptDeps,
			})
		end)
		local mutationStatements = if not isNullish(result) then result.mutationStatements else nil
		steps.syncMutations(
			{ view.isStreaming, dep(mutationStatements), view.evaluationContext, view.queryManager },
			function()
				if view.isStreaming then
					return
				end
				local nodes = Js.array({}) :: { any }
				local mutations = if mutationStatements ~= nil and mutationStatements ~= Js.null
					then mutationStatements
					else {}
				for _, mn in mutations do
					local toolName: any = ""
					if Js.truthy(mn.toolAST) then
						local value = Evaluator.evaluate(mn.toolAST, view.evaluationContext)
						toolName = if value == nil then "" else value
					end
					table.insert(nodes, { statementId = mn.statementId, toolName = toolName })
				end
				-- Always call — empty array clears removed mutations and their errors
				view.queryManager.registerMutations(nodes)
			end
		)
		committed = frame
		committedOut = lastOut
		steps.errors({
			frame.inputStreaming,
			frame.program,
			dep(result),
			dep(frame.evaluated.result),
			frame.querySnapshot,
		}, function()
			reportFor(frame)
		end)
		-- A re-report skipped for a render not yet committed: this commit delivers it.
		if reportSkipped then
			reportSkipped = false
			reportFor(frame)
		end
		steps.parseResult({ dep(result) }, function()
			deliverParseResult(frame)
		end)
	end

	local function commit(): ()
		local frame = last
		if not mounted or frame == nil then
			return
		end
		local ok, err = pcall(commitFrame, frame)
		-- After the first commit's initialization, as react-lang's listener effect runs after its
		-- initialization effect: restored state and declared defaults fire no onStateUpdate,
		-- whether mount ran before or after the first render. Attached even when a callback threw.
		if mounted and stopListening == nil then
			stopListening = lifecycle.listen(store, onStateUpdate)
		end
		if not ok then
			error(err, 0)
		end
	end

	-- A boundary reports or clears its render error after the commit's errors step has run.
	-- Re-run the report against the last committed frame, once per microtask, so onError sees the
	-- change with no other input change. When the latest render is not committed yet (a port that
	-- commits later, as Vue on nextTick), the committed frame is stale: its errors plus the new
	-- render error never existed together. The pending commit reports instead.
	local function renderErrorsChanged(): ()
		if not mounted or reportQueued then
			return
		end
		reportQueued = true
		scheduleMicrotask(function()
			reportQueued = false
			if not mounted or committed == nil then
				return
			end
			if lastOut ~= committedOut then
				reportSkipped = true
			else
				reportFor(committed)
			end
		end)
	end

	local function mount(): ()
		if mounted then
			return
		end
		mounted = true
		releaseStore = store.subscribe(notify)
		-- A write made between the last render and this subscription (a child's default value)
		-- notified nobody: notify so the port renders again (as useSyncExternalStore does).
		if
			last ~= nil
			and evaluatedSnapshots ~= nil
			and (
				evaluatedSnapshots.store ~= store.getSnapshot()
				or evaluatedSnapshots.queries ~= last.view.queryManager.getSnapshot()
			)
		then
			notify()
		end
		-- Attaches the onStateUpdate listener once a rendered frame is committed.
		commit()
	end

	local function unmount(): ()
		if not mounted then
			return
		end
		mounted = false
		if attached ~= nil then
			attached.release()
		end
		attached = nil
		-- Releasing the query manager dropped its mutations and stopped its queries: a later mount
		-- with the same render must sync both again.
		steps.syncQueries = Memo.step()
		steps.syncMutations = Memo.step()
		if stopListening ~= nil then
			stopListening()
		end
		stopListening = nil
		if releaseStore ~= nil then
			releaseStore()
		end
		releaseStore = nil
		committed = nil
		committedOut = nil
		reportSkipped = false
		reporter.clearRenderErrors()
	end

	return {
		render = render,
		mount = mount,
		commit = commit,
		unmount = unmount,
		subscribe = function(listener: () -> ())
			if not listeners[listener] then
				listeners[listener] = true
				table.insert(listenerOrder, listener)
			end
			return function()
				if listeners[listener] then
					listeners[listener] = nil
					for i = 1, #listenerOrder do
						if listenerOrder[i] == listener then
							table.remove(listenerOrder, i)
							break
						end
					end
				end
			end
		end,
		retry = function()
			if last == nil or Js.truthy(last.bundleBlocked) then
				return
			end
			local queryManager = last.view.queryManager
			local ids = Js.array({}) :: { any }
			for _, err in queryErrorsOf(queryManager.getSnapshot()) do
				if err.statementId ~= nil then
					table.insert(ids, err.statementId)
				end
			end
			queryManager.invalidate(ids)
		end,
		getParseResult = function()
			if last ~= nil and not isNullish(last.result) then
				return last.result
			end
			return Js.null
		end,
		setRenderError = function(owner: any, failure: any)
			-- Skip during streaming — render errors are transient and onError won't fire until streaming stops
			local isStreaming = last ~= nil and Js.truthy(last.inputStreaming)
			if reporter.setRenderError(owner, failure, isStreaming) then
				renderErrorsChanged()
			end
		end,
		reportOnServer = function()
			if last == nil then
				return
			end
			deliverParseResult(last)
			reportFor(last)
		end,
	}
end

return {
	createRendererRuntime = createRendererRuntime,
}
