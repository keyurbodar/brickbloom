--!strict
-- Server-side transport: talks to the Brickbloom relay and streams answers to players.
--
--   local Server = require("../transport/Server")
--   local server = Server.new({
--       relayUrl = "https://relay.example",
--       secret = "shared-secret",
--   })
--   server:onAction("approveOrder", function(player, params) ... end)
--   local answerId = server:ask(player, { { role = "user", content = "Show my orders" } })
--
-- The game server is the only place allowed to make HTTP requests. It POSTs the
-- conversation to the relay, then delivers the generated text:
--   * Studio + HttpService:CreateWebStreamClient -> SSE (`/stream`)
--   * live servers -> polling (`/poll?after=<seq>`) every 0.15s, backing off to 1s on 429/5xx.
-- A shared budget of 450 requests/minute across all answers is enforced server-wide.
-- Streamed payloads are fired on `ReplicatedStorage.OpenUI.Stream`:
--   Stream:FireClient(player, { id, text = <new text since last fire>, done, error })
--   Stream:FireClient(player, { id, actionResult = { name, ok, message? } })
--
-- When `actions` declarations are passed to `Server.new`, incoming game actions are
-- validated before their handler runs and rate-limited per player.
--
-- Roblox requires AI-written text shown to players to pass TextService filtering. Each
-- answer streams through Filter.stream: only finished statements are sent, with their string
-- literals filtered for that player (Filter.roblox). `textFilter = function(player) return
-- filterBatch end` replaces it; `textFilter = false` turns filtering off (tests only).

local Json = require("../lang/json")
local Filter = require("./filter")
local task = require("../lang/task")
local Actions = require("./actions")
local Locale = require("./locale")
local Js = require("../lang/js")
local MessageFormat = require("../lang/message")

-- Secret objects cannot be concatenated; they carry their own prefix API.
local SECRET_TYPE = "Secret"

local function bearer(secret: any): any
	if typeof(secret) == SECRET_TYPE then
		return secret:AddPrefix("Bearer ")
	end
	return "Bearer " .. secret
end

local Server = {}
Server.__index = Server

local ACTION_COOLDOWN = 0.25
local ACTION_LIMIT = 20
local ACTION_WINDOW = 10
local GAME_NAME_LIMIT = 80
-- Actions may only reference this many of a player's most recent answers.
local MAX_OWNED_ANSWERS = 20
-- The relay rejects messages over 4000 characters; a follow-up turn drops its form state and
-- context (keeping the message) rather than exceed this.
local FOLLOWUP_LIMIT = 3500
-- Per-message cap matching the relay (413 above it), and the visible text of a follow-up click.
local MESSAGE_LIMIT = 4000
local FOLLOWUP_MESSAGE_LIMIT = 500
local ACTION_NAME_LIMIT = 64
local GAME_ACTIONS_LIMIT = 3000
local GAME_CATALOG_LIMIT = 4000
local GAME_CONTEXT_LIMIT = 2000
local ACTION_ERROR_MESSAGES: { [string]: string } = {
	unknown_action = "Unknown action",
	bad_params = "Invalid action",
	rate_limited = "Too fast — please wait a moment",
}

-- Cuts at the last complete line inside the relay limit; a single oversized line
-- is cut at the character limit.
local function truncateGameText(text: string, limit: number): string
	if #text <= limit then
		return text
	end
	local cut: number? = nil
	if string.sub(text, limit + 1, limit + 1) == "\n" then
		cut = limit
	else
		local prefix = string.sub(text, 1, limit)
		local lastNewline = string.find(prefix, "\n[^\n]*$")
		if lastNewline ~= nil then
			cut = lastNewline - 1
		end
	end
	if cut ~= nil and cut > 0 then
		return string.sub(text, 1, cut)
	end
	-- Never split a UTF-8 sequence: step back over continuation bytes.
	cut = limit
	while cut > 0 do
		local nextByte = string.byte(text, cut + 1)
		if nextByte == nil or nextByte < 0x80 or nextByte >= 0xC0 then
			break
		end
		cut -= 1
	end
	return string.sub(text, 1, cut)
end

local function actionErrorMessage(code: any): string
	if type(code) == "string" then
		local message = ACTION_ERROR_MESSAGES[code]
		if message ~= nil then
			return message
		end
	end
	return "Something went wrong"
end

local function normalizeActionResult(result: any): { ok: boolean, message: string? }
	if type(result) == "table" then
		local message: string? = nil
		if type(result.message) == "string" and result.message ~= "" then
			message = string.sub(result.message, 1, 200)
		end
		return { ok = result.ok ~= false, message = message }
	end
	if result == false then
		return { ok = false, message = nil }
	end
	return { ok = true, message = nil }
end

