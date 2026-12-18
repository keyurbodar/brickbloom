--!strict
-- Deterministic streaming-quality measurements for the Brickbloom examples.
-- Shared by tools/bench/streaming-quality.luau and tests/unit/streaming-quality.spec.luau.

local fs = require("@lune/fs")
local luneTask = require("@lune/task")

local R = require("../../tests/mock/roblox")
local Js = require("../../src/OpenUI/lang/js")

local Lib = {}

Lib.CHUNK_SIZES = { 1, 8, 32 }
Lib.EXAMPLES_DIR = "library/examples"

-- ---------------------------------------------------------------------------
-- Deterministic environment: injected clock + no real task scheduler
-- ---------------------------------------------------------------------------

local env: any = getfenv(0)
local realTask = rawget(env, "task")

local taskQueue: { any } = {}
local fakeTask: any = {
	spawn = function(fn: any): any
		local token = { cancelled = false, fn = fn }
		table.insert(taskQueue, token)
		return token
	end,
	defer = function(fn: any): any
		local token = { cancelled = false, fn = fn }
		table.insert(taskQueue, token)
		return token
	end,
	delay = function(_duration: number, fn: any): any
		local token = { cancelled = false, fn = fn }
		table.insert(taskQueue, token)
		return token
	end,
	wait = function(): any
		error("deterministic streaming-quality harness does not support task.wait", 2)
	end,
	cancel = function(token: any): any
		if type(token) == "table" then
			token.cancelled = true
		end
		return nil
	end,
}

local savedForcedGlobals: { [string]: any } = {}
local forcedGlobals: { [string]: boolean } = {}

local function installGlobal(name: string, value: any, force: boolean?)
	if force then
		if not forcedGlobals[name] then
			forcedGlobals[name] = true
			savedForcedGlobals[name] = rawget(env, name)
		end
		rawset(env, name, value)
	elseif rawget(env, name) == nil then
		rawset(env, name, value)
	end
end

local sessionClockNow = 0
local injectedClock = function(): number
	-- Deterministic monotonic clock for Session's own render-cost reads: every read advances
	-- 0.5 ms, below Session's 4 ms budget, independent of internal parser bookkeeping calls.
	sessionClockNow += 0.0005
	return sessionClockNow
end

local globalClockNow = 0
local fakeOs = table.clone(os)
fakeOs.clock = function(): number
	globalClockNow += 0.0005
	return globalClockNow
end

local function installEnvironment()
	installGlobal("Color3", R.Color3)
	installGlobal("Font", R.Font)
	installGlobal("Enum", R.Enum)
	installGlobal("UDim2", R.UDim2)
	installGlobal("UDim", R.UDim)
	installGlobal("Vector2", R.Vector2)
	installGlobal("Vector3", R.Vector3)
	installGlobal("ColorSequence", R.ColorSequence)
	installGlobal("ColorSequenceKeypoint", R.ColorSequenceKeypoint)
	installGlobal("NumberSequence", R.NumberSequence)
	installGlobal("NumberSequenceKeypoint", R.NumberSequenceKeypoint)
	installGlobal("Rect", R.Rect)
	installGlobal("TweenInfo", R.TweenInfo)
	installGlobal("CFrame", R.CFrame)
	installGlobal("NumberRange", R.NumberRange)
	installGlobal("BrickColor", R.BrickColor)
	installGlobal("Instance", R.Instance)
	installGlobal("task", fakeTask, true)
	installGlobal("os", fakeOs, true)
end

local function restoreEnvironment()
	-- Restore only the forced clock/task globals; keep Roblox datatypes installed like the other
	-- component specs do so already-loaded modules keep working in the shared test process.
	-- Iterate forcedGlobals (not savedForcedGlobals): a global that was absent before the
	-- override has a nil saved value and would otherwise be dropped from the saved table,
	-- leaking fakeTask/fakeOs into later specs.
	for name in forcedGlobals do
		rawset(env, name, savedForcedGlobals[name])
	end
	table.clear(savedForcedGlobals)
	table.clear(forcedGlobals)
end

