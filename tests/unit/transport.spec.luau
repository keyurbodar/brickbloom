--!strict
-- Transport unit tests: fake HttpService (scripted RequestAsync + SSE stream client) and
-- in-process RemoteEvents. No Roblox engine required.
local T = require("../t")
local Json = require("../../src/OpenUI/lang/json")
local task = require("../../src/OpenUI/lang/task")
local Server = require("../../src/OpenUI/transport/Server")
local Client = require("../../src/OpenUI/transport/Client")
local Actions = require("../../src/OpenUI/transport/actions")
local Assets = require("../../src/OpenUI/assets")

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
				table.insert(sent, { player = player, payload = payload, time = os.clock() })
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

local function newFakeStreamClient(): any
	local client: any = {
		MessageReceived = newSignal(),
		Opened = newSignal(),
		Error = newSignal(),
		Closed = newSignal(),
		closed = false,
	}
	function client:Close()
		if self.closed then
			return
		end
		self.closed = true
		self.Closed:Fire()
	end
	return client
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

local function newFakeHttp(onRequest: (any, number) -> any, onCreateStream: ((any, any, number) -> ())?): any
	local http: any = {
		requests = {} :: { any },
		streams = {} :: { any },
	}
	function http:RequestAsync(options: any): any
		table.insert(self.requests, {
			url = options.Url,
			method = options.Method,
			headers = options.Headers,
			body = options.Body,
			time = os.clock(),
		})
		local response = onRequest(options, #self.requests)
		if response == "throw" then
			error("simulated network failure")
		end
		return response
	end
	if onCreateStream ~= nil then
		function http:CreateWebStreamClient(kind: any, options: any): any
			local client = newFakeStreamClient()
			table.insert(self.streams, { kind = kind, options = options, client = client })
			onCreateStream(client, options, #self.streams)
			return client
		end
	end
	return http
end

local function newSessionRecorder(): (any, any)
	local record: any = {
		chunks = {} :: { string },
		chunkTimes = {} :: { number },
		actionResults = {} :: { any },
		finishCount = 0,
		destroyCount = 0,
	}
	local session: any = {}
	function session:append(text: string)
		table.insert(record.chunks, text)
		table.insert(record.chunkTimes, os.clock())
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

local function doneCount(sent: { any }, id: string?): number
	local count = 0
	for _, entry in ipairs(sent) do
		local payload = entry.payload
		if payload.done == true and (id == nil or payload.id == id) then
			count += 1
		end
	end
	return count
end

local function hasFinished(records: { [string]: any }, id: string): boolean
	local record: any = records[id]
	return record ~= nil and record.finishCount == 1
end

local function urlAfter(url: string): number
	local value = string.match(url, "after=(%d+)")
	return tonumber(value) :: number
end

local function urlAnswerId(url: string): string
	return string.match(url, "/answers/([^/]+)/") :: string
end

local function sampleActions(): any
	return Json.decode([[
		{
			"actions": {
				"Buy": {
					"params": { "itemId": "string", "quantity?": "number" },
					"description": "Buy an item"
				}
			}
		}
	]])
end

local function completeLinesWithin(text: string, limit: number): string
	local kept: { string } = {}
	local length = 0
	for line in string.gmatch(text .. "\n", "(.-)\n") do
		local nextLength = if #kept == 0 then #line else length + 1 + #line
		if nextLength > limit then
			break
		end
		table.insert(kept, line)
		length = nextLength
	end
	return table.concat(kept, "\n")
end

-- Action tests that are not about ownership act on answer ids they never asked for.
local function trustAnswerIds(server: any)
	server._ownsAnswer = function()
		return true
	end
end

return function(it)
	it("studio streams via SSE, batches deltas in order, and completes through Client", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local http
		http = newFakeHttp(function(options, _index)
			T.eq(options.Method, "POST")
			T.eq(options.Url, "https://relay.test/v1/answers")
			T.eq(options.Headers.Authorization, "Bearer test-secret")
			T.eq(options.Headers["Content-Type"], "application/json")
			local body = Json.decode(options.Body)
			T.eq(body.messages, { { role = "user", content = "hello" } })
			return jsonResponse(200, { id = "ans-sse" })
		end, function(client, options, _index)
			T.eq(options.Url, "https://relay.test/v1/answers/ans-sse/stream")
			T.eq(options.Method, "GET")
			T.eq(options.Headers.Authorization, "Bearer test-secret")
			T.eq(options.Headers.Accept, "text/event-stream")
			task.delay(0.005, function()
				client.MessageReceived:Fire(Json.encode({ seq = 1, text = "root = " }))
				client.MessageReceived:Fire(Json.encode({ seq = 2, text = "Stack([a])\na = " }))
			end)
			task.delay(0.07, function()
				client.MessageReceived:Fire(Json.encode({ seq = 3, text = "Stack([])" }))
			end)
			task.delay(0.14, function()
				client.MessageReceived:Fire("event: done\ndata: {}")
			end)
		end)
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test/",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return true
				end,
			},
			batchInterval = 0.03,
		})
		local record: any = nil
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(id: string)
				T.eq(id, "ans-sse")
				local session, rec = newSessionRecorder()
				record = rec
				return session
			end,
		})

		local id, err = server:ask(player, "hello")
		T.eq(err, nil)
		T.eq(id, "ans-sse")
		waitUntil(function()
			return record ~= nil and record.finishCount == 1
		end, 3, "SSE answer finish")

		T.eq(#http.streams, 1)
		T.eq(#http.requests, 1, "SSE path must not poll")
		T.eq(table.concat(record.chunks), "root = Stack([a])\na = Stack([])")
		T.ok(#record.chunks >= 2, "deltas should arrive in more than one batch")
		T.ok(#record.chunks < 4, "deltas should be batched")
		-- Only finished statements are sent while streaming (they are filtered as a unit).
		T.eq(record.chunks[1], "root = Stack([a])\n")
		T.eq(record.finishCount, 1)

		local streamPayloads = {}
		for _, entry in ipairs(sent) do
			table.insert(streamPayloads, entry.payload)
		end
		-- The last statement has no trailing newline, so it is released with done.
		T.eq(streamPayloads[#streamPayloads], {
			id = "ans-sse",
			seq = #streamPayloads,
			text = "a = Stack([])",
			done = true,
		})
		-- Payloads are numbered 1, 2, 3… so clients can drop duplicates.
		for index, payload in streamPayloads do
			T.eq(payload.seq, index)
		end
		T.eq(streamPayloads[1].done, false)
		T.eq(streamPayloads[1].id, "ans-sse")

		client:destroy()
		server:destroy()
	end)

	it("live path polls with after advancing and arrives in order", function()
		local serverRemotes, clientRemotes = newRemotes()
		local player = {}
		local polledAfters: { number } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				T.eq(options.Url, "https://relay.test/v1/answers")
				return jsonResponse(200, { id = "ans-poll" })
			end
			T.eq(options.Method, "GET")
			T.eq(options.Headers.Authorization, "Bearer test-secret")
			local after = urlAfter(options.Url)
			table.insert(polledAfters, after)
			if after == 0 then
				return jsonResponse(200, {
					chunks = {
						{ seq = 1, text = "root = " },
						{ seq = 2, text = "Stack(" },
					},
					done = false,
				})
			elseif after == 2 then
				return jsonResponse(200, {
					chunks = { { seq = 3, text = "[])" } },
					done = true,
				})
			end
			error("unexpected poll after=" .. tostring(after))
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
			batchInterval = 0.01,
		})
		local record: any = nil
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				local session, rec = newSessionRecorder()
				record = rec
				return session
			end,
		})

		local id, err = server:ask(player, { { role = "user", content = "draw" } })
		T.eq(err, nil)
		T.eq(id, "ans-poll")
		waitUntil(function()
			return record ~= nil and record.finishCount == 1
		end, 2, "poll answer finish")

		T.eq(#http.streams, 0)
		T.eq(polledAfters, { 0, 2 })
		T.eq(table.concat(record.chunks), "root = Stack([])")
		T.eq(record.finishCount, 1)

		client:destroy()
		server:destroy()
	end)

	it("backs off to 1s on HTTP 429", function()
		local serverRemotes, _, sent = newRemotes()
		local player = {}
		local pollTimes: { number } = {}
		local polls = 0
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				return jsonResponse(200, { id = "ans-429" })
			end
			polls += 1
			table.insert(pollTimes, os.clock())
			if polls == 1 then
				return jsonResponse(429, { error = "rate limited" })
			end
			T.eq(urlAfter(options.Url), 0, "after must not advance on a failed poll")
			return jsonResponse(200, { chunks = { { seq = 1, text = "ok" } }, done = true })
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
			batchInterval = 0.01,
		})

		local id, err = server:ask(player, "hello")
		T.eq(err, nil)
		T.eq(id, "ans-429")
		waitUntil(function()
			return doneCount(sent, "ans-429") == 1
		end, 4, "answer after 429")

		T.eq(polls, 2)
		T.eq(#pollTimes, 2)
		local gap = pollTimes[2] - pollTimes[1]
		T.ok(gap >= 0.9, "backoff should wait ~1s after 429, waited " .. tostring(gap))
		server:destroy()
	end)

	it("enforces a shared request budget across answers", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local playerOne = {}
		local playerTwo = {}
		local budget = 3
		local budgetWindow = 0.2
		local pollsByAnswer: { [string]: number } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				local content = body.messages[1].content
				return jsonResponse(200, { id = if content == "one" then "ans-b1" else "ans-b2" })
			end
			local id = urlAnswerId(options.Url)
			local after = urlAfter(options.Url)
			local count = (pollsByAnswer[id] or 0) + 1
			pollsByAnswer[id] = count
			if count == 1 and after == 0 then
				return jsonResponse(200, { chunks = { { seq = 1, text = id } }, done = false })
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
			budget = budget,
			budgetWindow = budgetWindow,
			pollInterval = 0.005,
			batchInterval = 0.005,
		})

		local id1, err1 = server:ask(playerOne, "one")
		local id2, err2 = server:ask(playerTwo, "two")
		T.eq(err1, nil)
		T.eq(err2, nil)
		T.eq(id1, "ans-b1")
		T.eq(id2, "ans-b2")
		waitUntil(function()
			return doneCount(sent, "ans-b1") == 1 and doneCount(sent, "ans-b2") == 1
		end, 3, "budgeted answers")

		local times: { number } = {}
		for _, request in ipairs(http.requests) do
			table.insert(times, request.time)
		end
		T.ok(#times >= 4, "expected multiple relay requests")
		for i = 1, #times do
			local inWindow = 0
			for j = i, #times do
				if times[j] - times[i] < budgetWindow - 0.001 then
					inWindow += 1
				end
			end
			T.ok(
				inWindow <= budget,
				string.format("budget exceeded: %d requests in %.3fs window", inWindow, budgetWindow)
			)
		end

		server:destroy()
		-- silence unused clientRemotes warning-style lint if any (not required)
		local _ = clientRemotes
	end)

	it("ignores unknown actions and runs registered handlers with player and params", function()
		local serverRemotes, clientRemotes = newRemotes()
		local player = {}
		local logs: { string } = {}
		local http = newFakeHttp(function(_options, _index)
			error("HTTP should not be called by actions")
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
			logger = function(...: any)
				local parts = {}
				for i = 1, select("#", ...) do
					parts[i] = tostring(select(i, ...))
				end
				table.insert(logs, table.concat(parts, " "))
			end,
		})
		trustAnswerIds(server)
		local calls: { any } = {}
		server:onAction("approveOrder", function(handlerPlayer: any, params: any)
			table.insert(calls, { player = handlerPlayer, params = params })
			return "ignored return value"
		end)

		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				error("no answer expected")
			end,
		})
		client:sendAction(
			"ans-1",
			{ type = "unknownAction", params = { x = 1 }, humanFriendlyMessage = "Unknown" }
		)
		T.eq(#calls, 0)
		T.ok(#logs >= 1, "unknown action should be logged")
		T.eq(#http.requests, 0)

		client:sendAction("ans-1", {
			type = "approveOrder",
			params = { orderId = 42 },
			humanFriendlyMessage = "Approve order",
		})
		T.eq(#calls, 1)
		T.eq(calls[1].player, player)
		T.eq(calls[1].params, { orderId = 42 })

		client:sendAction("ans-1", { type = "open_url", params = { url = "https://example.com" } })
		T.eq(#calls, 1, "unregistered builtin action is ignored")
		T.eq(#http.requests, 0)

		client:destroy()
		server:destroy()
	end)

	it("continue_conversation asks the relay again with history appended", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posted, body.messages)
				local id = if #posted == 1 then "ans-chat-1" else "ans-chat-2"
				return jsonResponse(200, { id = id })
			end
			local id = urlAnswerId(options.Url)
			if urlAfter(options.Url) == 0 then
				local text = if id == "ans-chat-1" then 'root = Text("first")' else 'root = Text("second")'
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
			batchInterval = 0.005,
		})
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				local session = newSessionRecorder()
				return session
			end,
		})

		local id1, err1 = server:ask(player, "first question")
		T.eq(err1, nil)
		T.eq(id1, "ans-chat-1")
		waitUntil(function()
			return doneCount(sent, "ans-chat-1") == 1
		end, 2, "first chat answer")

		client:sendAction("ans-chat-1", {
			type = "continue_conversation",
			humanFriendlyMessage = "follow up",
			params = { context = { orderId = 42 } },
		})
		-- Allow the follow-up POST/delivery task to run.
		waitUntil(function()
			return #posted == 2 and doneCount(sent, "ans-chat-2") == 1
		end, 2, "follow-up chat answer")

		T.eq(#posted, 2)
		T.eq(posted[1], { { role = "user", content = "first question" } })
		T.eq(posted[2], {
			{ role = "user", content = "first question" },
			{ role = "assistant", content = 'root = Text("first")' },
			{
				role = "user",
				content = ']]>openui:content\nfollow up\n]]>openui:context\n["User clicked: follow up",{},{"orderId":42}]',
			},
		})

		client:destroy()
		server:destroy()
	end)

	it("keeps only the last 10 messages of conversation history", function()
		local serverRemotes, _, sent = newRemotes()
		local player = {}
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posted, body.messages)
				return jsonResponse(200, { id = "ans-history" })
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
			batchInterval = 0.005,
		})
		local messages = {}
		for i = 1, 12 do
			messages[i] = { role = if i % 2 == 0 then "assistant" else "user", content = "m" .. tostring(i) }
		end
		local id, err = server:ask(player, messages)
		T.eq(err, nil)
		T.eq(id, "ans-history")
		waitUntil(function()
			return doneCount(sent, "ans-history") == 1
		end, 2, "history answer")

		T.eq(#posted, 1)
		T.eq(#posted[1], 10)
		T.eq(posted[1][1], { role = "user", content = "m3" })
		T.eq(posted[1][10], { role = "assistant", content = "m12" })
		server:destroy()
	end)

	it("filters string literals of each finished statement for the asking player", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local filterCalls: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				return jsonResponse(200, { id = "ans-filter" })
			end
			if urlAfter(options.Url) == 0 then
				return jsonResponse(200, {
					chunks = {
						{ seq = 1, text = 'root = Text("hello' },
						{ seq = 2, text = ' world")\nb = Text("bye")' },
					},
					done = true,
				})
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		local server = Server.new({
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
			batchInterval = 0.05,
			textFilter = function(filterPlayer: any)
				return function(values: { string }): { string }
					local out = {}
					for i, value in values do
						table.insert(filterCalls, { player = filterPlayer, text = value })
						out[i] = string.upper(value)
					end
					return out
				end
			end,
		})
		local record: any = nil
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				local session, rec = newSessionRecorder()
				record = rec
				return session
			end,
		})

		local id, err = server:ask(player, "greet")
		T.eq(err, nil)
		T.eq(id, "ans-filter")
		waitUntil(function()
			return record ~= nil and record.finishCount == 1
		end, 2, "filtered answer")

		T.eq(#filterCalls, 2)
		T.eq(filterCalls[1].player, player)
		T.eq(filterCalls[1].text, "hello world")
		T.eq(filterCalls[2].text, "bye")
		-- Identifiers and component names are untouched; only literals change.
		T.eq(table.concat(record.chunks), 'root = Text("HELLO WORLD")\nb = Text("BYE")')
		T.eq(doneCount(sent, "ans-filter"), 1)
		client:destroy()
		server:destroy()
	end)

	it("limits each player to one active answer", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local posts = 0
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				posts += 1
				return jsonResponse(200, { id = "ans-active-" .. tostring(posts) })
			end
			error("unexpected poll in studio")
		end, function(_client, _options, _index) end)
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = http,
			runService = {
				IsStudio = function()
					return true
				end,
			},
			batchInterval = 0.01,
		})
		local records: { [string]: any } = {}
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(answerId: string)
				local session, rec = newSessionRecorder()
				records[answerId] = rec
				return session
			end,
		})

		local id1, err1 = server:ask(player, "one")
		T.eq(err1, nil)
		T.eq(id1, "ans-active-1")
		waitUntil(function()
			return #http.streams == 1
		end, 2, "first SSE client")

		local id2, err2 = server:ask(player, "two")
		T.eq(id2, nil)
		T.ok(err2 ~= nil and string.find(err2, "active") ~= nil, "active answer rejection")
		T.eq(posts, 1)

		http.streams[1].client.MessageReceived:Fire("{}")
		waitUntil(function()
			return doneCount(sent, "ans-active-1") == 1 and hasFinished(records, "ans-active-1")
		end, 2, "first answer done")

		local id3, err3 = server:ask(player, "three")
		T.eq(err3, nil)
		T.eq(id3, "ans-active-2")
		waitUntil(function()
			return #http.streams == 2
		end, 2, "second SSE client")
		http.streams[2].client.MessageReceived:Fire(Json.encode({ seq = 1, text = "partial\nnext" }))
		waitUntil(function()
			return records["ans-active-2"] ~= nil
		end, 2, "second session")
		T.eq(table.concat(records["ans-active-2"].chunks), "partial\n")

		-- Client.destroy must destroy an in-flight session.
		client:destroy()
		T.eq(records["ans-active-2"].destroyCount, 1)
		server:destroy()
	end)

	it("limits each player to 10 questions per minute", function()
		local serverRemotes, _, sent = newRemotes()
		local player = {}
		local posts = 0
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				posts += 1
				return jsonResponse(200, { id = "ans-q-" .. tostring(posts) })
			end
			if urlAfter(options.Url) == 0 then
				return jsonResponse(200, { chunks = { { seq = 1, text = "x" } }, done = false })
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
			pollInterval = 0.001,
			batchInterval = 0.001,
		})

		for i = 1, 10 do
			local id, err = server:ask(player, "q" .. tostring(i))
			T.eq(err, nil)
			T.ok(id ~= nil)
			waitUntil(function()
				return doneCount(sent, id :: string) == 1
			end, 2, "answer " .. tostring(i))
		end
		T.eq(posts, 10)

		local id11, err11 = server:ask(player, "q11")
		T.eq(id11, nil)
		T.ok(err11 ~= nil and string.find(err11, "rate") ~= nil, "question rate limit rejection")
		T.eq(posts, 10)
		server:destroy()
	end)

	it("validated actions pass clean params to handlers and send success/failure results", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local now = 0
		local calls: { any } = {}
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = newFakeHttp(function(_options, _index)
				error("HTTP should not be called by actions")
			end),
			runService = {
				IsStudio = function()
					return false
				end,
			},
			actions = sampleActions(),
			clock = function()
				return now
			end,
			logger = function() end,
		})
		trustAnswerIds(server)
		server:onAction("Buy", function(handlerPlayer: any, params: any): any
			table.insert(calls, { player = handlerPlayer, params = params })
			if params.itemId == "emberblade" then
				return { ok = false, message = "Not enough coins" }
			end
			if params.itemId == "steel_sword" then
				return true
			end
			return nil
		end)
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				error("no answer expected for action results")
			end,
		})

		client:sendAction("ans-1", {
			type = "Buy",
			params = { itemId = "iron_shortsword", quantity = 2, hacked = "extra" },
		})
		T.eq(#calls, 1)
		T.eq(calls[1].player, player)
		T.eq(calls[1].params, { itemId = "iron_shortsword", quantity = 2 })
		T.eq(sent[1].payload, { id = "ans-1", actionResult = { name = "Buy", ok = true } })

		now += 1
		client:sendAction("ans-1", {
			type = "Buy",
			params = { itemId = "emberblade", quantity = 1 },
		})
		T.eq(#calls, 2)
		T.eq(sent[2].payload, {
			id = "ans-1",
			actionResult = { name = "Buy", ok = false, message = "Not enough coins" },
		})

		now += 1
		client:sendAction("ans-1", { type = "Buy", params = { itemId = "steel_sword" } })
		T.eq(#calls, 3)
		T.eq(sent[3].payload, { id = "ans-1", actionResult = { name = "Buy", ok = true } })

		client:destroy()
		server:destroy()
	end)

	it("invalid actions and params never reach handlers and return failure results", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local calls = 0
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = newFakeHttp(function(_options, _index)
				error("HTTP should not be called by actions")
			end),
			runService = {
				IsStudio = function()
					return false
				end,
			},
			actions = sampleActions(),
			logger = function() end,
		})
		trustAnswerIds(server)
		server:onAction("Buy", function(_player: any, _params: any)
			calls += 1
		end)
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				error("no answer expected for action results")
			end,
		})

		client:sendAction("ans-invalid", {
			type = "GiveCoins",
			params = { amount = 1000000000 },
		})
		client:sendAction("ans-invalid", { type = "Buy", params = { quantity = 1 } })
		client:sendAction("ans-invalid", { type = "Buy", params = { itemId = 42 } })
		client:sendAction("ans-invalid", {
			type = "Buy",
			params = { itemId = string.rep("a", 201) },
		})
		client:sendAction("ans-invalid", {
			type = "Buy",
			params = { itemId = "iron_shortsword", quantity = 1000000001 },
		})
		client:sendAction("ans-invalid", { type = "Buy", params = "not-a-table" })

		T.eq(calls, 0, "invalid actions must never reach the handler")
		T.eq(#sent, 6)
		for index, entry in ipairs(sent) do
			T.eq(entry.payload.id, "ans-invalid")
			local result = entry.payload.actionResult
			T.eq(result.ok, false, "rejection " .. tostring(index))
			T.ok(type(result.message) == "string" and result.message ~= "", "player-facing message")
		end
		T.eq(sent[1].payload.actionResult.name, "GiveCoins")

		client:destroy()
		server:destroy()
	end)

	it("rate limits actions with a per-player cooldown and 20 per 10 seconds cap", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local now = 100
		local calls = 0
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = newFakeHttp(function(_options, _index)
				error("HTTP should not be called by actions")
			end),
			runService = {
				IsStudio = function()
					return false
				end,
			},
			actions = sampleActions(),
			clock = function()
				return now
			end,
			logger = function() end,
		})
		trustAnswerIds(server)
		server:onAction("Buy", function(_handlerPlayer: any, _params: any)
			calls += 1
		end)
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				error("no answer expected for action results")
			end,
		})
		local event = { type = "Buy", params = { itemId = "iron_shortsword" } }

		client:sendAction("ans-rate", event)
		T.eq(calls, 1)
		T.eq(sent[#sent].payload.actionResult.ok, true)

		client:sendAction("ans-rate", event)
		T.eq(calls, 1, "cooldown rejects immediate repeat")
		T.eq(sent[#sent].payload.actionResult.ok, false)

		now += 0.24
		client:sendAction("ans-rate", event)
		T.eq(calls, 1, "cooldown rejects before 0.25s")
		T.eq(sent[#sent].payload.actionResult.ok, false)

		now += 0.01
		client:sendAction("ans-rate", event)
		T.eq(calls, 2, "cooldown allows at 0.25s")
		T.eq(sent[#sent].payload.actionResult.ok, true)

		client:destroy()
		server:destroy()
	end)

	it("caps accepted actions at 20 per 10 seconds", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local now = 100
		local calls = 0
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = newFakeHttp(function(_options, _index)
				error("HTTP should not be called by actions")
			end),
			runService = {
				IsStudio = function()
					return false
				end,
			},
			actions = sampleActions(),
			clock = function()
				return now
			end,
			logger = function() end,
		})
		trustAnswerIds(server)
		server:onAction("Buy", function(_handlerPlayer: any, _params: any)
			calls += 1
		end)
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				error("no answer expected for action results")
			end,
		})
		local event = { type = "Buy", params = { itemId = "iron_shortsword" } }

		for i = 1, 20 do
			now = 100 + (i - 1) * 0.3
			client:sendAction("ans-cap", event)
			T.eq(sent[#sent].payload.actionResult.ok, true, "action " .. tostring(i))
		end
		T.eq(calls, 20)

		now = 100 + 20 * 0.3
		client:sendAction("ans-cap", event)
		T.eq(calls, 20, "21st action within 10s is rejected")
		T.eq(sent[#sent].payload.actionResult.ok, false)

		now = 110.01
		client:sendAction("ans-cap", event)
		T.eq(calls, 21, "window expiry allows actions again")
		T.eq(sent[#sent].payload.actionResult.ok, true)

		client:destroy()
		server:destroy()
	end)

	it("logs action handler errors and sends a generic player-facing message", function()
		local serverRemotes, clientRemotes, sent = newRemotes()
		local player = {}
		local logs: { string } = {}
		local server = Server.new({
			textFilter = false,
			relayUrl = "https://relay.test",
			secret = "test-secret",
			remotes = serverRemotes,
			http = newFakeHttp(function(_options, _index)
				error("HTTP should not be called by actions")
			end),
			runService = {
				IsStudio = function()
					return false
				end,
			},
			actions = sampleActions(),
			logger = function(...: any)
				local parts = {}
				for i = 1, select("#", ...) do
					parts[i] = tostring(select(i, ...))
				end
				table.insert(logs, table.concat(parts, " "))
			end,
		})
		trustAnswerIds(server)
		server:onAction("Buy", function(_player: any, _params: any)
			error("secret database password leaked")
		end)
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				error("no answer expected for action results")
			end,
		})

		client:sendAction("ans-err", { type = "Buy", params = { itemId = "iron_shortsword" } })
		T.eq(sent[1].payload, {
			id = "ans-err",
			actionResult = { name = "Buy", ok = false, message = "Something went wrong" },
		})
		local encoded = Json.encode(sent[1].payload)
		T.ok(not string.find(encoded, "password"), "raw handler error must not reach the client")
		local foundLog = false
		for _, line in ipairs(logs) do
			if string.find(line, "secret database password leaked", 1, true) ~= nil then
				foundLog = true
			end
		end
		T.ok(foundLog, "handler error is logged on the server")

		client:destroy()
		server:destroy()
	end)

	it("Client forwards action results to session:actionResult when available", function()
		local serverRemotes, clientRemotes = newRemotes()
		local player = {}
		local onAnswerCalls = 0
		local session, record = newSessionRecorder()
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				onAnswerCalls += 1
				return session
			end,
		})

		serverRemotes.Stream:FireClient(player, {
			id = "ans-toast",
			text = 'root = Text("hi")',
			done = false,
		})
		local failure = { name = "Buy", ok = false, message = "Not enough coins" }
		serverRemotes.Stream:FireClient(player, { id = "ans-toast", actionResult = failure })
		T.eq(record.actionResults, { failure })

		serverRemotes.Stream:FireClient(player, { id = "ans-toast", done = true })
		T.eq(record.finishCount, 1)
		local success = { name = "Buy", ok = true }
		serverRemotes.Stream:FireClient(player, { id = "ans-toast", actionResult = success })
		T.eq(record.actionResults, { failure, success })

		serverRemotes.Stream:FireClient(player, {
			id = "ans-missing",
			actionResult = { name = "Buy", ok = true },
		})
		T.eq(onAnswerCalls, 1, "action results must not create a new session")
		T.eq(#record.actionResults, 2)
		T.eq(record.destroyCount, 0)
		client:destroy()
		T.eq(record.destroyCount, 1)
	end)

	it("Client ignores action results when a session has no actionResult method", function()
		local serverRemotes, clientRemotes = newRemotes()
		local player = {}
		local appended: { string } = {}
		local session: any = {
			append = function(_self: any, text: string)
				table.insert(appended, text)
			end,
			finish = function() end,
		}
		local client = Client.new({
			remotes = clientRemotes(player),
			onAnswer = function(_id: string)
				return session
			end,
		})
		serverRemotes.Stream:FireClient(player, { id = "ans-plain", text = "hello" })
		serverRemotes.Stream:FireClient(player, {
			id = "ans-plain",
			actionResult = { name = "Buy", ok = false, message = "no" },
		})
		T.eq(appended, { "hello" })
		client:destroy()
	end)

	it("reports each answer's filtered text to onAnswer", function()
		local serverRemotes = newRemotes()
		local seen: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				return jsonResponse(200, { id = "ans-hook" })
			end
			return jsonResponse(200, { chunks = { { seq = 1, text = 'root = Text("hi")' } }, done = true })
		end)
		local server = Server.new({
			textFilter = function(_player: any)
				return function(values: { string }): { string }
					local out = {}
					for i, value in values do
						out[i] = string.upper(value)
					end
					return out
				end
			end,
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
			batchInterval = 0.005,
			onAnswer = function(player, id, text, done, failed)
				table.insert(seen, { player = player, id = id, text = text, done = done, failed = failed })
			end,
		})
		local player = { UserId = 41 }
		T.eq(server:ask(player, "hello"), "ans-hook")
		waitUntil(function()
			local last = seen[#seen]
			return last ~= nil and last.done
		end, 2, "onAnswer sees the finished answer")
		local last = seen[#seen]
		T.eq(last.player, player)
		T.eq(last.id, "ans-hook")
		T.eq(last.text, 'root = Text("HI")')
		T.eq(last.failed, false)
		server:destroy()
	end)

	it("keeps rejected questions out of history and sends players only an error code", function()
		local serverRemotes, _, sent = newRemotes()
		local posted: { any } = {}
		local logs: { string } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posted, body)
				if #posted == 1 then
					return jsonResponse(500, { error = "upstream" })
				end
				return jsonResponse(200, { id = "ans-hist-" .. tostring(#posted) })
			end
			return jsonResponse(200, { chunks = {}, done = true, error = "provider said: secret detail" })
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
			batchInterval = 0.005,
			logger = function(...: any)
				local parts = {}
				for i = 1, select("#", ...) do
					parts[i] = tostring(select(i, ...))
				end
				table.insert(logs, table.concat(parts, " "))
			end,
		})
		local player = { UserId = 31 }
		local id1 = server:ask(player, "first (relay fails)")
		T.eq(id1, nil)
		local tooLong, err = server:ask(player, string.rep("x", 4001))
		T.eq(tooLong, nil)
		T.eq(err, "message too long")
		local id2 = server:ask(player, "second")
		T.eq(id2, "ans-hist-2")
		-- The failed question never reached history, so the next POST carries only "second".
		T.eq(#posted[2].messages, 1)
		T.eq(posted[2].messages[1].content, "second")
		waitUntil(function()
			return doneCount(sent, "ans-hist-2") == 1
		end, 2, "answer with an error finishes")
		local done = nil
		for _, entry in sent do
			if entry.payload.id == "ans-hist-2" and entry.payload.done then
				done = entry.payload
			end
		end
		T.eq(done.error, "answer_failed")
		local logged = false
		for _, line in logs do
			if string.find(line, "secret detail", 1, true) then
				logged = true
			end
		end
		T.ok(logged, "details stay in the server log")
		server:destroy()
	end)

	it("posts the game payload with name, actions, catalog, and context", function()
		local serverRemotes, _, sent = newRemotes()
		local player = { UserId = 42 }
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				table.insert(posted, Json.decode(options.Body))
				return jsonResponse(200, { id = "ans-game" })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		local catalog = Assets.new({
			{
				id = "iron_sword",
				name = "Iron Sword",
				price = 50,
				currency = "coins",
				rarity = "common",
			},
		})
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
			actions = sampleActions(),
			game = {
				name = "Brickbloom Blacksmith",
				catalog = catalog,
				context = function(contextPlayer: any)
					T.eq(contextPlayer, player)
					return "Level 1, 250 coins"
				end,
			},
			pollInterval = 0.005,
			batchInterval = 0.005,
			logger = function() end,
		})

		local id, err = server:ask(player, "what do you sell?")
		T.eq(err, nil)
		T.eq(id, "ans-game")
		waitUntil(function()
			return doneCount(sent, "ans-game") == 1
		end, 2, "game payload answer")

		T.eq(#posted, 1)
		T.eq(posted[1].game, {
			name = "Brickbloom Blacksmith",
			actions = "Buy(itemId: string, quantity?: number) — Buy an item",
			catalog = "Items (refer to items by id or name):\n- iron_sword | Iron Sword | 50 coins | common",
			context = "Level 1, 250 coins",
		})
		server:destroy()
	end)

	it("truncates game fields to relay limits at line boundaries", function()
		local serverRemotes, _, sent = newRemotes()
		local player = { UserId = 7 }
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				table.insert(posted, Json.decode(options.Body))
				return jsonResponse(200, { id = "ans-truncate" })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		local actionDecls: any = { actions = {} }
		for i = 1, 80 do
			actionDecls.actions[string.format("Action%02d", i)] = {
				params = { id = "string" },
				description = "Do a thing that takes enough characters to fill the line",
			}
		end
		local actionsFull = Actions.new(actionDecls):prompt()
		local catalogLines: { string } = {}
		for i = 1, 140 do
			table.insert(
				catalogLines,
				string.format("item_%03d | Item %03d | %d coins | common", i, i, i * 5)
			)
		end
		local catalogFull = table.concat(catalogLines, "\n")
		local contextLines: { string } = {}
		for i = 1, 4 do
			table.insert(contextLines, string.format("%02d", i) .. string.rep("x", 664))
		end
		local contextFull = table.concat(contextLines, "\n")
		local longName = string.rep("N", 100)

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
			actions = actionDecls,
			game = {
				name = longName,
				catalog = catalogFull,
				context = function()
					return contextFull
				end,
			},
			pollInterval = 0.005,
			batchInterval = 0.005,
			logger = function() end,
		})

		local id, err = server:ask(player, "truncate")
		T.eq(err, nil)
		T.eq(id, "ans-truncate")
		waitUntil(function()
			return doneCount(sent, "ans-truncate") == 1
		end, 2, "truncated game answer")

		T.eq(#posted, 1)
		local game = posted[1].game
		T.eq(game.name, string.sub(longName, 1, 80))
		T.eq(game.actions, completeLinesWithin(actionsFull, 3000))
		T.ok(#game.actions <= 3000, "actions must fit the relay limit")
		T.ok(#game.actions < #actionsFull, "actions should be truncated")
		T.eq(game.catalog, completeLinesWithin(catalogFull, 4000))
		T.ok(#game.catalog <= 4000, "catalog must fit the relay limit")
		T.ok(#game.catalog < #catalogFull, "catalog should be truncated")
		T.eq(game.context, completeLinesWithin(contextFull, 2000))
		T.eq(#game.context, 2000, "context should fill the limit exactly at a line boundary")
		T.ok(#game.context < #contextFull, "context should be truncated")
		server:destroy()
	end)

	it("sends the asking player's language and omits an unusable one", function()
		local serverRemotes, _, sent = newRemotes()
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				table.insert(posted, body)
				return jsonResponse(200, { id = "ans-locale-" .. tostring(#posted) })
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
			batchInterval = 0.005,
			logger = function() end,
		})
		server:ask({ UserId = 21, LocaleId = "pt-BR" }, "oi")
		server:ask({ UserId = 22, LocaleId = "not a locale!" }, "hi")
		waitUntil(function()
			return doneCount(sent, "ans-locale-1") == 1 and doneCount(sent, "ans-locale-2") == 1
		end, 2, "locale answers")
		T.eq(posted[1].locale, "pt-br")
		T.eq(posted[2].locale, nil)
		server:destroy()
	end)

	it("never splits a UTF-8 character when cutting a game field", function()
		local serverRemotes, _, sent = newRemotes()
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				table.insert(posted, Json.decode(options.Body))
				return jsonResponse(200, { id = "ans-utf8" })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		-- "a" then 50 two-byte characters: byte 80 is the first byte of a pair.
		local name = "a" .. string.rep("\u{E9}", 50)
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
			game = { name = name },
			pollInterval = 0.005,
			batchInterval = 0.005,
			logger = function() end,
		})
		local _, err = server:ask({ UserId = 11 }, "utf8")
		T.eq(err, nil)
		waitUntil(function()
			return doneCount(sent, "ans-utf8") == 1
		end, 2, "utf8 answer")
		T.eq(posted[1].game.name, string.sub(name, 1, 79))
		T.ok(utf8.len(posted[1].game.name) ~= nil, "name must stay valid UTF-8")
		server:destroy()
	end)

	it("logs and omits game.context when the context function errors", function()
		local serverRemotes, _, sent = newRemotes()
		local player = { UserId = 9 }
		local posted: { any } = {}
		local logs: { string } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				table.insert(posted, Json.decode(options.Body))
				return jsonResponse(200, { id = "ans-context-error" })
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
			game = {
				name = "Demo",
				context = function()
					error("context exploded")
				end,
			},
			pollInterval = 0.005,
			batchInterval = 0.005,
			logger = function(...: any)
				local parts: { string } = {}
				for i = 1, select("#", ...) do
					parts[i] = tostring(select(i, ...))
				end
				table.insert(logs, table.concat(parts, " "))
			end,
		})

		local id, err = server:ask(player, "hello")
		T.eq(err, nil)
		T.eq(id, "ans-context-error")
		waitUntil(function()
			return doneCount(sent, "ans-context-error") == 1
		end, 2, "context error answer")

		T.eq(#posted, 1)
		T.eq(posted[1].game, { name = "Demo" })
		T.eq(posted[1].game.context, nil)
		local found = false
		for _, line in ipairs(logs) do
			if
				string.find(line, "game.context", 1, true) ~= nil
				and string.find(line, "context exploded", 1, true) ~= nil
			then
				found = true
			end
		end
		T.ok(found, "context error must be logged")
		server:destroy()
	end)

	it("omits the game field when no game is configured", function()
		local serverRemotes, _, sent = newRemotes()
		local player = { UserId = 11 }
		local posted: { any } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				table.insert(posted, Json.decode(options.Body))
				return jsonResponse(200, { id = "ans-no-game-" .. tostring(#posted) })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		local function makeServer(game: any): any
			return Server.new({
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
				game = game,
				pollInterval = 0.005,
				batchInterval = 0.005,
				logger = function() end,
			})
		end

		local server = makeServer(nil)
		local id, err = server:ask(player, "hello")
		T.eq(err, nil)
		T.eq(id, "ans-no-game-1")
		waitUntil(function()
			return doneCount(sent, "ans-no-game-1") == 1
		end, 2, "unset game answer")
		T.eq(#posted, 1)
		T.eq(posted[1].game, nil)
		server:destroy()

		local emptyServer = makeServer({})
		local id2, err2 = emptyServer:ask(player, "hello again")
		T.eq(err2, nil)
		T.eq(id2, "ans-no-game-2")
		waitUntil(function()
			return doneCount(sent, "ans-no-game-2") == 1
		end, 2, "empty game answer")
		T.eq(#posted, 2)
		T.eq(posted[2].game, nil)
		emptyServer:destroy()
	end)
end