export type Message = { role: string, content: string }
export type ActionEvent = {
	type: string,
	params: { [string]: any }?,
	humanFriendlyMessage: string?,
	formState: { [string]: any }?,
	formName: string?,
}
export type ActionResult = {
	name: string,
	ok: boolean,
	message: string?,
}
export type StreamPayload = {
	id: string,
	seq: number?, -- 1, 2, 3… per answer, so clients can drop a payload they already applied
	text: string?,
	done: boolean?,
	error: string?,
	actionResult: ActionResult?,
}
export type Remotes = { Stream: any, Action: any }
export type TextFilter = (player: any) -> Filter.FilterBatch
export type ActionHandler = (player: any, params: { [string]: any }) -> any
export type GameOptions = {
	name: string?,
	catalog: any?, -- Assets catalog (has :toPrompt()) or a preformatted string
	context: ((player: any) -> string)?,
}
export type Options = {
	relayUrl: string,
	secret: any, -- string, or a Secret from HttpService:GetSecret
	remotes: Remotes?,
	textFilter: (TextFilter | false)?,
	actions: Actions.Declarations?,
	game: GameOptions?,
	http: any?,
	runService: any?,
	replicatedStorage: any?,
	players: any?, -- Players service (PlayerRemoving); defaults to the engine service
	pollInterval: number?,
	backoffInterval: number?,
	batchInterval: number?,
	budget: number?,
	budgetWindow: number?,
	rateLimit: number?,
	rateWindow: number?,
	maxHistory: number?,
	clock: (() -> number)?,
	logger: ((...any) -> ())?,
	-- Called with the answer's filtered text so far each time more of it reaches the player.
	-- Use it to mirror answers server-side (a world sign, logs) without trusting the client.
	onAnswer: ((player: any, id: string, text: string, done: boolean, failed: boolean) -> ())?,
}

local function defaultWarn(...)
	local env = getfenv() :: any
	local warnFn = env.warn :: ((...any) -> any)?
	if warnFn ~= nil then
		warnFn(...)
	else
		print(...)
	end
end

local function getService(name: string): any
	local env = getfenv() :: any
	local g: any = env.game
	if g == nil then
		g = (_G :: any).game
	end
	return g:GetService(name)
end

local function newInstance(className: string): any
	local env = getfenv() :: any
	local class: any = env.Instance
	if class == nil then
		class = (_G :: any).Instance
	end
	return class.new(className)
end

local function statusOf(response: any): number
	if type(response) ~= "table" then
		return 0
	end
	local status = tonumber(response.StatusCode)
	if status ~= nil then
		return status
	end
	return if response.Success == true then 200 else 0
end

local function jsonDecode(value: any): (any, string?)
	if type(value) ~= "string" then
		if type(value) == "table" then
			return value, nil
		end
		return nil, "response body is not a string"
	end
	local ok, decoded = pcall(Json.decode, value)
	if not ok then
		return nil, tostring(decoded)
	end
	return decoded, nil
end

local function responseDetail(response: any): string
	if type(response) ~= "table" then
		return ""
	end
	local body = response.Body
	if type(body) ~= "string" or body == "" then
		return ""
	end
	if #body > 200 then
		body = string.sub(body, 1, 200) .. "..."
	end
	return " " .. body
end

local function normalizeMessages(messages: any): ({ Message }, string?)
	if type(messages) == "string" then
		if messages == "" then
			return {}, "message must not be empty"
		end
		return { { role = "user", content = messages } }, nil
	end
	if type(messages) ~= "table" then
		return {}, "messages must be a string or an array of {role, content}"
	end
	local singleRole: any = messages.role
	local singleContent: any = messages.content
	if type(singleRole) == "string" and type(singleContent) == "string" then
		return { { role = singleRole, content = singleContent } }, nil
	end
	local list: { Message } = {}
	for _, item in ipairs(messages) do
		local itemAny: any = item
		local role: any = itemAny.role
		local content: any = itemAny.content
		if type(item) ~= "table" or type(role) ~= "string" or type(content) ~= "string" then
			return {}, "messages must contain {role, content} strings"
		end
		table.insert(list, { role = role, content = content })
	end
	if #list == 0 then
		return {}, "messages must not be empty"
	end
	return list, nil
end

local function inferSseEvent(data: any): (string?, any)
	if type(data) ~= "table" then
		return nil, nil
	end
	if type(data.event) == "string" then
		return data.event, data.data
	end
	if data.seq ~= nil or data.text ~= nil then
		if data.done == true then
			return "done", data
		end
		return "delta", data
	end
	if data.error ~= nil then
		return "error", data
	end
	if data.message ~= nil and data.model == nil then
		return "error", data
	end
	if data.done == true or data.model ~= nil or next(data) == nil then
		return "done", data
	end
	return "done", data