-- Install before requiring Session/components so src/OpenUI/lang/task.luau resolves to fakeTask
-- on a fresh process, then restore immediately so loading the module never leaks into other
-- specs sharing the process. In a full test run those modules may already be cached with
-- another task table; measurement stays synchronous and never yields, so no queued callback
-- can run mid-run.
local function loadModules(): (any, any, any)
	local themes = require("../../src/OpenUI/themes")
	local components = require("../../src/OpenUI/components")
	local session = require("../../src/OpenUI/render/session")
	return themes, components, session
end

installEnvironment()
local modulesOk, Themes, Components, Session = pcall(loadModules)
restoreEnvironment()
if not modulesOk then
	error(Themes, 0)
end

local library = Components.library

local function resetFakeTasks()
	table.clear(taskQueue)
	sessionClockNow = 0
	globalClockNow = 0
end

local function makeHost(instanceFactory: any): any
	return {
		Instance = instanceFactory,
		TweenService = R.TweenService,
		clock = injectedClock,
		task = fakeTask,
		defer = function(_fn: () -> ())
			-- Flushing is driven explicitly by the harness below.
		end,
	}
end

-- ---------------------------------------------------------------------------
-- Inputs
-- ---------------------------------------------------------------------------

local function readExamples(): { { name: string, text: string } }
	local names: { string } = {}
	for _, name in fs.readDir(Lib.EXAMPLES_DIR) do
		if string.sub(name, -4) == ".oui" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	local out = {}
	for _, name in names do
		table.insert(out, {
			name = name,
			text = fs.readFile(Lib.EXAMPLES_DIR .. "/" .. name),
		})
	end
	return out
end

function Lib.readExamples()
	return readExamples()
end

-- ---------------------------------------------------------------------------
-- Tree snapshots and comparison
-- ---------------------------------------------------------------------------

-- Children in the order players see them: list layouts place GuiObjects by LayoutOrder, so
-- GetChildren() order (which depends on mount history) is not compared. Non-GuiObjects
-- (layouts, corners, strokes) come first, by class and name.
local function orderedChildren(inst: any): { any }
	local entries = {}
	for index, child in inst:GetChildren() do
		local isGui = child:IsA("GuiObject")
		table.insert(entries, {
			child = child,
			isGui = isGui,
			order = if isGui then child.LayoutOrder else 0,
			key = child.ClassName .. "/" .. child.Name,
			index = index,
		})
	end
	table.sort(entries, function(a, b)
		if a.isGui ~= b.isGui then
			return not a.isGui
		end
		if a.order ~= b.order then
			return a.order < b.order
		end
		if not a.isGui and a.key ~= b.key then
			return a.key < b.key
		end
		return a.index < b.index
	end)
	local out = {}
	for _, entry in entries do
		table.insert(out, entry.child)
	end
	return out
end

local function snapshot(inst: any): any
	local text: any = nil
	if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
		text = inst.Text
	end
	local children = {}
	for _, child in orderedChildren(inst) do
		table.insert(children, snapshot(child))
	end
	return {
		class = inst.ClassName,
		name = inst.Name,
		text = text,
		children = children,
	}
end

local function treeSnapshot(parent: any): { any }
	local out = {}
	for _, child in orderedChildren(parent) do
		table.insert(out, snapshot(child))
	end
	return out
end

local function describeNode(node: any): string
	local text = if node.text ~= nil then string.format(" Text=%q", tostring(node.text)) else ""
	return string.format("%s %q%s", tostring(node.class), tostring(node.name), text)
end

