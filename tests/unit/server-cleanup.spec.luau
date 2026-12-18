--!strict
-- Server cleanup tests: per-player state and in-flight answers must be released when a
-- player leaves. Uses the same fakes as transport.spec.luau plus an injectable fake
-- Players service (`players` option) whose PlayerRemoving signal simulates leaving.
local T = require("../t")
local Json = require("../../src/OpenUI/lang/json")
local task = require("../../src/OpenUI/lang/task")
local Server = require("../../src/OpenUI/transport/Server")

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
			time = os.clock(),
		})
		local response = onRequest(options, #self.requests)
		if response == "throw" then
			error("simulated network failure")
		end
		return response
	end
	return http
end

-- Fake Players service exposing PlayerRemoving to the server (via `players` option).
local function newFakePlayers(): any
	local service: any = {
		PlayerRemoving = newSignal(),
		_players = {} :: { any },
	}
	function service:add(player: any)
		table.insert(self._players, player)
	end
	function service:leave(player: any)
		for i, existing in ipairs(self._players) do
			if existing == player then
				table.remove(self._players, i)
				break
			end
		end
		self.PlayerRemoving:Fire(player)
	end
	function service:GetPlayerByUserId(userId: number): any
		for _, existing in ipairs(self._players) do
			if existing.UserId == userId then
				return existing
			end
		end
		return nil
	end
	return service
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

local function urlAnswerId(url: string): string
	return string.match(url, "/answers/([^/]+)/") :: string
end

local function tableSize(t: { [any]: any }): number
	local count = 0
	for _ in pairs(t) do
		count += 1
	end
	return count
end

local function baseOptions(http: any, remotes: any, players: any, logger: any): any
	return {
		textFilter = false,
		relayUrl = "https://relay.test",
		secret = "test-secret",
		remotes = remotes,
		http = http,
		players = players,
		runService = {
			IsStudio = function()
				return false
			end,
		},
		pollInterval = 0.005,
		batchInterval = 0.005,
		logger = logger,
	}
end

return function(it)
	it("releases per-player state when a player leaves after an answer completes", function()
		local serverRemotes, _, sent = newRemotes()
		local fakePlayers = newFakePlayers()
		local player = { UserId = 101 }
		fakePlayers:add(player)
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				return jsonResponse(200, { id = "ans-cleanup-a" })
			end
			T.eq(options.Method, "GET")
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		local server = Server.new(baseOptions(http, serverRemotes, fakePlayers, function() end))

		local id, err = server:ask(player, "hello")
		T.eq(err, nil)
		T.eq(id, "ans-cleanup-a")
		waitUntil(function()
			return doneCount(sent, "ans-cleanup-a") == 1
		end, 2, "answer completion")

		fakePlayers:leave(player)

		local problems: { string } = {}
		if server._players[player] ~= nil then
			table.insert(problems, "server._players still retains state for the left player")
		end
		if tableSize(server._jobs) ~= 0 then
			table.insert(problems, "server._jobs is not empty after the player left")
		end
		server:destroy()
		if #problems > 0 then
			error(
				"Server did not release per-player state on PlayerRemoving: " .. table.concat(problems, "; "),
				2
			)
		end
	end)

	it("stops polling, removes job, and stops firing to a player who leaves mid-stream", function()
		local serverRemotes, _, sent = newRemotes()
		local fakePlayers = newFakePlayers()
		local player = { UserId = 202 }
		fakePlayers:add(player)
		local answerId = "ans-cleanup-b"
		local pollCounts: { [string]: number } = {}
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				T.eq(options.Url, "https://relay.test/v1/answers")
				return jsonResponse(200, { id = answerId })
			end
			local polledId = urlAnswerId(options.Url)
			pollCounts[polledId] = (pollCounts[polledId] or 0) + 1
			return jsonResponse(200, {
				chunks = {
					{ seq = pollCounts[polledId], text = "chunk" .. tostring(pollCounts[polledId]) .. "\n" },
				},
				done = false,
			})
		end)
		local logs: { string } = {}
		local server = Server.new(baseOptions(http, serverRemotes, fakePlayers, function(...: any)
			local parts = {}
			for i = 1, select("#", ...) do
				parts[i] = tostring(select(i, ...))
			end
			table.insert(logs, table.concat(parts, " "))
		end))

		local id, err = server:ask(player, "stream please")
		T.eq(err, nil)
		T.eq(id, answerId)
		waitUntil(function()
			return (pollCounts[answerId] or 0) >= 3 and #sent >= 1
		end, 2, "mid-stream polling and deltas")

		fakePlayers:leave(player)
		local pollsAtLeave = pollCounts[answerId] or 0
		local sentAtLeave = #sent
		task.wait(0.2)

		local pollsAfterLeave = (pollCounts[answerId] or 0) - pollsAtLeave
		local firesAfterLeave = #sent - sentAtLeave
		local problems: { string } = {}
		if pollsAfterLeave > 0 then
			table.insert(problems, "relay GETs continued for the left player's answer id")
		end
		if server._jobs[id] ~= nil then
			table.insert(problems, "in-flight job remains in server._jobs")
		end
		if firesAfterLeave > 0 then
			table.insert(problems, "Stream:FireClient was called for the removed player after PlayerRemoving")
		end
		if #logs > 0 then
			table.insert(problems, "logger received error output: " .. table.concat(logs, " | "))
		end
		server:destroy()
		if #problems > 0 then
			error("In-flight answer was not stopped on PlayerRemoving: " .. table.concat(problems, "; "), 2)
		end
	end)

	it("releases state for 50 players who each ask once and leave", function()
		local serverRemotes, _, sent = newRemotes()
		local fakePlayers = newFakePlayers()
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				return jsonResponse(200, { id = "ans-c-" .. tostring(body.playerId) })
			end
			return jsonResponse(200, { chunks = {}, done = true })
		end)
		local server = Server.new(baseOptions(http, serverRemotes, fakePlayers, function() end))

		local players = {}
		for i = 1, 50 do
			local player = { UserId = 1000 + i }
			fakePlayers:add(player)
			players[i] = player
			local id, err = server:ask(player, "question " .. tostring(i))
			T.eq(err, nil)
			T.eq(id, "ans-c-" .. tostring(player.UserId))
		end
		waitUntil(function()
			for _, player in ipairs(players) do
				if doneCount(sent, "ans-c-" .. tostring(player.UserId)) < 1 then
					return false
				end
			end
			return true
		end, 4, "50 completed answers")

		for _, player in ipairs(players) do
			fakePlayers:leave(player)
		end

		local playersLeft = tableSize(server._players)
		local jobsLeft = tableSize(server._jobs)
		server:destroy()
		if playersLeft ~= 0 or jobsLeft ~= 0 then
			error(
				string.format(
					"BUG: Server leaked per-player state after 50 players left: %d _players entries and %d _jobs entries remain",
					playersLeft,
					jobsLeft
				),
				2
			)
		end
	end)

	it("server:destroy() during active answers stops all polling", function()
		local serverRemotes, _, sent = newRemotes()
		local http = newFakeHttp(function(options, _index)
			if options.Method == "POST" then
				local body = Json.decode(options.Body)
				return jsonResponse(200, { id = "ans-d-" .. tostring(body.playerId) })
			end
			return jsonResponse(200, { chunks = { { seq = 1, text = "partial\n" } }, done = false })
		end)
		local server = Server.new(baseOptions(http, serverRemotes, nil, function() end))

		local players = { { UserId = 301 }, { UserId = 302 } }
		for _, player in ipairs(players) do
			local id, err = server:ask(player, "keep going")
			T.eq(err, nil)
			T.eq(id, "ans-d-" .. tostring(player.UserId))
		end
		waitUntil(function()
			local polls = 0
			for _, request in ipairs(http.requests) do
				if request.method == "GET" then
					polls += 1
				end
			end
			return polls >= 4
		end, 2, "active polling for both players")

		server:destroy()
		local pollsAtDestroy = 0
		local firesAtDestroy = #sent
		for _, request in ipairs(http.requests) do
			if request.method == "GET" then
				pollsAtDestroy += 1
			end
		end
		task.wait(0.15)
		local pollsAfterDestroy = 0
		for _, request in ipairs(http.requests) do
			if request.method == "GET" then
				pollsAfterDestroy += 1
			end
		end
		local firesAfterDestroy = #sent - firesAtDestroy
		T.eq(pollsAfterDestroy, pollsAtDestroy, "no polls after server:destroy()")
		T.eq(firesAfterDestroy, 0, "no FireClient after server:destroy()")
		T.eq(tableSize(server._jobs), 0, "jobs cleared by server:destroy()")
	end)
end