end

-- Parses either a full SSE event block ("event: delta\ndata: {...}") or the bare data
-- payload that WebStreamClient.MessageReceived delivers for SSE events.
local function parseSseMessage(message: any): (string?, any)
	if type(message) == "table" then
		return inferSseEvent(message)
	end
	if type(message) ~= "string" then
		return nil, nil
	end
	local trimmed = string.match(message, "^%s*(.-)%s*$") or message
	if trimmed == "" then
		return nil, nil
	end
	if trimmed == "[DONE]" then
		return "done", {}
	end

	local normalized = string.gsub(message, "\r\n", "\n")
	normalized = string.gsub(normalized, "\r", "\n")
	local firstLine = string.match(normalized, "^([^\n]*)") or normalized
	local looksLikeBlock = string.sub(firstLine, 1, 6) == "event:"
		or string.sub(firstLine, 1, 5) == "data:"
		or string.find(normalized, "\nevent:", 1, true) ~= nil
		or string.find(normalized, "\ndata:", 1, true) ~= nil

	if looksLikeBlock then
		local eventName = "message"
		local dataLines: { string } = {}
		local sawField = false
		for line in string.gmatch(normalized .. "\n", "(.-)\n") do
			if string.sub(line, 1, 6) == "event:" then
				eventName = string.match(line, "^event:%s*(.-)%s*$") or "message"
				sawField = true
			elseif string.sub(line, 1, 5) == "data:" then
				local value = string.sub(line, 6)
				if string.sub(value, 1, 1) == " " then
					value = string.sub(value, 2)
				end
				table.insert(dataLines, value)
				sawField = true
			end
		end
		if sawField then
			local raw = table.concat(dataLines, "\n")
			if raw == "[DONE]" then
				return "done", {}
			end
			local decoded, err = jsonDecode(raw)
			if err == nil then
				if eventName == "message" then
					return inferSseEvent(decoded)
				end
				return eventName, decoded
			end
			if eventName ~= "message" then
				return eventName, raw
			end
			return nil, nil
		end
	end

	local decoded, err = jsonDecode(trimmed)
	if err == nil then
		return inferSseEvent(decoded)
	end
	return nil, nil
end

