--!strict
-- ─────────────────────────────────────────────────────────────────────────────
-- Query Manager — reactive data fetching for openui-lang
-- ─────────────────────────────────────────────────────────────────────────────

local Js = require("../js")
local Json = require("../json")
local Task = require("../task")
local Evaluator = require("./evaluator")
local Types = require("../parser/types")
local Mcp = require("./mcp")
local ToolProviderModule = require("./toolProvider")

type QueryStatementInfo = Types.QueryStatementInfo
type EvaluationContext = Evaluator.EvaluationContext

local evaluate = Evaluator.evaluate
local McpToolError = Mcp.McpToolError
local ToolNotFoundError = ToolProviderModule.ToolNotFoundError

-- Runs Query() and Mutation() tools: an MCP client, a function map, or any backend.
export type ToolProvider = {
	callTool: (toolName: string, args: { [string]: any }) -> any,
}

-- ── Public types ─────────────────────────────────────────────────────────────

export type QueryNode = {
	statementId: string,
	toolName: string,
	args: any,
	defaults: any,
	-- Part of the cache key: a change refetches.
	deps: any,
	-- Auto-refresh interval in seconds.
	refreshInterval: number?,
	complete: boolean,
	-- Queries this one reads; it waits until each has a result.
	waitFor: { string }?,
}

export type MutationNode = {
	statementId: string,
	toolName: string,
}

export type MutationResult = {
	status: "idle" | "loading" | "success" | "error",
	data: any?,
	error: any?,
}

export type QuerySnapshot = {
	__openui_loading: { string },
	__openui_refetching: { string },
	__openui_errors: { any },
	[string]: any,
}

export type QueryManager = {
	evaluateStatements: (
		statements: { QueryStatementInfo },
		context: EvaluationContext,
		options: { extraDeps: ((string) -> { [string]: any }?)? }?
	) -> (),
	evaluateQueries: (queryNodes: { QueryNode }) -> (),
	getResult: (string) -> any,
	getCall: (string) -> any,
	isLoading: (string) -> boolean,
	isAnyLoading: () -> boolean,
	invalidate: (string?) -> (),
	registerMutations: ({ MutationNode }) -> (),
	fireMutation: (string, { [string]: any }, { string }?) -> boolean,
	getMutationResult: (string) -> any,
	subscribe: (() -> ()) -> () -> (),
	getSnapshot: () -> QuerySnapshot,
	activate: () -> (),
	dispose: () -> (),
}

-- Internal undefined sentinel for values stored inside JS-object-like tables
-- (Lua tables cannot hold nil).
local UNDEFINED = {}

-- ── Utilities ────────────────────────────────────────────────────────────────

-- JSON.stringify with stable key ordering at all nesting levels.
local function transformStable(value: any): any
	if value == nil or value == UNDEFINED then
		return "__undefined__"
	end
	if value == Js.null then
		return Js.null
	end
	local t = type(value)
	if t == "number" then
		if Js.isNaN(value) then
			return "__NaN__"
		end
		if value == math.huge then
			return "__Inf__"
		end
		if value == -math.huge then
			return "__-Inf__"
		end
		return value
	elseif t == "string" or t == "boolean" then
		return value
	elseif t == "table" then
		if Js.isArray(value) then
			local out = Js.array({})
			for _, item in value do
				local v = transformStable(item)
				-- JSON.stringify writes functions inside arrays as null
				if v == nil then
					v = Js.null
				end
				table.insert(out, v)
			end
			return out
		end
		local sorted = Js.object({})
		local keys = Js.keys(value)
		table.sort(keys)
		for _, k in keys do
			local v = value[k]
			if v ~= nil then
				local tv = transformStable(v)
				if tv ~= nil then
					sorted[k] = tv
				end
			end
		end
		return sorted
	end
	-- Functions are dropped from objects / become null in arrays.
	return nil
end

local function stableStringify(value: any): string
	return Json.encode(transformStable(value))
end

