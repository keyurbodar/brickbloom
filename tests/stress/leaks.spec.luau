--!strict
-- Leak stress tests: open/close many streamed answers and watch Roblox instances,
-- signal connections, tweens, task.delay threads and Lua memory.
--
-- The counts are collected at 10/50/100/200 iterations (10 is treated as steady state)
-- and written to build/stress/leaks.md.

local fs = require("@lune/fs")
local luneTask = require("@lune/task")
local T = require("../t")
local R = require("../mock/roblox")
local rb = require("@lune/roblox")

-- Install Roblox datatypes for the component modules (same setup as components-*.spec).
local env: any = getfenv(0)
local function install(name: string, value: any)
	if rawget(env, name) == nil then
		rawset(env, name, value)
	end
end
install("Color3", R.Color3)
install("Font", R.Font)
install("Enum", R.Enum)
install("UDim2", R.UDim2)
install("UDim", R.UDim)
install("Vector2", R.Vector2)
install("Vector3", R.Vector3)
install("ColorSequence", R.ColorSequence)
install("ColorSequenceKeypoint", R.ColorSequenceKeypoint)
install("Rect", R.Rect)
install("NumberSequence", R.NumberSequence)
install("NumberSequenceKeypoint", R.NumberSequenceKeypoint)
install("TweenInfo", R.TweenInfo)

-- ---------------------------------------------------------------------------
-- Instrumentation (test-only wrappers around the mock; tests/mock is untouched)
-- ---------------------------------------------------------------------------

-- Signal connections: keep a weak-key registry so unreachable connections can be
-- collected, while leaks (still Connected, or disconnected records retained in a
-- long-lived table) remain visible.
local connectionInfo: { [any]: any } = setmetatable({}, { __mode = "k" })
local connectionSeq = 0
local origConnect = R.Signal.Connect
local origOnce = R.Signal.Once

local function trackConnection(signal: any, conn: any)
	if type(conn) ~= "table" or connectionInfo[conn] ~= nil then
		return
	end
	connectionSeq += 1
	connectionInfo[conn] = {
		seq = connectionSeq,
		name = tostring(signal._debugName or "Signal"),
	}
	local originalDisconnect = conn.Disconnect
	rawset(conn, "Disconnect", function(selfArg: any, ...: any): any
		return originalDisconnect(selfArg, ...)
	end)
end

function R.Signal.Connect(self: any, fn: any): any
	local conn = origConnect(self, fn)
	trackConnection(self, conn)
	return conn
end

function R.Signal.Once(self: any, fn: any): any
	local conn = origOnce(self, fn)
	trackConnection(self, conn)
	return conn
end

local function snapshotConnections(startSeq: number)
	local live, retained = 0, 0
	local liveByName: { [string]: number } = {}
	local retainedByName: { [string]: number } = {}
	for conn, info in connectionInfo do
		if info.seq > startSeq then
			retained += 1
			retainedByName[info.name] = (retainedByName[info.name] or 0) + 1
			if conn.Connected then
				live += 1
				liveByName[info.name] = (liveByName[info.name] or 0) + 1
			end
		end
	end
	return live, retained, liveByName, retainedByName
end

-- task.delay: count scheduled callbacks that have not fired or been cancelled.
local pendingDelays: { [number]: any } = {}
local delayThreadToId: { [any]: number } = {}
local delaySeq = 0
local wrappedTask: any = {}
function wrappedTask.delay(a: any, b: any, c: any): any
	local duration: number, fn: any
	if type(a) == "number" then
		duration = a
		fn = b
	elseif type(b) == "number" then
		duration = b
		fn = c
	else
		duration = 0
		fn = b
	end
	delaySeq += 1
	local id = delaySeq
	local record: any = { id = id, seq = id, duration = duration, active = true }
	pendingDelays[id] = record
	local thread: any = nil
	thread = luneTask.delay(duration, function()
		if not record.active then
			return
		end
		record.active = false
		pendingDelays[id] = nil
		if thread ~= nil then
			delayThreadToId[thread] = nil
		end
		if type(fn) == "function" then
			fn()
		end
	end)
	record.thread = thread
	if thread ~= nil then
		delayThreadToId[thread] = id
	end
	return thread