local function ensureRemotes(replicatedStorage: any): Remotes
	local folder = replicatedStorage:FindFirstChild("OpenUI")
	if folder == nil then
		folder = newInstance("Folder")
		folder.Name = "OpenUI"
		folder.Parent = replicatedStorage
	end
	local function ensureEvent(name: string): any
		local existing = folder:FindFirstChild(name)
		if existing ~= nil then
			return existing
		end
		local remote = newInstance("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		return remote
	end
	return { Stream = ensureEvent("Stream"), Action = ensureEvent("Action") }
end

function Server.new(options: Options): any
	assert(type(options) == "table", "Server.new requires an options table")
	assert(type(options.relayUrl) == "string" and options.relayUrl ~= "", "Server.new requires relayUrl")
	assert(
		type(options.secret) == "string" or typeof(options.secret) == SECRET_TYPE,
		"Server.new requires secret (string or HttpService:GetSecret)"
	)

	local self = setmetatable({}, Server) :: any
	self.relayUrl = (string.gsub(options.relayUrl, "/+$", ""))
	self.secret = options.secret
	self.pollInterval = options.pollInterval or 0.15
	self.backoffInterval = options.backoffInterval or 1
	self.batchInterval = options.batchInterval or 0.1
	self.budget = options.budget or 450
	self.budgetWindow = options.budgetWindow or 60
	self.rateLimit = options.rateLimit or 10
	self.rateWindow = options.rateWindow or 60
	self.maxHistory = options.maxHistory or 10
	if options.textFilter == false then
		self.textFilter = function(_player: any): Filter.FilterBatch
			return function(values: { string }): { string }
				return values
			end
		end
	else
		self.textFilter = options.textFilter
			or function(player: any): Filter.FilterBatch
				return Filter.roblox(player)
			end
	end
	self.logger = options.logger or defaultWarn
	self.clock = options.clock or os.clock
	self._actionValidator = if options.actions ~= nil then Actions.new(options.actions) else nil
	self._actionsPrompt = if self._actionValidator ~= nil then self._actionValidator:prompt() else nil
	self._game = options.game
	self._onAnswer = options.onAnswer

	if options.http ~= nil then
		self.http = options.http
	else
		self.http = getService("HttpService")
	end
	if options.runService ~= nil then
		self.runService = options.runService
	elseif options.http ~= nil then
		self.runService = {
			IsStudio = function()
				return false
			end,
		}
	else
		self.runService = getService("RunService")
	end
	if options.remotes ~= nil then
		self.remotes = options.remotes
	else
		local replicatedStorage = options.replicatedStorage
		if replicatedStorage == nil then
			replicatedStorage = getService("ReplicatedStorage")
		end
		self.remotes = ensureRemotes(replicatedStorage)
	end

	self._players = {} :: { [any]: any }
	self._actions = {} :: { [string]: ActionHandler }
	self._jobs = {} :: { [string]: any }
	self._budgetTimes = {} :: { number }
	self._connections = {} :: { any }

	self._actionConnection = self.remotes.Action.OnServerEvent:Connect(function(player: any, payload: any)
		self:_onAction(player, payload)
	end)

	-- Forget a player the moment they leave: stop their answer and drop their history.
	local players = options.players
	if players == nil and options.http == nil then
		players = getService("Players")
	end
	if players ~= nil then
		local ok, connection = pcall(function()
			return players.PlayerRemoving:Connect(function(player: any)
				self:_removePlayer(player)
			end)
		end)
		if ok then
			self._removingConnection = connection
		end
	end

	return self
end

function Server._removePlayer(self: any, player: any)
	local state = self._players[player]
	if state == nil then
		return
	end
	self._players[player] = nil
	local id = state.activeId
	local job = if id ~= nil then self._jobs[id] else nil
	if job ~= nil then
		job.completed = true
		job.flushScheduled = false
		self._jobs[id] = nil
		self:_closeStream(job)
	end
end

function Server._log(self: any, ...: any)
	local ok, err = pcall(self.logger, ...)
	if not ok then
		defaultWarn("[OpenUI] logger failed:", err)
	end
end

function Server._playerState(self: any, player: any): any
	local state = self._players[player]
	if state == nil then
		state = {
			history = {} :: { Message },
			questions = {} :: { number },
			actionTimes = {} :: { number },
			lastActionAt = nil :: number?,
			active = false,
			activeId = nil :: string?,
			-- Answer ids this player was given (newest last); actions must name one of them.
			answerIds = {} :: { string },
		}
		self._players[player] = state
	end
	return state
end

function Server._pruneQuestions(self: any, state: any, now: number)
	local questions = state.questions
	local cutoff = now - self.rateWindow
	local kept: { number } = {}
	for _, timestamp in ipairs(questions) do
		if timestamp > cutoff then
			table.insert(kept, timestamp)
		end
	end
	state.questions = kept
end

function Server._appendHistory(self: any, state: any, messages: { Message })
	for _, message in ipairs(messages) do
		table.insert(state.history, { role = message.role, content = message.content })
	end
	while #state.history > self.maxHistory do
		table.remove(state.history, 1)
	end
end

function Server._acquireBudget(self: any)
	while true do
		local now = self.clock()
		local times = self._budgetTimes
		while #times > 0 and now - times[1] >= self.budgetWindow do
			table.remove(times, 1)
		end
		if #times < self.budget then
			table.insert(times, now)
			return
		end
		local waitFor = self.budgetWindow - (now - times[1]) + 0.001
		if waitFor < 0 then
			waitFor = 0
		end
		if waitFor > 0 then
			task.wait(waitFor)
		end
	end
end

function Server._request(
	self: any,
	method: string,
	path: string,
	body: string?,
	accept: string?
): (any, string?)
	local headers: { [string]: string } = {
		Authorization = bearer(self.secret),
		Accept = accept or "application/json",
	}
	if body ~= nil then
		headers["Content-Type"] = "application/json"
	end
	local request: any = {
		Url = self.relayUrl .. path,
		Method = method,
		Headers = headers,
	}
	if body ~= nil then
		request.Body = body
	end

	self:_acquireBudget()
	local ok, response = pcall(function()
		return self.http:RequestAsync(request)
	end)
	if not ok then
		return nil, tostring(response)
	end
	if type(response) ~= "table" then
		return nil, "HttpService returned an invalid response"
	end
	return response, nil
end

-- The relay rate-limits per player and per game server.
local function serverId(): string
	local g: any = (getfenv() :: any).game
	local jobId = if g ~= nil then g.JobId else nil
	return if type(jobId) == "string" and jobId ~= "" then jobId else "studio"
end

function Server._gamePayload(self: any, player: any): { [string]: string }?
	local payload: { [string]: string } = {}

	local actionsPrompt = self._actionsPrompt
	if type(actionsPrompt) == "string" and actionsPrompt ~= "" then
		payload.actions = truncateGameText(actionsPrompt, GAME_ACTIONS_LIMIT)
	end

	local gameOptions = self._game
	if type(gameOptions) == "table" then
		local name = gameOptions.name
		if type(name) == "string" and name ~= "" then
			payload.name = truncateGameText(name, GAME_NAME_LIMIT)
		end

		local catalog = gameOptions.catalog
		local catalogText: string? = nil
		if type(catalog) == "string" then
			catalogText = catalog
		elseif type(catalog) == "table" and type(catalog.toPrompt) == "function" then
			local ok, result = pcall(function()
				return catalog:toPrompt()
			end)
			if ok and type(result) == "string" then
				catalogText = result
			else
				self:_log("[OpenUI] game.catalog failed:", result)
			end
		end
		if catalogText ~= nil and catalogText ~= "" then
			payload.catalog = truncateGameText(catalogText, GAME_CATALOG_LIMIT)
		end

		local contextFn = gameOptions.context
		if type(contextFn) == "function" then
			local ok, result = pcall(contextFn, player)
			if ok then
				if type(result) == "string" and result ~= "" then
					payload.context = truncateGameText(result, GAME_CONTEXT_LIMIT)
				end
			else
				self:_log("[OpenUI] game.context failed:", result)
			end
		end
	end

	if next(payload) == nil then
		return nil
	end
	return payload
end

function Server._postAnswer(self: any, player: any, messages: { Message }): (string?, string?)
	local snapshot: { Message } = {}
	for i, message in ipairs(messages) do
		snapshot[i] = { role = message.role, content = message.content }
	end
	local bodyTable: any = {
		messages = snapshot,
		playerId = tostring(player.UserId),
		serverId = serverId(),
	}
	local game = self:_gamePayload(player)
	if game ~= nil then
		bodyTable.game = game
	end
	-- The player's Roblox language, so the answer is written in it.
	bodyTable.locale = Locale.forPlayer(player)
	local body = Json.encode(bodyTable)
	local response, requestErr = self:_request("POST", "/v1/answers", body, "application/json")
	if response == nil then
		return nil, "relay request failed: " .. tostring(requestErr)
	end
	local status = statusOf(response)
	if status < 200 or status >= 300 then
		return nil, string.format("relay POST failed: HTTP %d%s", status, responseDetail(response))
	end
	local decoded, decodeErr = jsonDecode(response.Body)
	if decodeErr ~= nil or type(decoded) ~= "table" or type(decoded.id) ~= "string" or decoded.id == "" then
		return nil, "relay POST returned no answer id" .. (if decodeErr then ": " .. decodeErr else "")
	end
	return decoded.id, nil
end

function Server._submit(self: any, player: any, messages: { Message }): (string?, string?)
	local state = self:_playerState(player)
	if state.active then
		return nil, "player already has an active answer"
	end
	local now = self.clock()
	self:_pruneQuestions(state, now)
	if #state.questions >= self.rateLimit then
		return nil, "question rate limit exceeded"
	end
	for _, message in ipairs(messages) do
		if #message.content > MESSAGE_LIMIT then
			return nil, "message too long"
		end
	end
	state.active = true
	table.insert(state.questions, now)
	-- History only keeps turns the relay accepted: a rejected question must not poison the
	-- next request.
	local outgoing: { Message } = table.clone(state.history)
	for _, message in ipairs(messages) do
		table.insert(outgoing, { role = message.role, content = message.content })
	end
	while #outgoing > self.maxHistory do
		table.remove(outgoing, 1)
	end
	local id, err = self:_postAnswer(player, outgoing)
	if id == nil then
		state.active = false
		return nil, err
	end
	self:_appendHistory(state, messages)
	state.activeId = id
	table.insert(state.answerIds, id)
	while #state.answerIds > MAX_OWNED_ANSWERS do
		table.remove(state.answerIds, 1)
	end
	self:_startDelivery(player, state, id)
	return id, nil
end

function Server._ownsAnswer(self: any, player: any, id: any): boolean
	if type(id) ~= "string" then
		return false
	end
	local state = self._players[player]
	if state == nil then
		return false
	end
	return table.find(state.answerIds, id) ~= nil
end

-- Asks the relay a question for `player` and starts streaming the answer.
-- `messages` may be a user string, a single {role, content} message, or an array of messages.
-- Returns the answer id, or nil and an error string when rate-limited/active or the POST fails.
function Server.ask(self: any, player: any, messages: any): (string?, string?)
	local normalized, err = normalizeMessages(messages)
	if err ~= nil then
		return nil, err
	end
	return self:_submit(player, normalized)
end

function Server._startDelivery(self: any, player: any, state: any, id: string)
	local job = {
		id = id,
		player = player,
		state = state,
		rawText = "",
		sentLen = 0,
		-- Filtered text already fired to the client, and the filter's streaming state.
		sentText = "",
		fireSeq = 0,
		streamer = Filter.stream(self.textFilter(player)),
		filtering = false,
		flushScheduled = false,
		completed = false,
		streamClient = nil :: any,
	}
	self._jobs[id] = job

	local studio = false
	local ok = pcall(function()
		studio = self.runService:IsStudio() == true
	end)
	if not ok then
		studio = false
	end
	local hasStreamClient = self.http.CreateWebStreamClient ~= nil
	if studio and hasStreamClient then
		task.spawn(function()
			self:_deliverSse(job)
		end)
	else
		task.spawn(function()
			self:_deliverPoll(job)
		end)
	end
end

function Server._fireStream(self: any, player: any, payload: StreamPayload)
	if self._players[player] == nil then
		return -- left the game (or never asked)
	end
	local ok, err = pcall(function()
		self.remotes.Stream:FireClient(player, payload)
	end)
	if not ok then
		self:_log("[OpenUI] failed to fire Stream to client:", err)
	end
end

-- Feeds raw text received since the last call through the job's filter and returns the
-- filtered text that is ready to send. TextService yields, so calls are serialized per job.
function Server._filterPending(self: any, job: any, final: boolean): string
	while job.filtering do
		task.wait()
	end
	job.filtering = true
	local raw = string.sub(job.rawText, job.sentLen + 1)
	job.sentLen = #job.rawText
	local ok, result = pcall(function(): string
		local out = job.streamer:push(raw)
		if final then
			out ..= job.streamer:finish()
		end
		return out
	end)
	job.filtering = false
	if not ok then
		-- Never fall back to unfiltered text.
		self:_log("[OpenUI] text filter failed:", result)
		return ""
	end
	job.sentText ..= result
	return result
end

function Server._notifyAnswer(self: any, job: any, done: boolean, failed: boolean)
	local hook = self._onAnswer
	if hook == nil or self._players[job.player] == nil then
		return
	end
	local text = job.sentText
	task.spawn(function()
		local ok, err = pcall(hook, job.player, job.id, text, done, failed)
		if not ok then
			self:_log("[OpenUI] onAnswer failed:", err)
		end
	end)
end

function Server._flushDelta(self: any, job: any)
	if job.completed or job.sentLen == #job.rawText then
		return
	end
	-- Send even if the job completed while the filter yielded: _completeJob waits for this
	-- filter call to finish, and firing happens before it resumes, so order is kept.
	local text = self:_filterPending(job, false)
	if text == "" then
		return
	end
	job.fireSeq += 1
	self:_fireStream(job.player, {
		id = job.id,
		seq = job.fireSeq,
		text = text,
		done = false,
	})
	self:_notifyAnswer(job, false, false)
end

function Server._appendChunk(self: any, job: any, text: string)
	if job.completed or text == "" then
		return
	end
	job.rawText ..= text
	if not job.flushScheduled then
		job.flushScheduled = true
		task.delay(self.batchInterval, function()
			job.flushScheduled = false
			if job.completed then
				return
			end
			self:_flushDelta(job)
		end)
	end
end

function Server._closeStream(self: any, job: any)
	local client = job.streamClient
	if client ~= nil then
		local closeFn = client.Close :: ((any) -> ())?
		if closeFn ~= nil then
			pcall(function()
				closeFn(client)
			end)
		end
	end
end

function Server._completeJob(self: any, job: any, err: string?)
	if job.completed then
		return
	end
	job.completed = true
	job.flushScheduled = false
	self._jobs[job.id] = nil

	local player = job.player
	local state = job.state
	local textPayload = ""

	-- Whatever arrived, including a partial answer before an error, goes out filtered.
	textPayload = self:_filterPending(job, true)
	if err == nil and job.sentText ~= "" then
		self:_appendHistory(state, { { role = "assistant", content = job.sentText } })
	end

	state.active = false
	state.activeId = nil
	self:_closeStream(job)

	job.fireSeq += 1
	local payload: StreamPayload = {
		id = job.id,
		seq = job.fireSeq,
		text = textPayload,
		done = true,
	}
	if err ~= nil then
		-- Details (provider errors, model names) stay in the server log; players get a code.
		self:_log("[OpenUI] answer failed:", job.id, tostring(err))
		payload.error = "answer_failed"
	end
	self:_fireStream(player, payload)
	self:_notifyAnswer(job, true, err ~= nil)
end

function Server._deliverSse(self: any, job: any)
	self:_acquireBudget()

	local env = getfenv() :: any
	local streamType: any = 0
	if env.Enum ~= nil and env.Enum.WebStreamClientType ~= nil then
		streamType = env.Enum.WebStreamClientType.SSE
	end
	local requestOptions = {
		Url = self.relayUrl .. "/v1/answers/" .. job.id .. "/stream",
		Method = "GET",
		Headers = {
			Authorization = bearer(self.secret),
			Accept = "text/event-stream",
		},
	}

	local client: any
	local ok, createErr = pcall(function()
		client = self.http:CreateWebStreamClient(streamType, requestOptions)
	end)
	if not ok or client == nil then
		self:_completeJob(job, "stream connection failed: " .. tostring(createErr or "no client"))
		return
	end
	job.streamClient = client

	pcall(function()
		client.MessageReceived:Connect(function(message: any)
			if job.completed then
				return
			end
			local eventName, data = parseSseMessage(message)
			if eventName == "delta" then
				local text = ""
				if type(data) == "table" and type(data.text) == "string" then
					text = data.text
				end
				self:_appendChunk(job, text)
			elseif eventName == "done" then
				self:_completeJob(job, nil)
			elseif eventName == "error" then
				local messageText = "relay stream error"
				if type(data) == "table" and type(data.message) == "string" then
					messageText = data.message
				elseif type(data) == "table" and type(data.error) == "string" then
					messageText = data.error
				elseif type(data) == "string" and data ~= "" then
					messageText = data
				end
				self:_completeJob(job, messageText)
			end
		end)
	end)
	pcall(function()
		client.Error:Connect(function(status: any, errorMessage: any)
			if job.completed then
				return
			end
			self:_completeJob(
				job,
				string.format("stream error (%s): %s", tostring(status), tostring(errorMessage))
			)
		end)
	end)
	pcall(function()
		client.Closed:Connect(function()
			if job.completed then
				return
			end
			self:_completeJob(job, nil)
		end)
	end)
end

function Server._deliverPoll(self: any, job: any)
	local after = 0
	while not job.completed do
		local path = "/v1/answers/" .. job.id .. "/poll?after=" .. tostring(after)
		local response, requestErr = self:_request("GET", path, nil, "application/json")
		if job.completed then
			return
		end

		if response == nil then
			self:_log("[OpenUI] poll request failed:", requestErr)
			task.wait(self.backoffInterval)
		else
			local status = statusOf(response)
			if status == 200 then
				local decoded, decodeErr = jsonDecode(response.Body)
				if decodeErr ~= nil or type(decoded) ~= "table" then
					self:_completeJob(
						job,
						"relay poll returned invalid JSON: " .. tostring(decodeErr or "not an object")
					)
					return
				end
				local chunks = decoded.chunks
				if type(chunks) == "table" then
					local previousAfter = after
					for _, chunk in ipairs(chunks) do
						if type(chunk) == "table" then
							local chunkAny: any = chunk
							local seq = tonumber(chunkAny.seq)
							local accept = true
							if seq ~= nil then
								accept = seq > previousAfter
								if seq > after then
									after = seq
								end
							end
							local chunkText: any = chunkAny.text
							if accept and type(chunkText) == "string" then
								self:_appendChunk(job, chunkText)
							end
						end
					end
				end
				if type(decoded.error) == "string" and decoded.error ~= "" then
					self:_completeJob(job, decoded.error)
					return
				elseif decoded.done == true then
					self:_completeJob(job, nil)
					return
				end
				task.wait(self.pollInterval)
			elseif status == 429 or status >= 500 then
				task.wait(self.backoffInterval)
			else
				self:_completeJob(
					job,
					string.format("relay poll failed: HTTP %d%s", status, responseDetail(response))
				)
				return
			end
		end
	end
end

function Server.onAction(self: any, name: string, handler: ActionHandler)
	assert(type(name) == "string" and name ~= "", "onAction requires an action name")
	assert(type(handler) == "function", "onAction requires a handler function")
	self._actions[name] = handler
end

-- The user turn for a follow-up, in the spec's reference stored form (prompt.md 6.3):
--   ]]>openui:content\n<message>\n]]>openui:context\n["User clicked: <message>", <formState>, <context?>]
-- The relay turns it into the model's "<message>\ncontext and form values = <json>".
local function followupTurn(message: string, formState: any, context: any): string
	local parts: { any } = { "User clicked: " .. message }
	local hasForm = type(formState) == "table" and next(formState) ~= nil
	if hasForm or context ~= nil then
		table.insert(parts, if hasForm then formState else Js.object({}))
	end
	if context ~= nil then
		table.insert(parts, context)
	end
	local ok, built = pcall(MessageFormat.buildMessage, { content = message, context = Js.array(parts) })
	if ok and type(built) == "string" and #built <= FOLLOWUP_LIMIT then
		return built
	end
	return message