local function diffTrees(actual: any, expected: any, path: string?): string?
	local at = if path == nil then "root" else path
	if type(actual) ~= "table" or type(expected) ~= "table" then
		return string.format("%s: expected %s, got %s", at, tostring(expected), tostring(actual))
	end
	if #actual ~= #expected then
		return string.format("%s: expected %d children, got %d", at, #expected, #actual)
	end
	for i = 1, #expected do
		local a = actual[i]
		local e = expected[i]
		local childPath = string.format("%s/%d", at, i)
		if a.class ~= e.class or a.name ~= e.name then
			return string.format("%s: expected %s, got %s", childPath, describeNode(e), describeNode(a))
		end
		if a.text ~= e.text then
			return string.format(
				"%s: %s text expected %s, got %s",
				childPath,
				describeNode(a),
				if e.text == nil then "nil" else string.format("%q", tostring(e.text)),
				if a.text == nil then "nil" else string.format("%q", tostring(a.text))
			)
		end
		local childDiff = diffTrees(a.children, e.children, childPath)
		if childDiff ~= nil then
			return childDiff
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Instrumented streaming run
-- ---------------------------------------------------------------------------

local function chunksOf(text: string, size: number): { string }
	-- Chunk by UTF-8 characters (code points) so slicing never splits an emoji/character;
	-- Roblox string properties reject invalid UTF-8 in Lune.
	local starts: { number } = {}
	for pos in utf8.codes(text) do
		table.insert(starts, pos)
	end
	table.insert(starts, #text + 1)
	local chunks: { string } = {}
	local lastChar = #starts - 1
	local i = 1
	while i <= lastChar do
		local j = math.min(i + size - 1, lastChar)
		table.insert(chunks, string.sub(text, starts[i], starts[j + 1] - 1))
		i += size
	end
	return chunks
end

local function makeTracker()
	local state = {
		serial = 0,
		createdByInstance = {} :: { [any]: number },
		info = {} :: { [any]: any },
		alive = {} :: { [any]: boolean },
		destroyedPaths = {} :: { [string]: { any } },
		churn = 0,
		churnDetails = {} :: { any },
		layoutShifts = 0,
		layoutShiftDetails = {} :: { any },
		destroyed = 0,
		created = 0,
		renderIndex = 0,
		currentCount = 0,
	}

	local function factoryNew(className: string): any
		local inst = R.Instance.new(className)
		state.serial += 1
		state.createdByInstance[inst] = state.serial
		return inst
	end

	local instanceFactory = { new = factoryNew }

	local function mountedKey(node: any, index: number): string
		local v = node.vnode
		if v.key ~= nil then
			return "k=" .. tostring(v.key)
		end
		if v.kind == "element" then
			local id = v.el.componentId or v.el.statementId
			if id ~= nil then
				return "el:" .. tostring(v.el.typeName) .. ":" .. tostring(id)
			end
			return "el:" .. tostring(v.el.typeName) .. ":" .. tostring(index)
		end
		return tostring(index)
	end

	local function segment(node: any, index: number): string
		local v = node.vnode
		if v.kind == "host" then
			return "h:" .. tostring(v.class) .. "[" .. mountedKey(node, index) .. "]"
		end
		return "e:" .. tostring(v.el.typeName) .. "[" .. mountedKey(node, index) .. "]"
	end

	local function collectMounted(
		node: any,
		path: string,
		outInst: { [any]: string },
		outPath: { [string]: any }
	)
		if node == nil then
			return
		end
		if node.vnode.kind == "host" then
			local inst = node.instance
			if inst ~= nil then
				outInst[inst] = path
				outPath[path] = inst
			end
			for i, child in node.children do
				if child ~= nil then
					collectMounted(child, path .. "/" .. segment(child, i), outInst, outPath)
				end
			end
		else
			if node.child ~= nil then
				-- The rendered host node is the element's single child.
				local child = node.child
				local childPath = path .. "/" .. segment(child, 1)
				collectMounted(child, childPath, outInst, outPath)
			end
		end
	end

	local function readLayoutOrder(inst: any): any
		local ok, value = pcall(function()
			return inst.LayoutOrder
		end)
		if ok then
			return value
		end
		return nil
	end

	local function observe(session: any)
		state.renderIndex += 1
		local currentPaths: { [any]: string } = {}
		local currentByPath: { [string]: any } = {}
		if session.mounted ~= nil then
			local rootPath = segment(session.mounted, 1)
			collectMounted(session.mounted, rootPath, currentPaths, currentByPath)
		end

		-- Instances that were alive in the previous observation and are gone now were destroyed.
		for inst in state.alive do
			if currentPaths[inst] == nil then
				local rec = state.info[inst]
				if rec ~= nil then
					state.destroyed += 1
					rec.destroyedRender = state.renderIndex
					local list = state.destroyedPaths[rec.path]
					if list == nil then
						list = {}
						state.destroyedPaths[rec.path] = list
					end
					table.insert(list, {
						serial = rec.serial,
						class = rec.class,
						name = rec.name,
						render = state.renderIndex,
					})
				end
			end
		end

		local nextAlive: { [any]: boolean } = {}
		local seenThisRender: { [any]: boolean } = {}
		local count = 0
		for inst, path in currentPaths do
			count += 1
			seenThisRender[inst] = true
			nextAlive[inst] = true
			local parent = inst.Parent
			local layoutOrder = readLayoutOrder(inst)
			local currentName = inst.Name
			local rec = state.info[inst]
			if rec == nil then
				rec = {
					serial = state.createdByInstance[inst] or state.serial + 1,
					class = inst.ClassName,
					name = currentName,
					path = path,
					firstRender = state.renderIndex,
					lastLayoutOrder = layoutOrder,
					lastParent = parent,
					alive = true,
				}
				state.info[inst] = rec
				state.created += 1

				-- Churn: a destroyed instance with this exact logical key was recreated.
				local destroyedList = state.destroyedPaths[path]
				if destroyedList ~= nil and #destroyedList > 0 then
					local previous = destroyedList[#destroyedList]
					state.churn += 1
					table.insert(state.churnDetails, {
						key = path,
						render = state.renderIndex,
						oldSerial = previous.serial,
						oldClass = previous.class,
						oldName = previous.name,
						oldDestroyedRender = previous.render,
						newSerial = rec.serial,
						newClass = rec.class,
						newName = rec.name,
					})
				end
			else
				rec.alive = true
				rec.name = currentName
				if rec.lastLayoutOrder ~= layoutOrder or rec.lastParent ~= parent then
					state.layoutShifts += 1
					table.insert(state.layoutShiftDetails, {
						path = path,
						render = state.renderIndex,
						serial = rec.serial,
						class = rec.class,
						name = currentName,
						oldLayoutOrder = rec.lastLayoutOrder,
						newLayoutOrder = layoutOrder,
						parentChanged = rec.lastParent ~= parent,
					})
					rec.lastLayoutOrder = layoutOrder
					rec.lastParent = parent
				end
				rec.path = path
			end
		end

		-- Mark anything no longer alive.
		for inst in state.alive do
			if not seenThisRender[inst] then
				local rec = state.info[inst]
				if rec ~= nil then
					rec.alive = false
				end
			end
		end
		state.alive = nextAlive
		state.currentCount = count
		return count
	end

	return state, instanceFactory, observe
end

local function newSession(parent: any, instanceFactory: any): any
	return Session.new({
		parent = parent,
		library = library,
		theme = Themes.clean,
		callbacks = {
			onError = function(_errors: any) end,
		},
		host = makeHost(instanceFactory),
		platform = { viewport = R.Vector2.new(390, 844), touch = false, gamepad = false },
	})
end

local function flushDeferred(queue: { () -> () }, label: string)
	local guard = 0
	while #queue > 0 do
		guard += 1
		if guard > 10000 then
			error("too many deferred renders while streaming " .. label, 2)
		end
		local fn = table.remove(queue, 1)
		fn()
	end
end

function Lib.measureStream(program: string, chunkSize: number): any
	resetFakeTasks()
	local parent = R.Instance.new("Folder")
	local tracker, instanceFactory, observe = makeTracker()
	local deferred: { () -> () } = {}
	local host = makeHost(instanceFactory)
	host.defer = function(fn: () -> ())
		table.insert(deferred, fn)
	end
	local session = Session.new({
		parent = parent,
		library = library,
		theme = Themes.clean,
		callbacks = {
			onError = function(_errors: any) end,
		},
		host = host,
		platform = { viewport = R.Vector2.new(390, 844), touch = false, gamepad = false },
	})

	local renders = 0
	local originalRender = session.render
	session.render = function(self: any, ...: any): any
		renders += 1
		local result = originalRender(self, ...)
		observe(self)
		return result
	end

	local chunks = chunksOf(program, chunkSize)
	local firstVisibleChunk: number? = nil
	local failedAtChunk: number? = nil
	local errorMessage: string? = nil
	local currentChunkIndex = 0
	local ok, err = pcall(function()
		for chunkIndex, chunk in chunks do
			currentChunkIndex = chunkIndex
			session:append(chunk)
			flushDeferred(deferred, "chunks")
			if firstVisibleChunk == nil and tracker.currentCount > 0 then
				firstVisibleChunk = chunkIndex
			end
		end
		currentChunkIndex = #chunks
		session:finish()
		flushDeferred(deferred, "finish")
	end)
	if not ok then
		failedAtChunk = currentChunkIndex
		local message = tostring(err)
		errorMessage = string.match(message, "^[^\n]*") or message
	end

	local finalTree = {}
	local snapshotOk, snapshotResult = pcall(treeSnapshot, parent)
	if snapshotOk then
		finalTree = snapshotResult
	end
	local finalInstances = tracker.currentCount
	pcall(session.destroy, session)

	return {
		chunks = #chunks,
		firstVisibleChunk = firstVisibleChunk or 0,
		renders = renders,
		created = tracker.created,
		destroyed = tracker.destroyed,
		churn = tracker.churn,
		churnDetails = tracker.churnDetails,
		layoutShifts = tracker.layoutShifts,
		layoutShiftDetails = tracker.layoutShiftDetails,
		finalInstances = finalInstances,
		finalTree = finalTree,
		error = errorMessage,
		failedAtChunk = failedAtChunk,
	}
end

function Lib.measureOneshot(program: string): { any }
	resetFakeTasks()
	local parent = R.Instance.new("Folder")
	local tracker, instanceFactory, observe = makeTracker()
	local deferred: { () -> () } = {}
	local host = makeHost(instanceFactory)
	host.defer = function(fn: () -> ())
		table.insert(deferred, fn)
	end
	local session = Session.new({
		parent = parent,
		library = library,
		theme = Themes.clean,
		callbacks = {
			onError = function(_errors: any) end,
		},
		host = host,
		platform = { viewport = R.Vector2.new(390, 844), touch = false, gamepad = false },
	})
	local originalRender = session.render
	session.render = function(self: any, ...: any): any
		local result = originalRender(self, ...)
		observe(self)
		return result
	end
	local ok, err = pcall(function()
		session:setResponse(program, false)
		flushDeferred(deferred, "oneshot")
	end)
	local tree = {}
	local snapshotOk, snapshotResult = pcall(treeSnapshot, parent)
	if snapshotOk then
		tree = snapshotResult
	end
	local instances = tracker.currentCount
	pcall(session.destroy, session)
	return {
		tree = tree,
		instances = instances,
		error = if ok then nil else tostring(err),
	}
end

function Lib.compareTrees(actual: any, expected: any): (boolean, string?)
	local diff = diffTrees(actual, expected)
	return diff == nil, diff
end

-- Run every example through 1/8/32-character chunks plus a one-shot reference render.
function Lib.runSuite(options: any?): any
	local opts = options or {}
	local chunkSizes: { number } = opts.chunkSizes or Lib.CHUNK_SIZES
	local examples = opts.examples or readExamples()
	installEnvironment()
	local ok, result = xpcall(function(): any
		resetFakeTasks()

		local rows: { any } = {}
		local byChunkSize: { [number]: { any } } = {}
		local oneshots: { [string]: any } = {}
		for _, example in examples do
			oneshots[example.name] = Lib.measureOneshot(example.text)
		end
		for _, chunkSize in chunkSizes do
			byChunkSize[chunkSize] = {}
			for _, example in examples do
				local row = Lib.measureStream(example.text, chunkSize)
				row.name = example.name
				row.chunkSize = chunkSize
				row.bytes = #example.text
				local oneshot = oneshots[example.name]
				local matches, diff
				if oneshot.error ~= nil then
					matches = false
					diff = "one-shot render error: " .. tostring(oneshot.error)
				elseif row.error ~= nil then
					matches = false
					diff = string.format(
						"stream render error at chunk %s: %s",
						tostring(row.failedAtChunk),
						tostring(row.error)
					)
				else
					matches, diff = Lib.compareTrees(row.finalTree, oneshot.tree)
				end
				row.matchesOneshot = matches
				row.diff = diff
				row.finalTree = nil
				table.insert(rows, row)
				byChunkSize[chunkSize][example.name] = row
			end
		end

		return {
			chunkSizes = chunkSizes,
			examples = examples,
			rows = rows,
			byChunkSize = byChunkSize,
		}
	end, debug.traceback)
	restoreEnvironment()
	if not ok then
		error(result, 0)
	end
	return result
end

return Lib
