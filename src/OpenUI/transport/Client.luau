--!strict
-- Client-side transport: listens for streamed answer payloads from the server and feeds
-- them into Sessions created by `onAnswer(id)`. Also forwards UI actions to the server.
--
--   local Client = require("../transport/Client")
--   local client = Client.new({
--       onAnswer = function(id)
--           return Session.new({ parent = frame, library = Library, callbacks = { ... } })
--       end,
--   })
--   client:sendAction(answerId, event)
--   client:destroy()

local Client = {}

-- Finished answers kept for late action results (older ones are dropped).
local MAX_FINISHED = 10
Client.__index = Client

export type ActionResult = {
	name: string,
	ok: boolean,
	message: string?,
}
export type StreamPayload = {
	id: string,
	seq: number?,
	text: string?,
	done: boolean?,
	error: string?,
	actionResult: ActionResult?,
}
export type SessionLike = {
	append: any,
	finish: any,
	destroy: any?,
}
export type Remotes = { Stream: any, Action: any }
export type Options = {
	remotes: Remotes?,
	replicatedStorage: any?,
	onAnswer: (id: string) -> SessionLike,
}

local function warnLog(...: any)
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

local function findRemotes(replicatedStorage: any): Remotes
	local storage: any = replicatedStorage
	local folder: any = storage:FindFirstChild("OpenUI")
	local waitForChild = storage.WaitForChild :: ((any, string) -> any)?
	if folder == nil and waitForChild ~= nil then
		folder = waitForChild(storage, "OpenUI")
	end
	if folder == nil then
		error("[OpenUI] ReplicatedStorage.OpenUI not found; is the Server transport running?")
	end
	local folderAny: any = folder
	local folderWait = folderAny.WaitForChild :: ((any, string) -> any)?
	local stream: any = folderAny:FindFirstChild("Stream")
	if stream == nil and folderWait ~= nil then
		stream = folderWait(folderAny, "Stream")
	end
	local action: any = folderAny:FindFirstChild("Action")
	if action == nil and folderWait ~= nil then
		action = folderWait(folderAny, "Action")
	end
	if stream == nil or action == nil then
		error("[OpenUI] ReplicatedStorage.OpenUI is missing Stream/Action RemoteEvents")
	end
	return { Stream = stream, Action = action }
end

function Client.new(options: Options): any
	assert(type(options) == "table", "Client.new requires an options table")
	assert(type(options.onAnswer) == "function", "Client.new requires onAnswer(id)")

	local self = setmetatable({}, Client) :: any
	self.onAnswer = options.onAnswer
	self.sessions = {} :: { [string]: any }
	self._finishedSessions = {} :: { [string]: any }
	self._finishedOrder = {} :: { string }
	self._lastSeq = {} :: { [string]: number }

	if options.remotes ~= nil then
		self.remotes = options.remotes
	else
		local replicatedStorage = options.replicatedStorage
		if replicatedStorage == nil then
			replicatedStorage = getService("ReplicatedStorage")
		end
		self.remotes = findRemotes(replicatedStorage)
	end

	self._connection = self.remotes.Stream.OnClientEvent:Connect(function(payload: any)
		self:_onStream(payload)
	end)
	return self
end

function Client._onStream(self: any, payload: any)
	if type(payload) ~= "table" or type(payload.id) ~= "string" then
		return
	end
	local id = payload.id
	if payload.actionResult ~= nil then
		if type(payload.actionResult) == "table" then
			local session = self.sessions[id] or self._finishedSessions[id]
			if session ~= nil then
				local actionResultFn = session.actionResult
				if type(actionResultFn) == "function" then
					session:actionResult(payload.actionResult)
				end
			end
		end
		return
	end

	-- A finished answer takes no more text, and a payload whose seq was already applied is a
	-- duplicate. Payloads without seq (older servers) are applied as they arrive.
	if self._finishedSessions[id] ~= nil then
		return
	end
	local seq = payload.seq
	if type(seq) == "number" then
		local last = self._lastSeq[id]
		if last ~= nil and seq <= last then
			return
		end
	end

	local session = self.sessions[id]
	if session == nil then
		session = self.onAnswer(id)
		if session == nil then
			return
		end
		self.sessions[id] = session
	end
	if type(seq) == "number" then
		self._lastSeq[id] = seq
	end

	if type(payload.text) == "string" and payload.text ~= "" then
		session:append(payload.text)
	end

	local errored = false
	if type(payload.error) == "string" and payload.error ~= "" then
		errored = true
		warnLog("[OpenUI] answer failed:", payload.error)
	end

	if payload.done == true or errored then
		session:finish()
		self.sessions[id] = nil
		self._lastSeq[id] = nil
		-- Keep a few finished answers so late action results still reach them.
		self._finishedSessions[id] = session
		table.insert(self._finishedOrder, id)
		while #self._finishedOrder > MAX_FINISHED do
			local oldId = table.remove(self._finishedOrder, 1) :: string
			local old = self._finishedSessions[oldId]
			self._finishedSessions[oldId] = nil
			-- Nothing can reach an evicted answer any more, so release its UI too.
			if old ~= nil and not old.destroyed and type(old.destroy) == "function" then
				pcall(old.destroy, old)
			end
		end
	end
end

-- Sends an OpenUI ActionEvent for `id` to the server.
function Client.sendAction(self: any, id: string, event: any)
	self.remotes.Action:FireServer({ id = id, event = event })
end

function Client.destroy(self: any)
	if self._connection ~= nil then
		pcall(function()
			self._connection:Disconnect()
		end)
		self._connection = nil
	end
	local function destroySession(session: any)
		local sessionAny: any = session
		local destroyFn = sessionAny.destroy :: ((any) -> ())?
		if destroyFn ~= nil then
			pcall(function()
				destroyFn(sessionAny)
			end)
		end
	end
	for id, session in pairs(self.sessions) do
		destroySession(session)
		self.sessions[id] = nil
	end
	for id, session in pairs(self._finishedSessions) do
		destroySession(session)
		self._finishedSessions[id] = nil
	end
end

return Client