end

function Server._startFollowup(self: any, player: any, message: string, turn: string?): (string?, string?)
	if message == "" then
		return nil, "continue_conversation message must not be empty"
	end
	if #message > FOLLOWUP_MESSAGE_LIMIT then
		return nil, "continue_conversation message too long"
	end
	return self:_submit(player, { { role = "user", content = turn or message } })
end

function Server._sendActionResult(
	self: any,
	player: any,
	id: string,
	name: string,
	ok: boolean,
	message: string?
)
	local result: ActionResult = { name = name, ok = ok }
	if message ~= nil then
		result.message = message
	end
	self:_fireStream(player, { id = id, actionResult = result })
end

function Server._checkActionRate(self: any, player: any): (boolean, string?)
	local state = self:_playerState(player)
	local now = self.clock()
	local kept: { number } = {}
	for _, timestamp in ipairs(state.actionTimes) do
		if now - timestamp < ACTION_WINDOW then
			table.insert(kept, timestamp)
		end
	end
	state.actionTimes = kept
	if state.lastActionAt ~= nil and now - state.lastActionAt < ACTION_COOLDOWN then
		return false, "rate_limited"
	end
	if #kept >= ACTION_LIMIT then
		return false, "rate_limited"
	end
	table.insert(state.actionTimes, now)
	state.lastActionAt = now
	return true, nil