local function buildCacheKey(toolName: string, args: any, deps: any): string
	local depsKey = if not Js.isNullish(deps) then "::" .. stableStringify(deps) else ""
	return Js.String(toolName) .. "::" .. stableStringify(args) .. depsKey
end

-- Evaluate a query statement with the current state and results.
local function toQueryNode(
	statement: QueryStatementInfo,
	context: EvaluationContext,
	extraDeps: ((string) -> { [string]: any }?)?
): QueryNode
	local toolName: any = ""
	if Js.truthy(statement.toolAST) then
		toolName = evaluate(statement.toolAST, context)
	end
	local deps = Js.object({})
	if not Js.isNullish(statement.deps) then
		for _, ref in statement.deps :: any do
			local value = context.getState(ref)
			if value == nil then
				value = UNDEFINED
			end
			deps[ref] = value
		end
	end
	if extraDeps ~= nil then
		local extra: any = extraDeps(toolName)
		if not Js.isNullish(extra) and type(extra) == "table" then
			for k, v in extra do
				if type(k) == "string" and v ~= nil then
					deps[k] = v
				end
			end
		end
	end
	return {
		statementId = statement.statementId,
		toolName = toolName,
		args = if Js.truthy(statement.argsAST) then evaluate(statement.argsAST, context) else Js.null,
		defaults = if Js.truthy(statement.defaultsAST)
			then evaluate(statement.defaultsAST, context)
			else Js.null,
		refreshInterval = if Js.truthy(statement.refreshAST)
			then evaluate(statement.refreshAST, context)
			else nil,
		deps = if next(deps) ~= nil then deps else nil,
		complete = statement.complete,
		waitFor = statement.waitFor,
	}
end

local function makeSnapshotShell(): any
	return Js.ordered({
		__openui_loading = Js.array({}),
		__openui_refetching = Js.array({}),
		__openui_errors = Js.array({}),
	}, { "__openui_loading", "__openui_refetching", "__openui_errors" })
end

-- ── Factory ──────────────────────────────────────────────────────────────────