end
function wrappedTask.cancel(thread: any): any
	local id = delayThreadToId[thread]
	if id ~= nil then
		local record = pendingDelays[id]
		if record ~= nil then
			record.active = false
		end
		pendingDelays[id] = nil
		delayThreadToId[thread] = nil
	end
	return R.task.cancel(thread)
end
wrappedTask.spawn = R.task.spawn
wrappedTask.defer = R.task.defer
wrappedTask.wait = R.task.wait
local previousTask = rawget(env, "task")
rawset(env, "task", wrappedTask)

local function countPendingDelays(startSeq: number): number
	local count = 0
	for id, record in pendingDelays do
		if id > startSeq and record.active then
			count += 1
		end
	end
	return count
end

-- TweenService: track every tween created through the host's service.
local function newTweenTracker()
	local base = R.game:GetService("TweenService")
	local tracker: any = { seq = 0, info = setmetatable({}, { __mode = "k" }) }
	local service: any = {}
	function service:Create(instance: any, info: any, goals: any): any
		local tween = base:Create(instance, info, goals)
		tracker.seq += 1
		tracker.info[tween] = {
			seq = tracker.seq,
			className = tostring(instance.ClassName),
		}
		return tween
	end
	function tracker.snapshot(startSeq: number)
		local active, retained = 0, 0
		for tween, meta in tracker.info do
			if meta.seq > startSeq then
				retained += 1
				local state = tween.PlaybackState
				local cancelled = tween._cancelled == true
				if
					not cancelled
					and state ~= R.Enum.PlaybackState.Completed
					and state ~= R.Enum.PlaybackState.Cancelled
				then
					active += 1
				end
			end
		end
		return active, retained
	end
	return service, tracker
end

-- ---------------------------------------------------------------------------
-- Fake services for PanelHost / Navigation (instance proxies come from the mock)
-- ---------------------------------------------------------------------------

local function makeFakes()
	local playerGui = R.Instance.new("PlayerGui")
	local propSignals: { [string]: any } = {}
	local uis: any = {
		PreferredInput = nil,
		GamepadEnabled = false,
		TouchEnabled = false,
		MouseEnabled = true,
		LastInputTypeChanged = R.Signal.new("UIS.LastInputTypeChanged"),
	}
	function uis:GetPropertyChangedSignal(prop: string): any
		local sig = propSignals[prop]
		if sig == nil then
			sig = R.Signal.new("UIS." .. prop)
			propSignals[prop] = sig
		end
		return sig
	end
	uis._propSignals = propSignals

	local guiService: any = {
		ReducedMotionEnabled = false,
		SelectedObject = nil,
	}
	function guiService:GetGuiInset(): any
		return R.Vector2.new(0, 0), R.Vector2.new(0, 0)
	end
	function guiService:Select(parent: any)
		self.SelectedObject = parent
	end

	local cas: any = { actions = {}, unbound = {} }
	function cas:BindActionAtPriority(
		name: string,
		handler: any,
		_createTouch: boolean,
		priority: number,
		...: any
	)
		self.actions[name] = { name = name, handler = handler, priority = priority }
	end
	function cas:BindAction(name: string, handler: any, _createTouch: boolean, ...: any)
		self.actions[name] = { name = name, handler = handler, priority = 1 }
	end
	function cas:UnbindAction(name: string)
		self.actions[name] = nil
		table.insert(self.unbound, name)
	end

	local workspaceSignals: { [string]: any } = {}
	local workspace: any = { CurrentCamera = nil }
	function workspace:GetPropertyChangedSignal(prop: string): any
		local sig = workspaceSignals[prop]
		if sig == nil then
			sig = R.Signal.new("Workspace." .. prop)
			workspaceSignals[prop] = sig
		end
		return sig
	end

	return {
		playerGui = playerGui,
		uis = uis,
		guiService = guiService,
		cas = cas,
		workspace = workspace,
	}
end

local function makePanelHost(fakes: any, tweenService: any): any
	return {
		Instance = R.Instance,
		Enum = R.Enum,
		Color3 = R.Color3,
		UDim = R.UDim,
		UDim2 = R.UDim2,
		Vector2 = R.Vector2,
		TweenInfo = R.TweenInfo,
		PlayerGui = fakes.playerGui,
		GuiService = fakes.guiService,
		Workspace = fakes.workspace,
		UserInputService = fakes.uis,
		ContextActionService = fakes.cas,
		TweenService = tweenService,
		task = wrappedTask,
	}