end

function Server._onAction(self: any, player: any, payload: any)
	if type(payload) ~= "table" then
		self:_log("[OpenUI] ignored invalid Action payload")
		return
	end
	local event = payload.event
	if type(event) ~= "table" or type(event.type) ~= "string" then
		self:_log("[OpenUI] ignored Action payload without event.type")
		return
	end

	local actionType = event.type
	if #actionType > ACTION_NAME_LIMIT then
		self:_log("[OpenUI] ignored Action with an oversized type")
		return
	end
	-- Only the player an answer was streamed to may act on it.
	if not self:_ownsAnswer(player, payload.id) then
		self:_log("[OpenUI] ignored action for an answer this player does not own:", tostring(actionType))
		return
	end
	if actionType == "continue_conversation" then
		local message = event.humanFriendlyMessage
		if (type(message) ~= "string" or message == "") and type(event.params) == "table" then
			local fallback = event.params.message
			if type(fallback) == "string" then
				message = fallback
			end
		end
		if type(message) ~= "string" or message == "" then
			self:_log("[OpenUI] ignored continue_conversation without a message")
			return
		end
		local params = if type(event.params) == "table" then event.params else {}
		local turn = followupTurn(message, event.formState, params.context)
		local id, err = self:_startFollowup(player, message, turn)
		if id == nil then
			self:_log("[OpenUI] continue_conversation failed:", err)
		end
		return
	end

	local rawParams = event.params
	local handler = self._actions[actionType]
	local validator = self._actionValidator

	if validator ~= nil then
		local id = if type(payload.id) == "string" then payload.id else ""
		-- Throttle every attempt, valid or not, before doing any work on it.
		local allowed, rateCode = self:_checkActionRate(player)
		if not allowed then
			self:_log("[OpenUI] rejected action", actionType, tostring(rateCode))
			self:_sendActionResult(player, id, actionType, false, actionErrorMessage(rateCode))
			return
		end
		local valid, cleanOrCode = validator:validate(actionType, rawParams)
		if not valid then
			self:_log("[OpenUI] rejected action", actionType, tostring(cleanOrCode))
			self:_sendActionResult(player, id, actionType, false, actionErrorMessage(cleanOrCode))
			return
		end
		if handler == nil then
			self:_log("[OpenUI] ignored unknown action:", tostring(actionType))
			self:_sendActionResult(player, id, actionType, false, actionErrorMessage("unknown_action"))
			return
		end
		local cleanParams = cleanOrCode :: { [string]: any }
		local ok, result = pcall(handler, player, cleanParams)
		if not ok then
			self:_log("[OpenUI] action handler failed", actionType, result)
			self:_sendActionResult(player, id, actionType, false, "Something went wrong")
			return
		end
		local normalized = normalizeActionResult(result)
		self:_sendActionResult(player, id, actionType, normalized.ok, normalized.message)
		return
	end

	if handler == nil then
		self:_log("[OpenUI] ignored unknown action:", tostring(actionType))
		return
	end
	local params: { [string]: any } = {}
	if type(rawParams) == "table" then
		params = rawParams
	end
	local ok, err = pcall(handler, player, params)
	if not ok then
		self:_log("[OpenUI] action handler failed", actionType, err)
	end
end

function Server.destroy(self: any)
	if self._removingConnection ~= nil then
		pcall(function()
			self._removingConnection:Disconnect()
		end)
		self._removingConnection = nil
	end
	if self._actionConnection ~= nil then
		pcall(function()
			self._actionConnection:Disconnect()
		end)
		self._actionConnection = nil
	end
	for _, job in pairs(self._jobs) do
		job.completed = true
		self:_closeStream(job)
	end
	table.clear(self._jobs)
end

return Server