local function createQueryManager(toolProvider: ToolProvider?, options: { task: any? }?): QueryManager
	local TaskLib: any = if options ~= nil and options.task ~= nil then options.task else Task
	local queries: { [string]: any } = {}
	local queryOrder: { string } = {}
	local mutations: { [string]: any } = {}
	local mutationOrder: { string } = {}
	local cache: { [string]: any } = {}
	local listeners: { any } = {}

	local snapshot: any = makeSnapshotShell()
	local snapshotJson: string = Json.encode(snapshot)
	local disposed = false
	local generation = 0

	-- From evaluateStatements, to re-evaluate readers when a result changes.
	local statements: { any } = Js.array({})
	local toNode: ((any) -> any)? = nil
	local nodes: { [string]: any } = {}
	-- Per reader: the results it read when its node was built.
	local seen: { [string]: any } = {}

	-- Forward declarations for mutually recursive closures.
	local rebuildSnapshot: any
	local notify: any
	local executeFetch: any
	local cleanupCacheEntry: any
	local reevaluateReaders: any
	local buildNode: any
	local applyNodes: any
	local getData: any
	local getResult: any
	local isPending: any

	local function removeFromOrder(order: { string }, key: string)
		for i = #order, 1, -1 do
			if order[i] == key then
				table.remove(order, i)
				break
			end
		end
	end

	local function setIntervalHandle(fn: () -> (), seconds: number): any
		local handle: any = { cancelled = false, running = false, thread = nil }
		local function schedule()
			if handle.cancelled then
				return
			end
			handle.thread = TaskLib.delay(seconds, function()
				if handle.cancelled then
					return
				end
				handle.running = true
				fn()
				handle.running = false
				schedule()
			end)
		end
		schedule()
		return handle
	end

	local function clearIntervalHandle(handle: any)
		if handle == nil then
			return
		end
		handle.cancelled = true
		local threadHandle = handle.thread
		handle.thread = nil
		if threadHandle ~= nil and not handle.running and TaskLib.cancel ~= nil then
			pcall(TaskLib.cancel, threadHandle)
		end
	end

	-- ── Snapshot & notification ──────────────────────────────────────────────

	rebuildSnapshot = function(): boolean
		local out = makeSnapshotShell()
		local loading = out.__openui_loading
		local refetching = out.__openui_refetching
		local errors = out.__openui_errors

		for _, sid in queryOrder do
			local q = queries[sid]
			if q ~= nil then
				Js.set(out, sid, getResult(sid))
				if isPending(sid) then
					table.insert(loading, sid)
					if Js.truthy(q.everFetched) then
						table.insert(refetching, sid)
					end
				end
				if Js.truthy(q.error) then
					table.insert(errors, q.error)
				end
			end
		end

		for _, sid in mutationOrder do
			local m = mutations[sid]
			if m ~= nil then
				Js.set(out, sid, m.result)
				if Js.truthy(m.error) then
					table.insert(errors, m.error)
				end
			end
		end

		local ok, outJson = pcall(Json.encode, out)
		if ok then
			if outJson == snapshotJson then
				return false
			end
			snapshot = out
			snapshotJson = outJson
		else
			snapshot = out
			snapshotJson = ""
		end
		return true
	end

	notify = function()
		local copy: { any } = table.clone(listeners)
		for _, listener in copy do
			local fn: any = listener
			fn()
		end
	end

	-- ── Fetch execution ──────────────────────────────────────────────────────

	executeFetch = function(cacheKey: string, statementId: string): ()
		if not toolProvider then
			return
		end

		local q = queries[statementId]
		if not q then
			return
		end

		-- If the query's key changes while in flight, this fetch is stale.
		local fetchKey = cacheKey
		local toolName = q.toolName
		local args = q.args

		-- undefined = no data yet (null is a result)
		local entry = cache[fetchKey]
		if not entry then
			entry = { data = nil, inFlight = true }
			cache[fetchKey] = entry
		else
			entry.inFlight = true
		end
		q.loading = true
		rebuildSnapshot()
		notify()

		local provider: any = toolProvider
		local argsValue = Js.coalesce(args, Js.object({}))
		local callOk, callResult = pcall(function(): any
			local data = provider.callTool(toolName, argsValue)
			if disposed then
				return nil
			end
			-- Stale: the query was removed or its key changed
			local current = queries[statementId]
			if not current or current.cacheKey ~= fetchKey then
				return nil
			end

			entry.data = Js.coalesce(data, Js.null)
			entry.failed = false
			current.everFetched = true
			for _, qx in queries do
				if qx.cacheKey == fetchKey then
					qx.error = nil
				end
			end

			-- Clear prevCacheKey first so cleanup does not see it as in use
			if Js.truthy(current.prevCacheKey) and current.prevCacheKey ~= fetchKey then
				local prevKey = current.prevCacheKey
				current.prevCacheKey = nil
				cleanupCacheEntry(prevKey)
			end
			return nil
		end)

		if not callOk then
			local err = callResult
			local failure: any
			if ToolNotFoundError.is(err) then
				local available = err.availableTools
				local hint: string? = nil
				if available ~= nil and #available > 0 then
					hint = "Available tools: " .. table.concat(available, ", ")
				end
				failure = {
					code = "tool-not-found",
					message = 'Query tool "' .. Js.String(toolName) .. '" not found',
					hint = hint,
				}
			elseif McpToolError.is(err) then
				failure = {
					code = "mcp-error",
					message = 'Query "' .. Js.String(toolName) .. '" returned an error: ' .. Js.String(
						err.toolErrorText
					),
				}
			else
				failure = {
					code = "tool-error",
					message = 'Query "' .. Js.String(toolName) .. '" failed: ' .. Js.errorMessage(err),
				}
			end
			-- Every query on this key shares the failure
			for _, sid in queryOrder do
				local qx = queries[sid]
				if qx ~= nil and qx.cacheKey == fetchKey then
					local fields: any = {
						source = "query",
						statementId = sid,
						component = "Query",
						toolName = toolName,
						code = failure.code,
						message = failure.message,
					}
					local keys = { "source", "statementId", "component", "toolName", "code", "message" }
					if failure.hint ~= nil then
						fields.hint = failure.hint
						table.insert(keys, "hint")
					end
					qx.error = Js.ordered(fields, keys)
					entry.failed = true
				end
			end
			print('Query "' .. Js.String(toolName) .. '" failed:', err)
		end

		-- finally
		entry.inFlight = false
		local current = queries[statementId]
		if current and current.cacheKey == fetchKey then
			current.loading = false
			if rebuildSnapshot() then
				notify()
			end
			if Js.truthy(current.needsRefetch) then
				current.needsRefetch = false
				local nextKey = current.cacheKey
				local sid = statementId
				TaskLib.spawn(function()
					executeFetch(nextKey, sid)
				end)
			end
		else
			if rebuildSnapshot() then
				notify()
			end
		end
		reevaluateReaders()
	end

	-- Remove a cache entry if no query references it.
	cleanupCacheEntry = function(cacheKey: string)
		for _, q in queries do
			if q.cacheKey == cacheKey or q.prevCacheKey == cacheKey then
				return
			end
		end
		cache[cacheKey] = nil
	end

	-- ── Query evaluation ─────────────────────────────────────────────────────

	buildNode = function(statement: any): any
		local reads: any = {}
		if statement.waitFor ~= nil and statement.waitFor ~= Js.null then
			for _, id in statement.waitFor do
				local value = getData(id)
				if value ~= nil then
					reads[id] = value
				end
			end
		end
		local node = (toNode :: any)(statement)
		seen[statement.statementId] = reads
		nodes[statement.statementId] = node
		return node
	end

	local function evaluateStatements(
		next: { QueryStatementInfo },
		context: EvaluationContext,
		options: { extraDeps: ((string) -> { [string]: any }?)? }?
	)
		if disposed then
			return
		end
		local nextAny: any = next
		statements = if not Js.isNullish(nextAny) then nextAny else Js.array({})
		local extraDeps = if options ~= nil then options.extraDeps else nil
		toNode = function(statement: any): any
			return toQueryNode(statement, context, extraDeps)
		end
		table.clear(nodes)
		table.clear(seen)
		local built: { any } = Js.array({}) :: any
		for _, statement in statements do
			local builtNode: any = buildNode(statement)
			table.insert(built, builtNode)
		end
		applyNodes(built)
		reevaluateReaders()
	end

	-- Re-evaluate the readers whose waited-on result changed. Never for a query's own result, so it
	-- cannot loop; each round follows one link, and the bound stops cycles.
	reevaluateReaders = function()
		-- Bounded to statements.length + 1 rounds (TS: round <= statements.length).
		for _round = 1, #statements + 1 do
			if disposed or toNode == nil then
				return
			end
			local stale: { [any]: boolean } = {}
			local staleCount = 0
			for _, statement in statements do
				local waitFor = statement.waitFor
				local isStale = false
				if waitFor ~= nil and waitFor ~= Js.null then
					local reads = seen[statement.statementId]
					for _, id in waitFor do
						local currentValue = getData(id)
						local seenValue = if reads ~= nil then reads[id] else nil
						if not Js.strictEquals(currentValue, seenValue) then
							isStale = true
							break
						end
					end
				end
				if isStale then
					stale[statement] = true
					staleCount += 1
				end
			end
			if staleCount == 0 then
				return
			end
			local nextNodes: { any } = Js.array({}) :: any
			for _, statement in statements do
				if stale[statement] then
					local rebuilt: any = buildNode(statement)
					table.insert(nextNodes, rebuilt)
				else
					local existing: any = nodes[statement.statementId]
					table.insert(nextNodes, existing)
				end
			end
			applyNodes(nextNodes)
		end
	end

	local function evaluateQueries(queryNodes: { QueryNode })
		statements = Js.array({})
		toNode = nil
		table.clear(nodes)
		table.clear(seen)
		local list: any = queryNodes
		if list == nil or list == Js.null then
			list = Js.array({})
		end
		applyNodes(list)
	end

	applyNodes = function(queryNodes: { any })
		if disposed then
			return
		end

		local activeIds: { [string]: boolean } = {}
		for _, node in queryNodes do
			activeIds[node.statementId] = true
		end

		local toRemove: { string } = {}
		for _, sid in queryOrder do
			if not activeIds[sid] then
				table.insert(toRemove, sid)
			end
		end
		for _, sid in toRemove do
			local q = queries[sid]
			if q ~= nil then
				if q.timer then
					clearIntervalHandle(q.timer)
					q.timer = nil
				end
				queries[sid] = nil
				removeFromOrder(queryOrder, sid)
				cleanupCacheEntry(q.cacheKey)
				if Js.truthy(q.prevCacheKey) then
					cleanupCacheEntry(q.prevCacheKey)
				end
			end
		end

		for _, node in queryNodes do
			if not Js.truthy(node.complete) then
				continue
			end

			local cacheKey = buildCacheKey(node.toolName, node.args, node.deps)
			local existing = queries[node.statementId]

			if existing then
				-- Shown while the new key loads
				if existing.cacheKey ~= cacheKey then
					existing.prevCacheKey = existing.cacheKey
				end
				existing.toolName = node.toolName
				existing.args = node.args
				existing.defaults = node.defaults
				existing.cacheKey = cacheKey
			else
				queries[node.statementId] = {
					toolName = node.toolName,
					args = node.args,
					defaults = node.defaults,
					cacheKey = cacheKey,
					loading = false,
					everFetched = false,
					refreshInterval = 0,
					needsRefetch = false,
				}
				table.insert(queryOrder, node.statementId)
			end

			local q = queries[node.statementId]

			q.waitFor = node.waitFor
			local waiting = false
			local waitFor = node.waitFor
			if waitFor ~= nil and waitFor ~= Js.null then
				for _, dep in waitFor do
					if getData(dep) == nil then
						waiting = true
						break
					end
				end
			end
			q.waiting = waiting
			if q.waiting then
				continue
			end

			local entry = cache[cacheKey]
			local settled = entry ~= nil and (entry.data ~= nil or Js.truthy(entry.failed))
			if toolProvider and not settled and (entry == nil or not entry.inFlight) then
				local sid = node.statementId
				local key = cacheKey
				TaskLib.spawn(function()
					executeFetch(key, sid)
				end)
			end

			local newInterval = Js.coalesce(node.refreshInterval, 0)
			if newInterval ~= q.refreshInterval then
				if q.timer then
					clearIntervalHandle(q.timer)
					q.timer = nil
				end
				if Js.Number(newInterval) > 0 then
					local sid = node.statementId
					local capturedQ = q
					q.timer = setIntervalHandle(function()
						if disposed or not toolProvider or Js.truthy(capturedQ.waiting) then
							return
						end
						local currentEntry = cache[capturedQ.cacheKey]
						if currentEntry == nil or not currentEntry.inFlight then
							local key = capturedQ.cacheKey
							TaskLib.spawn(function()
								executeFetch(key, sid)
							end)
						end
					end, Js.Number(newInterval))
				end
				q.refreshInterval = newInterval
			end
		end

		if rebuildSnapshot() then
			notify()
		end
	end

	-- ── Query accessors ──────────────────────────────────────────────────────

	-- Fetched result, or the previous one while refetching; undefined before the first.
	getData = function(statementId: string): any
		local q = queries[statementId]
		if not q then
			return nil
		end
		local entry = cache[q.cacheKey]
		local data = if entry ~= nil then entry.data else nil
		if data ~= nil or not Js.truthy(q.prevCacheKey) then
			return data
		end
		local prev = cache[q.prevCacheKey]
		return if prev ~= nil then prev.data else nil
	end

	-- Loading, or waiting on a pending query.
	isPending = function(statementId: string, seenSet: { [string]: boolean }?): boolean
		local visited: { [string]: boolean } = if seenSet ~= nil then seenSet else {}
		local q = queries[statementId]
		if not q or visited[statementId] then
			return false
		end
		visited[statementId] = true
		if Js.truthy(q.loading) then
			return true
		end
		if Js.truthy(q.waiting) then
			local waitFor = q.waitFor
			if waitFor ~= nil and waitFor ~= Js.null then
				for _, dep in waitFor do
					if isPending(dep, visited) then
						return true
					end
				end
			end
		end
		return false
	end

	getResult = function(statementId: string): any
		local q = queries[statementId]
		if not q then
			return Js.null
		end
		local data = getData(statementId)
		if data ~= nil then
			return data
		end
		return q.defaults
	end

	local function getCall(statementId: string): any
		local q = queries[statementId]
		if not q then
			return Js.null
		end
		return Js.ordered({ toolName = q.toolName, args = q.args }, { "toolName", "args" })
	end

	local function isLoading(statementId: string): boolean
		return isPending(statementId)
	end

	local function isAnyLoading(): boolean
		for _, sid in queryOrder do
			local q = queries[sid]
			if q ~= nil and Js.truthy(q.loading) then
				return true
			end
		end
		return false
	end

	local function invalidate(statementIds: { string }?)
		if disposed or not toolProvider then
			return
		end

		local targets: { string }
		if statementIds ~= nil and #statementIds > 0 then
			targets = {}
			for _, sid in statementIds do
				if queries[sid] ~= nil then
					table.insert(targets, sid)
				end
			end
		else
			targets = table.clone(queryOrder)
		end

		for _, sid in targets do
			local q = queries[sid]
			-- A waiting query runs when its inputs arrive
			if q ~= nil and not Js.truthy(q.waiting) then
				local entry = cache[q.cacheKey]
				if entry ~= nil and entry.inFlight then
					q.needsRefetch = true
				else
					local key = q.cacheKey
					local id = sid
					TaskLib.spawn(function()
						executeFetch(key, id)
					end)
				end
			end
		end
	end

	-- ── Mutation methods ─────────────────────────────────────────────────────

	local function registerMutations(nextNodes: { MutationNode })
		local activeIds: { [string]: boolean } = {}
		for _, node in nextNodes do
			activeIds[node.statementId] = true
		end

		local toRemove: { string } = {}
		for _, sid in mutationOrder do
			if not activeIds[sid] then
				table.insert(toRemove, sid)
			end
		end
		for _, sid in toRemove do
			mutations[sid] = nil
			removeFromOrder(mutationOrder, sid)
		end

		for _, node in nextNodes do
			local existing = mutations[node.statementId]
			if existing then
				if existing.toolName ~= node.toolName then
					existing.toolName = node.toolName
					existing.result = Js.ordered({
						status = "idle",
						data = Js.null,
						error = Js.null,
					}, { "status", "data", "error" })
					existing.error = nil
				end
			else
				mutations[node.statementId] = {
					toolName = node.toolName,
					result = Js.ordered({ status = "idle" }, { "status" }),
				}
				table.insert(mutationOrder, node.statementId)
			end
		end

		if rebuildSnapshot() then
			notify()
		end
	end

	local function fireMutation(
		statementId: string,
		evaluatedArgs: { [string]: any },
		refreshQueryIds: { string }?
	): boolean
		if disposed or not toolProvider then
			return false
		end
		local m = mutations[statementId]
		if not m then
			return false
		end

		-- No double submit
		if m.result.status == "loading" then
			return false
		end

		local gen = generation

		m.result = Js.ordered({ status = "loading" }, { "status" })
		rebuildSnapshot()
		notify()

		local provider: any = toolProvider
		local success = false
		local callOk, callResult = pcall(function(): any
			local data = provider.callTool(m.toolName, evaluatedArgs)
			if disposed or gen ~= generation then
				return false
			end
			m.result = Js.ordered({ status = "success", data = data }, { "status", "data" })
			m.error = nil
			success = true
			return true
		end)
		if not callOk then
			local err = callResult
			if disposed or gen ~= generation then
				return false
			end
			local msg = Js.errorMessage(err)
			m.result = Js.ordered({ status = "error", error = msg }, { "status", "error" })
			if ToolNotFoundError.is(err) then
				local available = err.availableTools
				local hint: string? = nil
				if available ~= nil and #available > 0 then
					hint = "Available tools: " .. table.concat(available, ", ")
				end
				local fields: any = {
					source = "mutation",
					code = "tool-not-found",
					message = 'Mutation tool "' .. Js.String(m.toolName) .. '" not found',
					statementId = statementId,
					component = "Mutation",
					toolName = m.toolName,
				}
				local keys = {
					"source",
					"code",
					"message",
					"statementId",
					"component",
					"toolName",
				}
				if hint ~= nil then
					fields.hint = hint
					table.insert(keys, "hint")
				end
				m.error = Js.ordered(fields, keys)
			elseif McpToolError.is(err) then
				m.error = Js.ordered({
					source = "mutation",
					code = "mcp-error",
					message = 'Mutation "' .. Js.String(m.toolName) .. '" returned an error: ' .. Js.String(
						err.toolErrorText
					),
					statementId = statementId,
					component = "Mutation",
					toolName = m.toolName,
				}, { "source", "code", "message", "statementId", "component", "toolName" })
			else
				m.error = Js.ordered({
					source = "mutation",
					code = "tool-error",
					message = 'Mutation "' .. Js.String(m.toolName) .. '" failed: ' .. msg,
					statementId = statementId,
					component = "Mutation",
					toolName = m.toolName,
				}, { "source", "code", "message", "statementId", "component", "toolName" })
			end
		elseif callResult == false then
			-- disposed or generation changed during the call
			return false
		end

		rebuildSnapshot()
		notify()

		if success and refreshQueryIds ~= nil and #refreshQueryIds > 0 then
			invalidate(refreshQueryIds)
		end

		return success
	end

	local function getMutationResult(statementId: string): any
		local m = mutations[statementId]
		if m == nil or m.result == nil then
			return Js.null
		end
		return m.result
	end

	-- ── Pub/sub ──────────────────────────────────────────────────────────────

	local function subscribe(listener: () -> ()): () -> ()
		local found = false
		for _, existing in listeners do
			if existing == listener then
				found = true
				break
			end
		end
		if not found then
			table.insert(listeners, listener)
		end
		return function()
			for i = #listeners, 1, -1 do
				if listeners[i] == listener then
					table.remove(listeners, i)
					break
				end
			end
		end
	end

	local function getSnapshot(): QuerySnapshot
		return snapshot
	end

	-- ── Lifecycle ────────────────────────────────────────────────────────────

	local function activate()
		disposed = false
	end

	local function dispose()
		disposed = true
		generation += 1
		table.clear(listeners)
		-- Keep cache and queries for a Strict Mode re-attach
		for _, sid in queryOrder do
			local q = queries[sid]
			if q ~= nil then
				if q.timer then
					clearIntervalHandle(q.timer)
					q.timer = nil
				end
				q.refreshInterval = 0
				q.loading = false
				q.needsRefetch = false
			end
		end
		table.clear(mutations)
		table.clear(mutationOrder)
	end

	return {
		evaluateStatements = evaluateStatements,
		evaluateQueries = evaluateQueries,
		getResult = getResult,
		getCall = getCall,
		isLoading = isLoading,
		isAnyLoading = isAnyLoading,
		invalidate = invalidate,
		registerMutations = registerMutations,
		fireMutation = fireMutation,
		getMutationResult = getMutationResult,
		subscribe = subscribe,
		getSnapshot = getSnapshot,
		activate = activate,
		dispose = dispose,
	} :: any
end

return {
	createQueryManager = createQueryManager,
}