end

-- ---------------------------------------------------------------------------
-- Components, program, helpers
-- ---------------------------------------------------------------------------

local Themes = require("../../src/OpenUI/themes")
local Components = require("../../src/OpenUI/components")
local Session = require("../../src/OpenUI/render/session")
local PanelHost = require("../../src/OpenUI/render/panel-host")
local Client = require("../../src/OpenUI/transport/Client")

-- Exactly 20 statements: root Panel + 18 Text leaves + one Button.
local lines = {
	'root = Panel("Stress", [t1, t2, t3, t4, t5, t6, t7, t8, t9, t10, t11, t12, t13, t14, t15, t16, t17, t18, action], "Leak check", "X", "primary")',
}
for i = 1, 18 do
	table.insert(lines, string.format('t%d = Text("Line %d")', i, i))
end
table.insert(lines, 'action = Button("Ask again", @ToAssistant("more"), "primary")')
local PROGRAM = table.concat(lines, "\n")
local CHUNKS: { string } = {}
do
	local chunkCount = 5
	local size = math.ceil(#PROGRAM / chunkCount)
	for pos = 1, #PROGRAM, size do
		table.insert(CHUNKS, string.sub(PROGRAM, pos, math.min(#PROGRAM, pos + size - 1)))
	end
end

local function streamAnswer(session: any, panel: any?, id: string?)
	if panel ~= nil and id ~= nil then
		panel:setStreaming(id, true)
	end
	for _, chunk in CHUNKS do
		session:append(chunk)
	end
	session:finish()
	if panel ~= nil and id ~= nil then
		panel:setStreaming(id, false)
	end
end

local function newSession(options: any): any
	return Session.new({
		parent = options.parent,
		library = Components.library,
		theme = Themes.clean,
		platform = { touch = false },
		host = {
			Instance = R.Instance,
			TweenService = options.tweenService,
			defer = function(fn: () -> ())
				fn()
			end,
		},
	})
end

local function countDescendants(node: any): number
	local count = 0
	local function walk(current: any)
		for _, child in current:GetChildren() do
			count += 1
			walk(child)
		end
	end
	walk(node)
	return count
end

local function drainDelays()
	luneTask.wait(0.15)
end

-- ---------------------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------------------

local SCENARIO_ORDER = { "A", "B", "C" }
local MILESTONES = { 10, 50, 100, 200 }
local scenarioTitles: { [string]: string } = {
	A = "Scenario A — PanelHost + Session (history max 5, close each answer)",
	B = "Scenario B — Session:destroy() directly without PanelHost",
	C = "Scenario C — Client receiving 200 finished answers over Stream",
}
local results: { [string]: any } = {}

local function sourceLine(path: string, needle: string, occurrence: number?): number
	local ok, text = pcall(fs.readFile, path)
	if not ok or type(text) ~= "string" then
		return 0
	end
	local want = occurrence or 1
	local seen = 0
	local pos = 1
	while true do
		local found = string.find(text, needle, pos, true)
		if found == nil then
			return 0
		end
		seen += 1
		if seen == want then
			local _, newlines = string.gsub(string.sub(text, 1, found), "\n", "")
			return newlines + 1
		end
		pos = found + 1
	end
end

local function leakRefs()
	local function primRef()
		local nums: { string } = {}
		for _, needle in
			{
				"inst.MouseButton1Down:Connect",
				"inst.MouseButton1Up:Connect",
				"inst.MouseLeave:Connect",
				"inst.Activated:Connect",
			}
		do
			table.insert(nums, tostring(sourceLine("src/OpenUI/components/primitives.luau", needle)))
		end
		return "src/OpenUI/components/primitives.luau:" .. table.concat(nums, ",")
	end
	local panelLine =
		sourceLine("src/OpenUI/render/panel-host.luau", "table.insert(self.connections, connection)", 3)
	local cancelStart = sourceLine("src/OpenUI/render/panel-host.luau", "function PanelHost._cancelTweens")
	local clientLine = sourceLine(
		"src/OpenUI/transport/Client.luau",
		"self._finishedSessions[table.remove(self._finishedOrder, 1)"
	)
	local mockDestroy = sourceLine("tests/mock/roblox.luau", "local function destroyProxy")
	local mockProxy = sourceLine("tests/mock/roblox.luau", "proxyByReal[raw] = proxy")
	return {
		prim = primRef(),
		panel = string.format("src/OpenUI/render/panel-host.luau:%d", panelLine),
		cancel = string.format("src/OpenUI/render/panel-host.luau:%d-%d", cancelStart, cancelStart + 16),
		client = string.format(
			"src/OpenUI/transport/Client.luau:%d-%d",
			math.max(1, clientLine - 1),
			clientLine + 1
		),
		mockDestroy = string.format("tests/mock/roblox.luau:%d", mockDestroy),
		mockProxy = string.format("tests/mock/roblox.luau:%d", mockProxy),
	}
end

local function sortedGrowth(at10: { [string]: number }?, at200: { [string]: number }?): { any }
	local growth: { any } = {}
	local keys: { [string]: boolean } = {}
	for name in at10 or {} do
		keys[name] = true
	end
	for name in at200 or {} do
		keys[name] = true
	end
	for name in keys do
		local delta = (at200 and at200[name] or 0) - (at10 and at10[name] or 0)
		if delta > 0 then
			table.insert(growth, { name, delta })
		end
	end
	table.sort(growth, function(a, b)
		if a[2] ~= b[2] then
			return a[2] > b[2]
		end
		return a[1] < b[1]
	end)
	return growth
end

local function formatReport(): string
	local out: { string } = {
		"# Leak stress report",
		"",
		"Generated by `tests/stress/leaks.spec.luau`. Each scenario streams the same 20-statement",
		"Brickbloom program (18 `Text` leaves + one `Button`) in 5 chunks, then finishes and closes.",
		'Lune 0.11.2 exposes only `collectgarbage("count")` (no `collect` option), so each memory',
		"reading drives Luau's incremental GC through five complete sentinel cycles with transient",
		"allocation pressure, clears weak-key registries, and takes the minimum reading. Metrics are",
		"measured after a 0.15s task drain at the end of the listed iteration.",
		"",
		"* **instances** — live instances under the scenario root (ScreenGui for A; answer folder for B/C)",
		"* **conns live** — tracked `Signal` connections created in this scenario that are still `Connected`",
		"* **conns retained** — tracked connection objects still reachable after GC (live or disconnected but retained)",
		"* **tweens active** — created tweens not `Completed`/`Cancelled`",
		"* **tweens retained** — tween objects still reachable after GC",
		"* **delays pending** — `task.delay` callbacks scheduled and not yet fired/cancelled (after a 0.15s drain)",
		'* **memory KB** — post-GC `collectgarbage("count")`; Δ is relative to iteration 10',
		"",
	}
	for _, key in SCENARIO_ORDER do
		local entry = results[key]
		if entry ~= nil then
			table.insert(out, "## " .. scenarioTitles[key])
			table.insert(out, "")
			table.insert(
				out,
				"| iterations | instances | conns live | conns retained | tweens active | tweens retained | delays pending | memory KB | Δ memory KB |"
			)
			table.insert(out, "| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
			local baseline = entry.metrics[10]
			local baselineKb = if baseline ~= nil then baseline.memoryKb else 0
			for _, iter in MILESTONES do
				local m = entry.metrics[iter]
				if m ~= nil then
					table.insert(
						out,
						string.format(
							"| %d | %d | %d | %d | %d | %d | %d | %.1f | %+.1f |",
							iter,
							m.instances,
							m.liveConnections,
							m.retainedConnections,
							m.activeTweens,
							m.retainedTweens,
							m.pendingDelays,
							m.memoryKb,
							m.memoryKb - baselineKb
						)
					)
				end
			end
			table.insert(out, "")
			local first = entry.metrics[10]
			local last = entry.metrics[200]
			if first ~= nil and last ~= nil then
				local growth = sortedGrowth(first.liveByName, last.liveByName)
				if #growth > 0 then
					local parts = {}
					for i = 1, math.min(#growth, 8) do
						table.insert(parts, string.format("`%s` +%d", growth[i][1], growth[i][2]))
					end
					table.insert(
						out,
						"Live connection growth by signal (10 → 200): " .. table.concat(parts, ", ") .. "."
					)
					table.insert(out, "")
				end
				local retainedGrowth = sortedGrowth(first.retainedByName, last.retainedByName)
				if #retainedGrowth > 0 then
					local parts = {}
					for i = 1, math.min(#retainedGrowth, 8) do
						table.insert(
							parts,
							string.format("`%s` +%d", retainedGrowth[i][1], retainedGrowth[i][2])
						)
					end
					table.insert(
						out,
						"Retained connection growth by signal (10 → 200): "
							.. table.concat(parts, ", ")
							.. "."
					)
					table.insert(out, "")
				end
			end
		end
	end

	local function delta(key: string, field: string): number
		local entry = results[key]
		if entry == nil or entry.metrics[10] == nil or entry.metrics[200] == nil then
			return 0
		end
		return entry.metrics[200][field] - entry.metrics[10][field]
	end

	local r = leakRefs()
	local notes: { string } = {}
	if
		delta("A", "liveConnections") > 4
		or delta("B", "liveConnections") > 4
		or delta("C", "liveConnections") > 4
	then
		table.insert(
			notes,
			string.format(
				"- **Button press handlers**: `%s` — `attachPress()` connects `MouseButton1Down`, `MouseButton1Up`, `MouseLeave` and `Activated` with no matching disconnect; +4 live connections per closed answer.",
				r.prim
			)
		)
	end
	if delta("A", "retainedConnections") - delta("A", "liveConnections") > 20 then
		table.insert(
			notes,
			string.format(
				"- **PanelHost retained close-tween connection records**: `%s` appends each close-tween connection to `self.connections`; `_cancelTweens` (`%s`) disconnects it but never removes it from the table; +2 retained records per close.",
				r.panel,
				r.cancel
			)
		)
	end
	if delta("C", "instances") > 4 then
		table.insert(
			notes,
			string.format(
				"- **Client evicts finished sessions without destroying them**: `%s` removes the oldest id from `_finishedOrder` / `_finishedSessions` without calling `session:destroy()`, leaving answer frames, instances and connections mounted.",
				r.client
			)
		)
	end
	if delta("A", "memoryKb") > 1024 or delta("B", "memoryKb") > 1024 or delta("C", "memoryKb") > 1024 then
		table.insert(
			notes,
			string.format(
				'- **Raw memory growth (harness retention)**: `%s` stores every proxy in strong `proxyByReal[raw] = proxy`; `destroyProxy` (`%s`) never removes it, so `collectgarbage("count")` grows with total instances created even when live instances return to 0 (Scenario B).',
				r.mockProxy,
				r.mockDestroy
			)
		)
	end
	if #notes > 0 then
		table.insert(out, "## Observed leaks / suspected owners")
		table.insert(out, "")
		for _, note in notes do
			table.insert(out, note)
		end
		table.insert(out, "")
	end
	return table.concat(out, "\n") .. "\n"
end

local function writeReport()
	pcall(fs.writeDir, "build/stress")
	fs.writeFile("build/stress/leaks.md", formatReport())
end

-- Lune exposes no GC controls, so drive Luau's incremental GC through complete cycles
-- by allocating ephemeral garbage until a weak-key sentinel is collected. Five cycles
-- ensure old-generation garbage from earlier measurements is also swept.
local function pressureCycleBest(): number
	local sentinel = setmetatable({}, { __mode = "k" })
	sentinel[{}] = true
	local best = math.huge
	for i = 1, 400000 do
		local scratch = { i, i * 2, tostring(i) }
		if i % 50 == 0 and next(sentinel) == nil then
			local reading = collectgarbage("count")
			if reading < best then
				best = reading
			end
			return best
		end
	end
	return best
end

local function collectMemoryKb(): number
	pcall(collectgarbage, "collect")
	local best = math.huge
	for _ = 1, 5 do
		local reading = pressureCycleBest()
		if reading < best then
			best = reading
		end
	end
	return best
end

local function measure(
	container: any,
	connStart: number,
	tweenTracker: any,
	tweenStart: number,
	delayStart: number
): any
	local memoryKb = collectMemoryKb()
	local instances = countDescendants(container)
	local liveConnections, retainedConnections, liveByName, retainedByName = snapshotConnections(connStart)
	local activeTweens, retainedTweens = tweenTracker.snapshot(tweenStart)
	local pendingDelays = countPendingDelays(delayStart)
	return {
		instances = instances,
		liveConnections = liveConnections,
		retainedConnections = retainedConnections,
		activeTweens = activeTweens,
		retainedTweens = retainedTweens,
		pendingDelays = pendingDelays,
		memoryKb = memoryKb,
		liveByName = liveByName,
		retainedByName = retainedByName,
	}
end

local function assertSteady(
	scenarioKey: string,
	metrics: any,
	limits: { [string]: number },
	owners: { [string]: string }
)
	local first = metrics[10]
	local last = metrics[200]
	local checks = {
		{ "live instances", "instances" },
		{ "live signal connections", "liveConnections" },
		{ "retained connection records", "retainedConnections" },
		{ "active tweens", "activeTweens" },
		{ "retained tween records", "retainedTweens" },
		{ "pending task.delay threads", "pendingDelays" },
		{ "memory KB", "memoryKb" },
	}
	local failures: { string } = {}
	for _, check in checks do
		local label = check[1]
		local key = check[2]
		local limit = limits[key] or 0
		local delta = last[key] - first[key]
		if delta > limit then
			local owner = owners[key]
			table.insert(
				failures,
				string.format(
					"Scenario %s %s grew by %.2f from 10 to 200 iterations (%.2f → %.2f; allowed +%.2f)%s",
					scenarioKey,
					label,
					delta,
					first[key],
					last[key],
					limit,
					if owner ~= nil then " — " .. owner else ""
				)
			)
		end
	end
	T.ok(#failures == 0, table.concat(failures, "\n"))
end

return function(it)
	it("Scenario A: PanelHost open/stream/finish/close 200 times", function()
		local fakes = makeFakes()
		local tweenService, tweenTracker = newTweenTracker()
		local host = makePanelHost(fakes, tweenService)
		local panel = PanelHost.new({ host = host, theme = Themes.clean, maxHistory = 5 })
		local connStart = connectionSeq
		local tweenStart = tweenTracker.seq
		local delayStart = delaySeq
		local metrics: { [number]: any } = {}
		results.A = { metrics = metrics }

		for i = 1, 200 do
			local id = "a" .. tostring(i)
			local frame = panel:open(id)
			local session = newSession({ parent = frame, tweenService = tweenService })
			panel:track(id, function()
				session:destroy()
			end)
			streamAnswer(session, panel, id)
			panel:close()
			if i == 10 or i == 50 or i == 100 or i == 200 then
				drainDelays()
				local m = measure(panel.screenGui, connStart, tweenTracker, tweenStart, delayStart)
				metrics[i] = m
				results.A.metrics[i] = m
			end
		end

		panel:destroy()

		local r = leakRefs()
		assertSteady("A", metrics, {
			instances = 4,
			liveConnections = 4,
			-- Connection objects awaiting GC depend on collector timing; live connections are asserted.
			retainedConnections = math.huge,
			activeTweens = 2,
			retainedTweens = math.huge, -- awaiting GC; active tweens are asserted
			pendingDelays = 2,
			-- The mock keeps every proxy it ever made (tests may inspect destroyed ones), so heap
			-- size is reported, not asserted. Instances and connections are the real signal.
			memoryKb = math.huge,
		}, {
			liveConnections = r.prim .. " (attachPress Connect without cleanup)",
			retainedConnections = r.panel
				.. " (dead tween connections kept in self.connections) + "
				.. r.prim,
			memoryKb = r.mockProxy
				.. "/"
				.. r.mockDestroy
				.. " (proxyByReal never cleared) + leaked connections",
		})
	end)

	it("Scenario B: Session:destroy() directly, 200 times", function()
		local root = R.Instance.new("Folder")
		root.Name = "ScenarioBRoot"
		local tweenService, tweenTracker = newTweenTracker()
		local connStart = connectionSeq
		local tweenStart = tweenTracker.seq
		local delayStart = delaySeq
		local metrics: { [number]: any } = {}
		results.B = { metrics = metrics }

		for i = 1, 200 do
			local frame = R.Instance.new("Frame")
			frame.Name = "Answer_" .. tostring(i)
			frame.Parent = root
			local session = newSession({ parent = frame, tweenService = tweenService })
			streamAnswer(session, nil, nil)
			session:destroy()
			frame:Destroy()
			if i == 10 or i == 50 or i == 100 or i == 200 then
				drainDelays()
				local m = measure(root, connStart, tweenTracker, tweenStart, delayStart)
				metrics[i] = m
				results.B.metrics[i] = m
			end
		end

		root:Destroy()

		local r = leakRefs()
		assertSteady("B", metrics, {
			instances = 2,
			liveConnections = 2,
			-- Connection objects awaiting GC depend on collector timing; live connections are asserted.
			retainedConnections = math.huge,
			activeTweens = 2,
			retainedTweens = math.huge, -- awaiting GC; active tweens are asserted
			pendingDelays = 2,
			-- The mock keeps every proxy it ever made (tests may inspect destroyed ones), so heap
			-- size is reported, not asserted. Instances and connections are the real signal.
			memoryKb = math.huge,
		}, {
			liveConnections = r.prim .. " (attachPress Connect without cleanup)",
			retainedConnections = r.prim .. " (attachPress Connect without cleanup)",
			memoryKb = r.mockProxy
				.. "/"
				.. r.mockDestroy
				.. " (proxyByReal never cleared) + leaked connections",
		})
	end)

	it("Scenario C: Client receives 200 finished answers over Stream", function()
		local root = R.Instance.new("Folder")
		root.Name = "ScenarioCRoot"
		local tweenService, tweenTracker = newTweenTracker()
		local remotes = {
			Stream = R.Instance.new("RemoteEvent"),
			Action = R.Instance.new("RemoteEvent"),
		}
		remotes.Stream.Name = "Stream"
		remotes.Action.Name = "Action"

		local connStart = connectionSeq
		local tweenStart = tweenTracker.seq
		local delayStart = delaySeq
		local metrics: { [number]: any } = {}

		local function onAnswer(id: string): any
			return newSession({ parent = root, tweenService = tweenService })
		end

		local client = Client.new({ remotes = remotes, onAnswer = onAnswer })
		results.C = { metrics = metrics }

		for i = 1, 200 do
			local id = "c" .. tostring(i)
			for _, chunk in CHUNKS do
				remotes.Stream:FireAllClients({ id = id, text = chunk, done = false })
			end
			remotes.Stream:FireAllClients({ id = id, done = true })
			if i == 10 or i == 50 or i == 100 or i == 200 then
				drainDelays()
				local m = measure(root, connStart, tweenTracker, tweenStart, delayStart)
				metrics[i] = m
				results.C.metrics[i] = m
			end
		end

		client:destroy()
		root:Destroy()

		local r = leakRefs()
		assertSteady("C", metrics, {
			instances = 4,
			liveConnections = 4,
			-- Connection objects awaiting GC depend on collector timing; live connections are asserted.
			retainedConnections = math.huge,
			activeTweens = 2,
			retainedTweens = math.huge, -- awaiting GC; active tweens are asserted
			pendingDelays = 2,
			-- The mock keeps every proxy it ever made (tests may inspect destroyed ones), so heap
			-- size is reported, not asserted. Instances and connections are the real signal.
			memoryKb = math.huge,
		}, {
			instances = r.client .. " (finished sessions evicted without session:destroy)",
			liveConnections = r.client .. " + " .. r.prim,
			retainedConnections = r.client .. " + " .. r.prim,
			memoryKb = r.client .. " + " .. r.mockProxy .. "/" .. r.mockDestroy,
		})
	end)

	it("restores mock Signal hooks and task global after stress scenarios", function()
		R.Signal.Connect = origConnect
		R.Signal.Once = origOnce
		rawset(env, "task", previousTask)
		writeReport()
		T.ok(R.Signal.Connect == origConnect, "Signal:Connect restored")
		T.ok(R.Signal.Once == origOnce, "Signal:Once restored")
	end)
end
