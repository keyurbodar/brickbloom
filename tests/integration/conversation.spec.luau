--!strict
-- Integration: conversational loop over real Server + Client + Session, in-process remotes
-- and a scripted relay HTTP fake. No Roblox engine required.

local R = require("../mock/roblox")
local T = require("../t")
local Json = require("../../src/OpenUI/lang/json")
local Js = require("../../src/OpenUI/lang/js")
local task = require("../../src/OpenUI/lang/task")
local Message = require("../../src/OpenUI/lang/message")
local Session = require("../../src/OpenUI/render/session")
local Server = require("../../src/OpenUI/transport/Server")
local Client = require("../../src/OpenUI/transport/Client")

-- Install datatypes the component library reads at load time (Lune has them in @lune/roblox).
local g: any = getfenv(0)
local function install(name: string, value: any)
	if rawget(g, name) == nil then
		rawset(g, name, value)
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
install("NumberSequence", R.NumberSequence)
install("NumberSequenceKeypoint", R.NumberSequenceKeypoint)
install("Rect", R.Rect)
install("TweenInfo", R.TweenInfo)
install("CFrame", R.CFrame)
install("NumberRange", R.NumberRange)
install("BrickColor", R.BrickColor)

local Themes = require("../../src/OpenUI/themes")
local Components = require("../../src/OpenUI/components")
local library = Components.library

local function newSignal(): any
	local signal: any = { _handlers = {} :: { any } }
	function signal:Connect(handler: any): any
		local entry = { handler = handler, connected = true }
		table.insert(self._handlers, entry)
		return {
			Disconnect = function()
				if not entry.connected then
					return
				end
				entry.connected = false
				for i, existing in ipairs(signal._handlers) do
					if existing == entry then
						table.remove(signal._handlers, i)
						break
					end
				end
			end,
		}
	end
	function signal:Fire(...: any)
		local snapshot: { any } = {}
		for _, entry in ipairs(self._handlers) do
			local entryAny: any = entry
			if entryAny.connected then
				table.insert(snapshot, entryAny)
			end
		end
		for _, entry in ipairs(snapshot) do
			local entryAny: any = entry
			entryAny.handler(...)
		end
	end
	return signal
end

-- Fake RemoteEvents: server -> client Stream, client -> server Action, in process.
local function newRemotes(): (any, (any) -> any, { any })
	local serverAction = newSignal()
	local clientStreams: { [any]: any } = {}
	local sent: { any } = {}
	local serverRemotes: any = {
		Stream = {
			FireClient = function(_self: any, player: any, payload: any)
				table.insert(sent, { player = player, payload = payload })
				local streams = clientStreams[player]
				if streams ~= nil then
					streams.Stream.OnClientEvent:Fire(payload)
				end
			end,
		},
		Action = { OnServerEvent = serverAction },
	}
	local function clientRemotes(player: any): any
		local stream = { OnClientEvent = newSignal() }
		clientStreams[player] = { Stream = stream }
		return {
			Stream = stream,
			Action = {
				FireServer = function(_self: any, payload: any)
					serverAction:Fire(player, payload)
				end,
			},
		}
	end
	return serverRemotes, clientRemotes, sent
end

local function jsonResponse(status: number, body: any): any
	local encoded = if type(body) == "string" then body else Json.encode(body)
	return {
		Success = status >= 200 and status < 300,
		StatusCode = status,
		StatusMessage = if status == 200 then "OK" else "Error",
		Headers = {},
		Body = encoded,
	}
end

