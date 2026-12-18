--!strict
-- Integration: Client-side robustness to messy delivery, over in-process remotes and a
-- real Session + real component library. No Roblox engine required.

local R = require("../mock/roblox")
local T = require("../t")
local Json = require("../../src/OpenUI/lang/json")
local task = require("../../src/OpenUI/lang/task")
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

local function newParent(): any
	return R.Instance.new("Folder")
end

local function countTable(t: { [any]: any }): number
	local count = 0
	for _ in pairs(t) do
		count += 1
	end
	return count
end

local function clientWithRealSession(
	player: any,
	onAction: ((string, any) -> ())?
): (any, any, { [string]: any }, { [string]: any })
	local serverRemotes, clientRemotes = newRemotes()
	local parents: { [string]: any } = {}
	local sessions: { [string]: any } = {}
	local client: any = nil
	client = Client.new({
		remotes = clientRemotes(player),
		onAnswer = function(id: string)
			local parent = newParent()
			parents[id] = parent
			local session = newSession(parent, function(event: any)
				if onAction ~= nil then
					onAction(id, event)
				end
			end)
			sessions[id] = session
			return session
		end,
	})
	return client, serverRemotes, parents, sessions
end

return function(it)
	it("drops a duplicate stream payload by its seq", function()
		local player = { UserId = 301 }
		local client, serverRemotes, _parents, sessions = clientWithRealSession(player)
		local chunk = 'root = Panel("Dup", [note])\nnote = Text("hello")'
		local payload = { id = "ans-dup-chunk", seq = 1, text = chunk, done = false }

		serverRemotes.Stream:FireClient(player, payload)
		T.eq(sessions["ans-dup-chunk"].text, chunk, "first delivery is applied")

		-- Roblox RemoteEvents are reliable, but a client must still tolerate a duplicate fire.
		serverRemotes.Stream:FireClient(player, payload)
		serverRemotes.Stream:FireClient(player, { id = "ans-dup-chunk", seq = 2, done = true })

		client:destroy()
		T.eq(sessions["ans-dup-chunk"].text, chunk, "duplicate chunk must not duplicate text in Session")
	end)

	it("ignores a second done for a finished answer", function()
		local player = { UserId = 302 }
		local calls = 0
		local serverRemotes, clientRemotes = newRemotes()
		local sessions: { [string]: any } = {}
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(id: string)
				calls += 1
				local parent = newParent()
				local session = newSession(parent, function() end)
				sessions[id] = session
				return session
			end,
		})

		serverRemotes.Stream:FireClient(
			player,
			{ id = "ans-dup-done", text = 'root = Text("hi")', done = false }
		)
		serverRemotes.Stream:FireClient(player, { id = "ans-dup-done", done = true })
		T.eq(calls, 1, "finished answer creates one session")
		local first = sessions["ans-dup-done"]

		-- The same terminal payload arrives twice.
		serverRemotes.Stream:FireClient(player, { id = "ans-dup-done", done = true })
		local finishedAfter = client._finishedSessions["ans-dup-done"]
		local orderAfter: { string } = table.clone(client._finishedOrder)

		client:destroy()
		T.eq(calls, 1, "duplicate done must not call onAnswer again")
		T.eq(first, finishedAfter, "finished session remains the original one")
		T.eq(orderAfter, { "ans-dup-done" }, "finished order has no duplicate id")
	end)

	-- Server numbers every Stream payload per answer (seq 1, 2, 3…). RemoteEvents arrive in
	-- order, so a seq at or below the last applied one can only be a duplicate: it is dropped.
	it("drops a payload whose seq is not newer than the last applied one", function()
		local player = { UserId = 303 }
		local client, serverRemotes, _parents, sessions = clientWithRealSession(player)
		local first = 'root = Panel("Order", [note])\n'
		local second = 'note = Text("late")\n'

		serverRemotes.Stream:FireClient(player, { id = "ans-ooo", seq = 2, text = first, done = false })
		serverRemotes.Stream:FireClient(player, { id = "ans-ooo", seq = 1, text = "stale", done = false })
		serverRemotes.Stream:FireClient(player, { id = "ans-ooo", seq = 3, text = second, done = true })

		client:destroy()
		T.eq(sessions["ans-ooo"].text, first .. second, "stale seq dropped, newer ones applied in order")
	end)

	it("done for an unknown answer id is ignored without error when onAnswer declines it", function()
		local player = { UserId = 304 }
		local calls = 0
		local serverRemotes, clientRemotes = newRemotes()
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				calls += 1
				return nil
			end,
		})

		serverRemotes.Stream:FireClient(player, { id = "ans-ghost", done = true })

		T.eq(calls, 1, "unknown id is offered to onAnswer once and declined")
		T.eq(client.sessions["ans-ghost"], nil, "no active session stored for unknown id")
		T.eq(client._finishedSessions["ans-ghost"], nil, "no finished session stored for unknown id")
		T.eq(#client._finishedOrder, 0, "finished order untouched")
		client:destroy()
	end)

	it("error payload finishes the session and keeps prior streamed text rendered", function()
		local player = { UserId = 305 }
		local client, serverRemotes, parents, sessions = clientWithRealSession(player)
		local id = "ans-error"
		local first = 'root = Panel("Error", [note])\n'
		local second = 'note = Text("kept answer")'

		serverRemotes.Stream:FireClient(player, { id = id, text = first, done = false })
		T.eq(sessions[id].streaming, true, "session is streaming before error")
		T.eq(sessions[id].text, first)

		-- Server._completeJob sends the last partial text alongside done=true and error.
		-- Fire without done=true to prove the error field alone finishes the session.
		serverRemotes.Stream:FireClient(player, { id = id, text = second, error = "relay stream error" })

		local session = sessions[id]
		T.eq(session.streaming, false, "error finishes the session")
		T.eq(session.text, first .. second, "prior text and final partial text are kept")
		T.ok(hasTextLabel(parents[id], "kept answer"), "Session renders/keeps the prior answer text")
		T.eq(client.sessions[id], nil, "errored session leaves active map")
		T.eq(
			client._finishedSessions[id],
			session,
			"errored session moves to finished map for late action results"
		)

		client:destroy()
	end)

	it("onAnswer returning nil leaves later chunks for that id ignored without error", function()
		local player = { UserId = 306 }
		local calls = 0
		local serverRemotes, clientRemotes = newRemotes()
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				calls += 1
				return nil
			end,
		})

		serverRemotes.Stream:FireClient(
			player,
			{ id = "ans-declined", text = 'root = Text("a")', done = false }
		)
		serverRemotes.Stream:FireClient(
			player,
			{ id = "ans-declined", text = 'root = Text("b")', done = false }
		)
		serverRemotes.Stream:FireClient(player, { id = "ans-declined", done = true })

		T.eq(client.sessions["ans-declined"], nil, "declined id never enters active map")
		T.eq(client._finishedSessions["ans-declined"], nil, "declined id never enters finished map")
		T.eq(#client._finishedOrder, 0, "declined id never enters finished order")
		-- Actual contract: Client.luau:133-139 keeps no tombstone for a declined id, so
		-- each later payload asks onAnswer again; a host declining an id must keep returning nil.
		T.eq(calls, 3, "each payload retries onAnswer for an unremembered declined id")
		client:destroy()
	end)

	it(
		"late join: client listening after the server streamed half an answer receives later chunks without crashing",
		function()
			local serverRemotes, clientRemotes, sent = newRemotes()
			local player = { UserId = 307 }
			local logger, _logs = makeLogSink()
			-- Split mid-statement so the filter emits the first statement as a delta before the
			-- second half arrives: the missed prefix is `root = Panel("Late", [note])` + `not`.
			local prefix = 'root = Panel("Late", [note])\nnot'
			local suffix = 'e = Text("joined late")'
			local releaseSecond = false

			local http = newFakeHttp(function(options, _index)
				if options.Method == "POST" then
					return jsonResponse(200, { id = "ans-late-1" })
				end
				local id = urlAnswerId(options.Url)
				T.eq(id, "ans-late-1")
				if urlAfter(options.Url) == 0 then
					return jsonResponse(200, {
						chunks = { { seq = 1, text = prefix } },
						done = false,
					})
				end
				if releaseSecond then
					return jsonResponse(200, {
						chunks = { { seq = 2, text = suffix } },
						done = true,
					})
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
				pollInterval = 0.005,
				batchInterval = 0.001,
				logger = logger,
			})

			local id, err = server:ask(player, "question")
			T.eq(err, nil)
			T.eq(id, "ans-late-1")

			-- The first delta is already fired by the server before any client is listening.
			waitUntil(function()
				for _, entry in ipairs(sent) do
					local payload = entry.payload
					if
						payload.id == "ans-late-1"
						and payload.done == false
						and type(payload.text) == "string"
					then
						return true
					end
				end
				return false
			end, 2, "server fires first half before client listens")
			local missed = sent[1].payload
			T.eq(missed.id, "ans-late-1", "first fired payload is the missed delta")
			T.ok(
				type(missed.text) == "string" and string.find(missed.text, "root", 1, true) ~= nil,
				"missed delta contains the root declaration"
			)

			local parents: { [string]: any } = {}
			local answerIds: { string } = {}
			local sessions: { [string]: any } = {}
			local client = Client.new({
				remotes = clientRemotes(player),
				onAnswer = function(answerId: string)
					table.insert(answerIds, answerId)
					local parent = newParent()
					parents[answerId] = parent
					local session = newSession(parent, function() end)
					sessions[answerId] = session
					return session
				end,
			})

			-- release the rest of the stream only after the client starts listening
			releaseSecond = true
			waitUntil(function()
				return doneCount(sent, "ans-late-1") == 1
			end, 2, "answer finishes after late join")
			task.wait(0.01)

			local finalPayload = nil
			for _, entry in ipairs(sent) do
				local payload = entry.payload
				if payload.id == "ans-late-1" and payload.done == true then
					finalPayload = payload
				end
			end
			T.ok(finalPayload ~= nil, "server fired the final done payload")
			T.ok(
				type(finalPayload.text) == "string" and #finalPayload.text > 0,
				"final payload carries the later text"
			)

			local session = sessions["ans-late-1"]
			T.ok(session ~= nil, "late-joining client creates a session from the first payload it sees")
			T.eq(answerIds, { "ans-late-1" })
			T.eq(session.text, finalPayload.text, "only later chunks are applied; missed prefix is absent")
			T.ok(
				string.find(session.text, "root", 1, true) == nil,
				"missed root declaration is not recovered"
			)
			T.eq(session.streaming, false, "done finishes the late-joined session")
			-- Documented player-visible result: the prefix contained `root`, so the suffix
			-- alone has no root to render and the player sees an empty answer (no crash).
			T.eq(
				hasTextLabel(parents["ans-late-1"], "joined late"),
				false,
				"suffix without its missed root renders nothing"
			)

			client:destroy()
			server:destroy()
		end
	)

	it(
		"200 answers in a row: Client keeps at most MAX_FINISHED (10) and memory tables stay bounded",
		function()
			local player = { UserId = 308 }
			local client, serverRemotes, _parents, sessions = clientWithRealSession(player)

			for i = 1, 200 do
				local id = "ans-cap-" .. tostring(i)
				serverRemotes.Stream:FireClient(player, {
					id = id,
					text = 'root = Text("answer ' .. tostring(i) .. '")',
					done = false,
				})
				serverRemotes.Stream:FireClient(player, { id = id, done = true })
			end

			T.eq(next(client.sessions), nil, "no active sessions remain")
			T.eq(countTable(client._finishedSessions), 10, "finished session map holds at most MAX_FINISHED")
			T.eq(#client._finishedOrder, 10, "finished order holds at most MAX_FINISHED")
			local expectedOrder: { string } = {}
			for i = 191, 200 do
				table.insert(expectedOrder, "ans-cap-" .. tostring(i))
			end
			T.eq(client._finishedOrder, expectedOrder, "newest 10 finished ids are kept")
			for i = 1, 190 do
				T.eq(
					client._finishedSessions["ans-cap-" .. tostring(i)],
					nil,
					"older finished id evicted: " .. tostring(i)
				)
			end
			for _, id in ipairs(expectedOrder) do
				T.eq(
					client._finishedSessions[id],
					sessions[id],
					"newest finished id still maps to its session: " .. id
				)
			end

			client:destroy()
		end
	)

	it("destroys a finished answer when it is evicted", function()
		local player = { UserId = 309 }
		local client, serverRemotes, _parents, sessions = clientWithRealSession(player)
		for i = 1, 11 do
			local id = "ans-evict-" .. tostring(i)
			serverRemotes.Stream:FireClient(
				player,
				{ id = id, text = 'root = Text("answer ' .. tostring(i) .. '")', done = false }
			)
			serverRemotes.Stream:FireClient(player, { id = id, done = true })
		end

		T.eq(client._finishedSessions["ans-evict-1"], nil, "oldest finished session is evicted from the map")
		local evicted = sessions["ans-evict-1"]
		client:destroy()
		T.ok(evicted.destroyed == true, "evicted finished Session must be destroyed")
	end)

	it(
		"actionResult reaches a finished session:actionResult and is ignored for an evicted session",
		function()
			local player = { UserId = 310 }
			local actionResults: { any } = {}
			local onAnswerIds: { string } = {}
			local serverRemotes, clientRemotes = newRemotes()
			local client = Client.new({
				remotes = clientRemotes(player),
				onAnswer = function(id: string)
					table.insert(onAnswerIds, id)
					local parent = newParent()
					local session = newSession(parent, function() end)
					local original = session.actionResult
					session.actionResult = function(self: any, result: any)
						table.insert(actionResults, { id = id, result = result })
						return original(self, result)
					end
					return session
				end,
			})

			serverRemotes.Stream:FireClient(
				player,
				{ id = "ans-act-1", text = 'root = Text("one")', done = false }
			)
			serverRemotes.Stream:FireClient(player, { id = "ans-act-1", done = true })
			local firstResult = { name = "Buy", ok = false, message = "Not enough coins" }
			serverRemotes.Stream:FireClient(player, { id = "ans-act-1", actionResult = firstResult })
			T.eq(#actionResults, 1, "finished session receives actionResult")
			T.eq(
				actionResults[1],
				{ id = "ans-act-1", result = firstResult },
				"actionResult payload is forwarded intact"
			)
			T.eq(#onAnswerIds, 1, "actionResult does not call onAnswer")

			-- Push the first answer out of the 10-item finished-session cache.
			for i = 2, 11 do
				local id = "ans-act-" .. tostring(i)
				serverRemotes.Stream:FireClient(player, { id = id, text = 'root = Text("x")', done = false })
				serverRemotes.Stream:FireClient(player, { id = id, done = true })
			end
			T.eq(client._finishedSessions["ans-act-1"], nil, "first answer was evicted")
			T.eq(client.sessions["ans-act-1"], nil, "first answer is not active")

			serverRemotes.Stream:FireClient(player, {
				id = "ans-act-1",
				actionResult = { name = "Buy", ok = true },
			})
			T.eq(#actionResults, 1, "actionResult for evicted session is ignored")
			T.eq(#onAnswerIds, 11, "ignored actionResult does not create a session")

			client:destroy()
		end
	)
end