local function newFakeHttp(onRequest: (any, number) -> any): any
	local http: any = {
		requests = {} :: { any },
	}
	function http:RequestAsync(options: any): any
		table.insert(self.requests, {
			url = options.Url,
			method = options.Method,
			headers = options.Headers,
			body = options.Body,
		})
		return onRequest(options, #self.requests)
	end
	return http
end

local function urlAnswerId(url: string): string
	return string.match(url, "/answers/([^/]+)/") :: string
end

local function urlAfter(url: string): number
	local value = string.match(url, "after=(%d+)")
	return tonumber(value) :: number
end

local function waitUntil(predicate: () -> boolean, timeout: number?, label: string?)
	local limit = timeout or 3
	local started = os.clock()
	while not predicate() do
		if os.clock() - started > limit then
			error("timed out waiting" .. (if label then ": " .. label else ""), 2)
		end
		task.wait(0.005)
	end
end

local function doneCount(sent: { any }, id: string): number
	local count = 0
	for _, entry in ipairs(sent) do
		local payload = entry.payload
		if payload.done == true and payload.id == id then
			count += 1
		end
	end
	return count
end

local function newSessionRecorder(): (any, any)
	local record: any = {
		chunks = {} :: { string },
		finishCount = 0,
		actionResults = {} :: { any },
		destroyCount = 0,
	}
	local session: any = {}
	function session:append(text: string)
		table.insert(record.chunks, text)
	end
	function session:finish()
		record.finishCount += 1
	end
	function session:actionResult(result: any)
		table.insert(record.actionResults, result)
	end
	function session:destroy()
		record.destroyCount += 1
	end
	return session, record
end

local function makeLogSink(): (any, { string })
	local logs: { string } = {}
	local function logger(...: any)
		local parts: { string } = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring(select(i, ...))
		end
		table.insert(logs, table.concat(parts, " "))
	end
	return logger, logs
end

local function countLogs(logs: { string }, needle: string): number
	local count = 0
	for _, line in ipairs(logs) do
		if string.find(line, needle, 1, true) ~= nil then
			count += 1
		end
	end
	return count
end

local function allInstances(parent: any): { any }
	local out: { any } = {}
	local function walk(inst: any)
		for _, child in ipairs(inst:GetChildren()) do
			table.insert(out, child)
			walk(child)
		end
	end
	walk(parent)
	return out
end

local function findButtonWithText(parent: any, text: string): any
	for _, inst in ipairs(allInstances(parent)) do
		if inst.ClassName == "TextButton" and inst.Text == text then
			return inst
		end
	end
	return nil
end

local function hasTextLabel(parent: any, text: string): boolean
	for _, inst in ipairs(allInstances(parent)) do
		if inst.ClassName == "TextLabel" and inst.Text == text then
			return true
		end
	end
	return false
end

local function newSession(parent: any, onAction: (any) -> ()): any
	return Session.new({
		parent = parent,
		library = library,
		theme = Themes.clean,
		callbacks = { onAction = onAction },
		host = {
			Instance = R.Instance,
			TweenService = R.TweenService,
			defer = function(fn: () -> ())
				fn()
			end,
		},
		platform = { viewport = R.Vector2.new(390, 844), touch = false, gamepad = false },
	})
end

local ANSWER_ONE = table.concat({
	'root = Panel("Shop", [ask])',
	'ask = Button("Tell me more", @ToAssistant("Tell me more", {itemId: "iron_sword"}))',
}, "\n")

local ANSWER_TWO = table.concat({
	'root = Panel("Second", [note])',
	'note = Text("Second answer")',
}, "\n")

return function(it)
	it("clicking an @ToAssistant button sends the follow-up and opens answer 2 as a new session", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = { UserId = 101 }
		local posts: { any } = {}
		local logs = {}
		local logger
		logger, logs = makeLogSink()

		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posts, body)
				return jsonResponse(200, { id = "ans-loop-" .. tostring(#posts) })
			end
			local id = urlAnswerId(options.Url)
			if urlAfter(options.Url) == 0 then
				local text = if id == "ans-loop-1" then ANSWER_ONE else ANSWER_TWO
				return jsonResponse(200, { chunks = { { seq = 1, text = text } }, done = true })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)

		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return false
				end,
			},
			pollInterval = 0.005,
			batchInterval = 0.001,
			logger = logger,
		})

		local clientObj: any = nil
		local answerIds: { string } = {}
		local parents: { [string]: any } = {}
		local sessions: { [string]: any } = {}
		clientObj = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(id: string)
				table.insert(answerIds, id)
				local parent = R.Instance.new("Folder")
				parents[id] = parent
				local session = newSession(parent, function(event: any)
					clientObj:sendAction(id, event)
				end)
				sessions[id] = session
				return session
			end,
		})

		local id1, err1 = server:ask(player, "Show me the shop")
		T.eq(err1, nil)
		T.eq(id1, "ans-loop-1")
		waitUntil(function()
			return doneCount(sent, "ans-loop-1") == 1
		end, 2, "answer 1 done")
		T.eq(answerIds, { "ans-loop-1" })

		local button = findButtonWithText(parents["ans-loop-1"], "Tell me more")
		T.ok(button ~= nil, "reconciled TextButton for @ToAssistant should exist")
		button.Activated:Fire()

		waitUntil(function()
			return #posts >= 2 and doneCount(sent, "ans-loop-2") == 1
		end, 2, "answer 2 done")

		T.eq(#posts, 2)
		local messages = posts[2].messages
		T.eq(#messages, 3)
		T.eq(messages[1], { role = "user", content = "Show me the shop" })
		T.eq(messages[2], { role = "assistant", content = ANSWER_ONE })
		T.eq(messages[3].role, "user")
		T.ok(
			type(messages[3].content) == "string"
				and string.find(messages[3].content, "Tell me more", 1, true) ~= nil,
			"follow-up message should carry the clicked button message"
		)

		T.eq(answerIds, { "ans-loop-1", "ans-loop-2" }, "answer 2 opens as a new session")
		T.ok(sessions["ans-loop-1"] ~= sessions["ans-loop-2"], "sessions are distinct")
		T.ok(hasTextLabel(parents["ans-loop-2"], "Second answer"), "answer 2 rendered in its own session")
		T.eq(countLogs(logs, "continue_conversation failed"), 0)

		clientObj:destroy()
		server:destroy()
	end)

	-- Spec prompt.md 6.3 "Reference format": the follow-up user turn carries the click, the
	-- form state and the @ToAssistant context in a marked context section.
	it("hidden @ToAssistant context reaches the relay in the spec's stored user-turn form", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = { UserId = 102 }
		local posts: { any } = {}
		local logs: { string } = {}
		local logger
		logger, logs = makeLogSink()

		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posts, body)
				return jsonResponse(200, { id = "ans-ctx-" .. tostring(#posts) })
			end
			local id = urlAnswerId(options.Url)
			if urlAfter(options.Url) == 0 then
				local text = if id == "ans-ctx-1" then ANSWER_ONE else ANSWER_TWO
				return jsonResponse(200, { chunks = { { seq = 1, text = text } }, done = true })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)

		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return false
				end,
			},
			pollInterval = 0.005,
			batchInterval = 0.001,
			logger = logger,
		})

		local clientObj: any = nil
		local parents: { [string]: any } = {}
		local actionEvents: { any } = {}
		clientObj = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(id: string)
				local parent = R.Instance.new("Folder")
				parents[id] = parent
				return newSession(parent, function(event: any)
					table.insert(actionEvents, event)
					clientObj:sendAction(id, event)
				end)
			end,
		})

		local id1, err1 = server:ask(player, "Show me the shop")
		T.eq(err1, nil)
		T.eq(id1, "ans-ctx-1")
		waitUntil(function()
			return doneCount(sent, "ans-ctx-1") == 1
		end, 2, "answer 1 done")

		local button = findButtonWithText(parents["ans-ctx-1"], "Tell me more")
		T.ok(button ~= nil)
		button.Activated:Fire()

		waitUntil(function()
			return #posts >= 2 and doneCount(sent, "ans-ctx-2") == 1
		end, 2, "answer 2 done")

		-- The Session action event already carries the hidden context to the host.
		T.eq(#actionEvents, 1)
		T.eq(Json.encode(actionEvents[1].params.context), '{"itemId":"iron_sword"}')

		local expectedUserTurn = Message.buildMessage({
			content = "Tell me more",
			context = Js.array({
				"User clicked: Tell me more",
				Js.object({}),
				Js.object({ itemId = "iron_sword" }),
			}),
		})
		T.eq(#posts, 2)
		T.eq(posts[2].messages[3].content, expectedUserTurn)

		clientObj:destroy()
		server:destroy()
	end)

	it("per-player question rate limit still rejects follow-ups within a minute", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = { UserId = 103 }
		local posts: { any } = {}
		local logs: { string } = {}
		local logger
		logger, logs = makeLogSink()
		local now = 1000

		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posts, body)
				return jsonResponse(200, { id = "ans-rate-" .. tostring(#posts) })
			end
			if urlAfter(options.Url) == 0 then
				return jsonResponse(
					200,
					{ chunks = { { seq = 1, text = 'root = Text("ok")' } }, done = true }
				)
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)

		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return false
				end,
			},
			clock = function()
				return now
			end,
			pollInterval = 0.005,
			batchInterval = 0.001,
			logger = logger,
		})

		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				local session, _record = newSessionRecorder()
				return session
			end,
		})

		local id, err = server:ask(player, "start")
		T.eq(err, nil)
		T.eq(id, "ans-rate-1")
		waitUntil(function()
			return doneCount(sent, "ans-rate-1") == 1
		end, 2, "answer 1 done")

		-- 1 initial question + 9 accepted follow-ups = 10 questions in the minute window.
		-- Follow-ups 10 and 11 (the 11th follow-up) must be rejected without another POST.
		for i = 1, 11 do
			local before = #posts
			-- Follow up on the newest answer this player was given.
			client:sendAction("ans-rate-" .. tostring(#posts), {
				type = "continue_conversation",
				humanFriendlyMessage = "follow-up " .. tostring(i),
				params = {},
			})
			if #posts == before + 1 then
				local acceptedId = "ans-rate-" .. tostring(#posts)
				waitUntil(function()
					return doneCount(sent, acceptedId) == 1
				end, 2, "answer " .. acceptedId .. " done")
			end
		end

		T.eq(#posts, 10, "only 10 questions per player per minute may be posted")
		T.eq(countLogs(logs, "question rate limit exceeded"), 2, "follow-ups 10 and 11 are rejected")
		local lastBody = posts[10].messages[#posts[10].messages]
		T.eq(lastBody, {
			role = "user",
			content = ']]>openui:content\nfollow-up 9\n]]>openui:context\n["User clicked: follow-up 9"]',
		})
		T.ok(
			countLogs(logs, "continue_conversation failed: question rate limit exceeded") >= 2,
			"rejections are logged with a clear error"
		)

		client:destroy()
		server:destroy()
	end)

	it("rejects a follow-up while an answer is still streaming without posting", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = { UserId = 104 }
		local posts: { any } = {}
		local logs: { string } = {}
		local logger
		logger, logs = makeLogSink()
		local release = false
		local polls = 0

		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posts, body)
				return jsonResponse(200, { id = "ans-slow-" .. tostring(#posts) })
			end
			polls += 1
			local id = urlAnswerId(options.Url)
			if urlAfter(options.Url) == 0 then
				return jsonResponse(200, {
					chunks = { { seq = 1, text = 'root = Text("partial")' } },
					done = false,
				})
			end
			if release then
				return jsonResponse(200, { chunks = {}, done = true })
			end
			return jsonResponse(200, { chunks = {}, done = false })
		end)

		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return false
				end,
			},
			pollInterval = 0.01,
			batchInterval = 0.001,
			logger = logger,
		})

		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				local session, _record = newSessionRecorder()
				return session
			end,
		})

		local id, err = server:ask(player, "start")
		T.eq(err, nil)
		T.eq(id, "ans-slow-1")
		waitUntil(function()
			return polls >= 2
		end, 2, "answer 1 polling while active")
		T.eq(doneCount(sent, "ans-slow-1"), 0, "answer 1 still streaming")
		T.eq(#posts, 1)

		client:sendAction("ans-slow-1", {
			type = "continue_conversation",
			humanFriendlyMessage = "too soon",
			params = {},
		})
		task.wait(0.03)

		T.eq(#posts, 1, "a follow-up while streaming must not POST to the relay")
		T.ok(
			countLogs(logs, "player already has an active answer") >= 1,
			"rejection is logged with a clear error"
		)

		release = true
		waitUntil(function()
			return doneCount(sent, "ans-slow-1") == 1
		end, 2, "answer 1 finishes")

		client:destroy()
		server:destroy()
	end)

	-- Only the player an answer was streamed to may act on it.
	it("an action event for another player's answer id is ignored", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local playerA = { UserId = 201 }
		local playerB = { UserId = 202 }
		local posts: { any } = {}
		local logs: { string } = {}
		local logger
		logger, logs = makeLogSink()

		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posts, body)
				return jsonResponse(200, { id = "ans-other-" .. tostring(#posts) })
			end
			if urlAfter(options.Url) == 0 then
				return jsonResponse(200, { chunks = { { seq = 1, text = ANSWER_TWO } }, done = true })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)

		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return false
				end,
			},
			pollInterval = 0.005,
			batchInterval = 0.001,
			logger = logger,
		})

		local clientA = Client.new({
			remotes = clientRemotes(playerA),
			onAnswer = function(_id: string)
				local session, _record = newSessionRecorder()
				return session
			end,
		})
		local clientB = Client.new({
			remotes = clientRemotes(playerB),
			onAnswer = function(_id: string)
				local session, _record = newSessionRecorder()
				return session
			end,
		})

		local idA, errA = server:ask(playerA, "player A question")
		T.eq(errA, nil)
		T.eq(idA, "ans-other-1")
		waitUntil(function()
			return doneCount(sent, "ans-other-1") == 1
		end, 2, "player A answer done")
		T.eq(#posts, 1)

		-- Player B targets player A's answer id.
		clientB:sendAction("ans-other-1", {
			type = "continue_conversation",
			humanFriendlyMessage = "hijack",
			params = {},
		})
		task.wait(0.03)

		T.eq(#posts, 1, "an action for another player's answer id must be ignored")
		T.eq(doneCount(sent, "ans-other-2"), 0, "no follow-up answer created")

		clientA:destroy()
		clientB:destroy()
		server:destroy()
	end)
end
