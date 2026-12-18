--!nonstrict
-- Engine shim for Lune's @lune/roblox and tests/mock/roblox.
--
-- Runs inside a Roblox Luau Execution task. It wraps the real engine Datatypes,
-- services and Instances with a small transparent proxy that only adds what the
-- Lune test suite needs and the engine does not expose from a script:
--   * test-firable signals (real RBXScriptSignals cannot be fired from Luau),
--   * property/child/attribute change notifications for those custom signals,
--   * the Mock.* helpers used by the spec suite.
-- Property reads/writes, hierarchy, attributes and every method otherwise go
-- straight to the real engine Instance, so layout/TextBounds/etc. are computed
-- by the engine (where the execution context provides them).

local engineGame = game
local rawInstance = Instance

local UDim = UDim
local UDim2 = UDim2
local Vector2 = Vector2
local Vector3 = Vector3
local Color3 = Color3
local ColorSequence = ColorSequence
local ColorSequenceKeypoint = ColorSequenceKeypoint
local NumberSequence = NumberSequence
local NumberSequenceKeypoint = NumberSequenceKeypoint
local Rect = Rect
local Font = Font
local Enum = Enum
local CFrame = CFrame
local NumberRange = NumberRange
local BrickColor = BrickColor
local TweenInfo = TweenInfo

local engineTask = task

local function pack(...): any
	return { n = select("#", ...), ... }
end

local function callWithOptionalSelf(fn: any, selfArg: any, ...): any
	local ok, arity = pcall(function()
		return debug.info(fn, "a")
	end)
	if ok and type(arity) == "number" and arity == 1 then
		return fn(...)
	end
	return fn(selfArg, ...)
end

-- ---------------------------------------------------------------------------
-- Signals (firable stand-ins for RBXScriptSignal)
-- ---------------------------------------------------------------------------

local Connection: any = {}
Connection.__index = Connection

function Connection:Disconnect()
	if not self.Connected then
		return
	end
	self.Connected = false
	local handlers = self._signal._handlers
	for i = #handlers, 1, -1 do
		if handlers[i] == self then
			table.remove(handlers, i)
			break
		end
	end
end

local Signal: any = {}
Signal.__index = Signal

function Signal.new(debugName: string?): any
	return setmetatable({
		_debugName = debugName,
		_handlers = {},
		_waiters = {},
	}, Signal)
end

function Signal:Connect(fn: any): any
	if type(fn) ~= "function" then
		error("Signal:Connect expects a function", 2)
	end
	local conn = setmetatable({
		Connected = true,
		_signal = self,
		_fn = fn,
		_once = false,
	}, Connection)
	table.insert(self._handlers, conn)
	return conn
end

function Signal:Once(fn: any): any
	if type(fn) ~= "function" then
		error("Signal:Once expects a function", 2)
	end
	local conn = setmetatable({
		Connected = true,
		_signal = self,
		_fn = fn,
		_once = true,
	}, Connection)
	table.insert(self._handlers, conn)
	return conn
end

function Signal:Wait(...): any
	local thread = coroutine.running()
	if thread == nil then
		error("Signal:Wait called from a non-yielding thread", 2)
	end
	table.insert(self._waiters, { thread = thread })
	return coroutine.yield(...)
end

function Signal:Fire(...)
	local snapshot = {}
	for _, conn in ipairs(self._handlers) do
		table.insert(snapshot, conn)
	end
	local firstError = nil
	for _, conn in ipairs(snapshot) do
		if conn.Connected then
			if conn._once then
				conn:Disconnect()
			end
			local ok, err = pcall(conn._fn, ...)
			if not ok and firstError == nil then
				firstError = err
			end
		end
	end

	local waiters = self._waiters
	if #waiters > 0 then
		self._waiters = {}
		for _, waiter in ipairs(waiters) do
			local ok, err = coroutine.resume(waiter.thread, ...)
			if not ok and firstError == nil then
				firstError = err
			end
		end
	end

	if firstError ~= nil then
		error(firstError, 0)
	end
end

function Signal:IsA(className: string): boolean
	return className == "RBXScriptSignal"
end

-- ---------------------------------------------------------------------------
-- Engine instance/service proxies
-- ---------------------------------------------------------------------------

local ProxyMT: any = {}
local EventNames: any = {
	Changed = true,
	ChildAdded = true,
	ChildRemoved = true,
	DescendantAdded = true,
	DescendantRemoving = true,
	AncestryChanged = true,
	Destroying = true,
	AttributeChanged = true,
	Activated = true,
	InputBegan = true,
	InputEnded = true,
	InputChanged = true,
	MouseButton1Down = true,
	MouseButton1Up = true,
	MouseButton1Click = true,
	MouseButton2Down = true,
	MouseButton2Up = true,
	MouseButton2Click = true,
	MouseEnter = true,
	MouseLeave = true,
	MouseWheelForward = true,
	MouseWheelBackward = true,
	SelectionGained = true,
	SelectionLost = true,
	TouchTap = true,
	TouchLongPress = true,
	DragBegin = true,
	DragStopped = true,
	Focused = true,
	FocusLost = true,
	ReturnPressedFromOnScreenKeyboard = true,
	Heartbeat = true,
	Stepped = true,
	RenderStepped = true,
	PlayerAdded = true,
	PlayerRemoving = true,
	PlayLocalSound = true,
	HttpEnabledChanged = true,
	Played = true,
	Stopped = true,
	Paused = true,
	Resumed = true,
	Ended = true,
	OnServerEvent = true,
	OnClientEvent = true,
	Triggered = true,
	Completed = true,
	Cancelled = true,
	TextBoxFocused = true,
	TextBoxFocusReleased = true,
	LastInputTypeChanged = true,
}
local stateByProxy: any = setmetatable({}, { __mode = "k" })
local proxyByReal: any = setmetatable({}, { __mode = "k" })
local baseMethods: any = {}

local wrapInstance: any
local getState: any
local mapValue: any
local getEventSignal: any
local getPropSignal: any
local fireEvent: any
local firePropChanged: any
local destroyProxy: any
local augmentState: any

local httpFakes: any = {
	RequestAsync = nil,
	CreateWebStreamClient = nil,
}

local env: any = {}

getState = function(proxy: any): any
	local state = stateByProxy[proxy]
	if state == nil then
		error("expected a mock Roblox Instance", 2)
	end
	return state
end

local function realOf(value: any): any
	if value == nil then
		return nil
	end
	local state = stateByProxy[value]
	if state ~= nil then
		return state.real
	end
	return value
end

local function isSignal(value: any): boolean
	return typeof(value) == "RBXScriptSignal"
end

mapValue = function(value: any): any
	if value == nil then
		return nil
	end
	if typeof(value) == "Instance" then
		return wrapInstance(value)
	end
	if type(value) == "table" then
		local arrayLen = #value
		local count = 0
		local arrayOnly = true
		for key in pairs(value) do
			count += 1
			if type(key) ~= "number" or key < 1 or key > arrayLen or key % 1 ~= 0 then
				arrayOnly = false
			end
		end
		if arrayOnly and count == arrayLen then
			local result = {}
			for i = 1, arrayLen do
				result[i] = mapValue(value[i])
			end
			return result
		end
		local result = {}
		for key, item in pairs(value) do
			result[key] = mapValue(item)
		end
		return result
	end
	return value
end

getEventSignal = function(state: any, key: string): any
	local existing = state.signals[key]
	if existing ~= nil then
		return existing
	end
	local signal = Signal.new(state.className .. "." .. key)
	state.signals[key] = signal
	return signal
end

getPropSignal = function(state: any, key: string): any
	local existing = state.propSignals[key]
	if existing ~= nil then
		return existing
	end
	local signal = Signal.new(state.className .. ":GetPropertyChangedSignal(" .. tostring(key) .. ")")
	state.propSignals[key] = signal
	return signal
end

fireEvent = function(state: any, key: string, ...)
	local signal = state.signals[key]
	if signal ~= nil then
		signal:Fire(...)
	end
end

firePropChanged = function(state: any, key: string, newValue: any)
	local propSignal = state.propSignals[key]
	if propSignal ~= nil then
		propSignal:Fire(newValue)
	end
	local changed = state.signals["Changed"]
	if changed ~= nil then
		changed:Fire(key)
	end
end

local function getAttrSignal(state: any, name: string): any
	local existing = state.attrSignals[name]
	if existing ~= nil then
		return existing
	end
	local signal = Signal.new(state.className .. ".AttributeChanged(" .. tostring(name) .. ")")
	state.attrSignals[name] = signal
	return signal
end

local function ancestors(proxy: any): { any }
	local result = {}
	local current = proxy
	while current ~= nil do
		local state = stateByProxy[current]
		if state == nil then
			break
		end
		if state.parentOverrideSet then
			if state.parentOverride == nil then
				break
			end
			table.insert(result, state.parentOverride)
			current = state.parentOverride
			continue
		end
		local rawParent = state.real.Parent
		if rawParent == nil then
			break
		end
		local parentProxy = wrapInstance(rawParent)
		table.insert(result, parentProxy)
		current = parentProxy
	end
	return result
end

local function subtreeProxies(proxy: any): { any }
	local result = {}
	local state = stateByProxy[proxy]
	if state == nil then
		return result
	end
	local ok, rawChildren = pcall(function()
		return state.real:GetChildren()
	end)
	if ok then
		for _, rawChild in ipairs(rawChildren) do
			local childProxy = wrapInstance(rawChild)
			table.insert(result, childProxy)
			local nested = subtreeProxies(childProxy)
			for _, item in ipairs(nested) do
				table.insert(result, item)
			end
		end
	end
	return result
end

local function setParent(proxy: any, value: any)
	local state = getState(proxy)
	if state.destroyed then
		error("The Parent property of " .. tostring(state.real.Name) .. " is locked", 2)
	end
	local newRaw
	local newProxy
	if value == nil then
		newRaw = nil
		newProxy = nil
	else
		local valueState = stateByProxy[value]
		if valueState ~= nil then
			newRaw = valueState.real
			newProxy = value
		elseif typeof(value) == "Instance" then
			newRaw = value
			newProxy = wrapInstance(value)
		else
			error("Parent must be an Instance or nil", 2)
		end
	end
	local oldRaw = state.real.Parent
	local oldProxy = if oldRaw ~= nil then wrapInstance(oldRaw) else nil
	if oldRaw == newRaw then
		return
	end

	state.real.Parent = newRaw

	local descendants = subtreeProxies(proxy)
	if oldProxy ~= nil then
		local oldState = stateByProxy[oldProxy]
		if oldState ~= nil then
			fireEvent(oldState, "ChildRemoved", proxy)
		end
		for _, anc in ipairs(ancestors(oldProxy)) do
			local ancState = stateByProxy[anc]
			if ancState ~= nil then
				fireEvent(ancState, "DescendantRemoving", proxy)
				for _, desc in ipairs(descendants) do
					fireEvent(ancState, "DescendantRemoving", desc)
				end
			end
		end
	end
	if newProxy ~= nil then
		local newState = stateByProxy[newProxy]
		if newState ~= nil then
			fireEvent(newState, "ChildAdded", proxy)
		end
		for _, anc in ipairs(ancestors(newProxy)) do
			local ancState = stateByProxy[anc]
			if ancState ~= nil then
				fireEvent(ancState, "DescendantAdded", proxy)
				for _, desc in ipairs(descendants) do
					fireEvent(ancState, "DescendantAdded", desc)
				end
			end
		end
	end
	firePropChanged(state, "Parent", newProxy)
	fireEvent(state, "AncestryChanged", proxy, newProxy)
end

destroyProxy = function(proxy: any)
	local state = getState(proxy)
	if state.destroyed then
		return
	end
	fireEvent(state, "Destroying")
	local rawChildren = state.real:GetChildren()
	for _, rawChild in ipairs(rawChildren) do
		destroyProxy(wrapInstance(rawChild))
	end
	local oldRaw = state.real.Parent
	if oldRaw ~= nil then
		local oldProxy = wrapInstance(oldRaw)
		state.real.Parent = nil
		local oldState = stateByProxy[oldProxy]
		if oldState ~= nil then
			fireEvent(oldState, "ChildRemoved", proxy)
		end
		for _, anc in ipairs(ancestors(oldProxy)) do
			local ancState = stateByProxy[anc]
			if ancState ~= nil then
				fireEvent(ancState, "DescendantRemoving", proxy)
			end
		end
		firePropChanged(state, "Parent", nil)
		fireEvent(state, "AncestryChanged", proxy, nil)
	end
	pcall(function()
		state.real:Destroy()
	end)
	state.destroyed = true
end

-- ---------------------------------------------------------------------------
-- Mock helpers support
-- ---------------------------------------------------------------------------

local guidCounter = 1

local function jsonEscape(text: string): string
	local out = string.gsub(text, '[%z\1-\31\\"]', function(ch: string): string
		if ch == '"' then
			return '\\"'
		elseif ch == "\\" then
			return "\\\\"
		elseif ch == "\n" then
			return "\\n"
		elseif ch == "\r" then
			return "\\r"
		elseif ch == "\t" then
			return "\\t"
		elseif ch == "\b" then
			return "\\b"
		elseif ch == "\f" then
			return "\\f"
		end
		return string.format("\\u%04x", string.byte(ch))
	end)
	return '"' .. out .. '"'
end

local function isJsonArray(value: any): boolean
	if value.__jsontype == "object" then
		return false
	end
	if value.__jsontype == "array" then
		return true
	end
	local count = 0
	local maxIndex = 0
	for key in pairs(value) do
		if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
			return false
		end
		count += 1
		if key > maxIndex then
			maxIndex = key
		end
	end
	if count == 0 then
		return true
	end
	return maxIndex == count
end

local function encodeJsonValue(value: any): string
	local valueType = type(value)
	if value == nil then
		return "null"
	elseif valueType == "boolean" then
		return if value then "true" else "false"
	elseif valueType == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			error("HttpService:JSONEncode cannot encode NaN or infinity", 2)
		end
		return tostring(value)
	elseif valueType == "string" then
		return jsonEscape(value)
	elseif valueType == "table" then
		if isJsonArray(value) then
			local parts = {}
			for _, item in ipairs(value) do
				table.insert(parts, encodeJsonValue(item))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for key in pairs(value) do
			if key ~= "__jsontype" then
				table.insert(keys, key)
			end
		end
		table.sort(keys, function(a: any, b: any): boolean
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, key in ipairs(keys) do
			local item = value[key]
			if item ~= nil then
				table.insert(parts, jsonEscape(tostring(key)) .. ":" .. encodeJsonValue(item))
			end
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("HttpService:JSONEncode cannot encode " .. valueType, 2)
end

local function fakeInputObject(userInputType: any?): any
	local keyCode = Enum.KeyCode.Return
	local ok, returnKey = pcall(function()
		return Enum.KeyCode.Return
	end)
	if not ok or returnKey == nil then
		keyCode = Enum.KeyCode.A
	end
	return {
		UserInputType = userInputType or Enum.UserInputType.MouseButton1,
		KeyCode = keyCode,
		Position = Vector3.new(0, 0, 0),
		Delta = Vector3.new(0, 0, 0),
	}
end

local Tween: any = {}
Tween.__index = Tween

local function getTweenSignal(tween: any, key: string): any
	local existing = tween._tweenSignals[key]
	if existing ~= nil then
		return existing
	end
	local signal = Signal.new("Tween." .. key)
	tween._tweenSignals[key] = signal
	return signal
end

local function fireTweenSignal(tween: any, key: string, ...)
	local signal = tween._tweenSignals[key]
	if signal ~= nil then
		signal:Fire(...)
	end
end

function Tween:Play()
	if self._cancelled then
		return
	end
	for property, value in pairs(self._goals) do
		self._instance[property] = value
	end
	self.PlaybackState = Enum.PlaybackState.Completed
	fireTweenSignal(self, "Completed", Enum.PlaybackState.Completed)
end

function Tween:Pause()
	if self._cancelled then
		return
	end
	self.PlaybackState = Enum.PlaybackState.Paused
end

function Tween:Cancel()
	if self._cancelled then
		return
	end
	self._cancelled = true
	self.PlaybackState = Enum.PlaybackState.Cancelled
	fireTweenSignal(self, "Cancelled", Enum.PlaybackState.Cancelled)
end

local tweenMethods = {
	Play = Tween.Play,
	Pause = Tween.Pause,
	Cancel = Tween.Cancel,
}

local function createTween(instance: any, info: any, goals: any): any
	getState(instance)
	local tween: any = {
		Instance = instance,
		TweenInfo = info,
		_goals = goals or {},
		_instance = instance,
		_tweenSignals = {},
		_cancelled = false,
		PlaybackState = Enum.PlaybackState.Begin,
	}
	setmetatable(tween, {
		__index = function(self: any, key: any): any
			if key == "Completed" or key == "Cancelled" then
				return getTweenSignal(self, key)
			end
			local method = tweenMethods[key]
			if method ~= nil then
				return method
			end
			return nil
		end,
		__tostring = function(): string
			return "Tween"
		end,
	})
	return tween
end

-- ---------------------------------------------------------------------------
-- Class-specific methods/properties
-- ---------------------------------------------------------------------------

augmentState = function(state: any)
	local className = state.className
	state.isGuiObject = state.real:IsA("GuiObject")
	state.isLayerCollector = state.real:IsA("LayerCollector")
	state.isText = className == "TextLabel" or className == "TextButton" or className == "TextBox"
	state.isTextBox = className == "TextBox"
	state.classMethods = {}
	state.customKeys = {}
	state.customProps = {}
	state.methodOverrides = {}
	state.signals = state.signals or {}
	state.propSignals = state.propSignals or {}
	state.attrSignals = state.attrSignals or {}
	state.destroyed = state.destroyed or false

	if className == "UserInputService" then
		state.customKeys.TouchEnabled = true
		state.customProps.TouchEnabled = false
		state.customKeys.GamepadEnabled = true
		state.customProps.GamepadEnabled = false
		state.customKeys.KeyboardEnabled = true
		state.customProps.KeyboardEnabled = true
		state.customKeys.MouseEnabled = true
		state.customProps.MouseEnabled = true
		state.classMethods.IsKeyDown = function(_self: any, _keyCode: any): boolean
			return false
		end
		state.classMethods.GetFocusedTextBox = function(_self: any): any
			return nil
		end
	elseif className == "GuiService" then
		state.customKeys.SelectedObject = true
		state.customProps.SelectedObject = nil
		state.customKeys.ReducedMotionEnabled = true
		state.customProps.ReducedMotionEnabled = false
		state.classMethods.GetGuiInset = function(_self: any): any
			return Vector2.new(0, 0), Vector2.new(0, 0)
		end
		state.classMethods.Select = function(_self: any, object: any)
			state.customProps.SelectedObject = object
			firePropChanged(state, "SelectedObject", object)
		end
	elseif className == "RunService" then
		state.customKeys.IsStudio = true
		state.customProps.IsStudio = false
		state.customKeys.IsServer = true
		state.customProps.IsServer = false
		state.customKeys.IsClient = true
		state.customProps.IsClient = true
		state.customKeys.IsRunning = true
		state.customProps.IsRunning = true
		state.classMethods.BindToRenderStep = function(
			_self: any,
			_name: string,
			_priority: number,
			_fn: any
		)
		end
		state.classMethods.UnbindFromRenderStep = function(_self: any, _name: string) end
	elseif className == "Players" then
		state.classMethods.GetPlayers = function(_self: any): { any }
			if state.localPlayer ~= nil then
				return { state.localPlayer }
			end
			return {}
		end
		state.classMethods.GetPlayerFromCharacter = function(_self: any, character: any): any
			if character == nil or state.localPlayer == nil then
				return nil
			end
			if state.localPlayer.Character == character then
				return state.localPlayer
			end
			return nil
		end
	elseif className == "HttpService" then
		state.classMethods.JSONEncode = function(_self: any, value: any): string
			return encodeJsonValue(value)
		end
		state.classMethods.JSONDecode = function(_self: any, value: string): any
			local ok, result = pcall(function()
				return state.real:JSONDecode(value)
			end)
			if not ok then
				error("HttpService:JSONDecode failed: " .. tostring(result), 2)
			end
			return result
		end
		state.classMethods.GenerateGUID = function(_self: any, wrapInBraces: boolean?): string
			local shouldWrap = wrapInBraces ~= false
			local ok, result = pcall(function()
				return state.real:GenerateGUID(shouldWrap)
			end)
			if ok and type(result) == "string" then
				return result
			end
			local id = string.format("00000000-0000-4000-8000-%012x", guidCounter)
			guidCounter += 1
			return if shouldWrap then "{" .. id .. "}" else id
		end
		state.classMethods.RequestAsync = function(_self: any, options: any): any
			if type(httpFakes.RequestAsync) == "function" then
				return callWithOptionalSelf(httpFakes.RequestAsync, _self, options)
			end
			return {
				Success = false,
				StatusCode = 0,
				StatusMessage = "HttpService mock: inject RequestAsync",
				Headers = {},
				Body = "",
			}
		end
		state.classMethods.CreateWebStreamClient = function(_self: any, options: any): any
			if type(httpFakes.CreateWebStreamClient) == "function" then
				return callWithOptionalSelf(httpFakes.CreateWebStreamClient, _self, options)
			end
			local client: any = {
				Options = options,
				Closed = false,
				_hasClosed = false,
			}
			local function request(method: string, url: string, body: any?, headers: any?): any
				local requestOptions = {
					Url = url,
					Method = method,
					Body = body,
					Headers = headers or {},
				}
				if type(httpFakes.RequestAsync) == "function" then
					return callWithOptionalSelf(httpFakes.RequestAsync, _self, requestOptions)
				end
				return {
					Success = false,
					StatusCode = 0,
					StatusMessage = "HttpService mock: inject CreateWebStreamClient or RequestAsync",
					Headers = {},
					Body = "",
				}
			end
			function client:Request(method: string, url: string, body: any?, headers: any?): any
				return request(method, url, body, headers)
			end
			function client:Get(url: string, headers: any?): any
				return request("GET", url, nil, headers)
			end
			function client:Post(url: string, body: any?, headers: any?): any
				return request("POST", url, body, headers)
			end
			function client:Close()
				client.Closed = true
				client._hasClosed = true
			end
			return client
		end
	elseif className == "TweenService" then
		state.classMethods.Create = function(_self: any, instance: any, info: any, goals: any): any
			return createTween(instance, info, goals)
		end
		state.classMethods.GetValue = function(
			_self: any,
			alpha: number,
			_style: any,
			_direction: any
		): number
			return alpha
		end
	elseif className == "RemoteEvent" then
		state.classMethods.FireServer = function(_self: any, ...)
			local localPlayer = env.Players and env.Players.LocalPlayer
			getEventSignal(state, "OnServerEvent"):Fire(localPlayer, ...)
		end
		state.classMethods.FireClient = function(_self: any, player: any, ...)
			local localPlayer = env.Players and env.Players.LocalPlayer
			if player == nil or player == localPlayer then
				getEventSignal(state, "OnClientEvent"):Fire(...)
			end
		end
		state.classMethods.FireAllClients = function(_self: any, ...)
			getEventSignal(state, "OnClientEvent"):Fire(...)
		end
	elseif className == "Sound" then
		state.customKeys.Playing = true
		state.customProps.Playing = false
		state.classMethods.Play = function(self: any)
			state.customProps.Playing = true
			firePropChanged(state, "Playing", true)
			fireEvent(state, "Played", self)
		end
		state.classMethods.Stop = function(self: any)
			state.customProps.Playing = false
			firePropChanged(state, "Playing", false)
			fireEvent(state, "Stopped", self)
		end
		state.classMethods.Pause = function(self: any)
			state.customProps.Playing = false
			fireEvent(state, "Paused", self)
		end
		state.classMethods.Resume = function(self: any)
			state.customProps.Playing = true
			fireEvent(state, "Resumed", self)
		end
	elseif className == "SoundService" then
		state.classMethods.PlayLocalSound = function(_self: any, sound: any)
			local soundState = stateByProxy[sound]
			if soundState ~= nil then
				soundState.customProps.Playing = true
				firePropChanged(soundState, "Playing", true)
				fireEvent(soundState, "Played", sound)
			end
		end
	end
end

-- ---------------------------------------------------------------------------
-- Proxy base methods
-- ---------------------------------------------------------------------------

baseMethods.GetPropertyChangedSignal = function(self: any, propertyName: string): any
	local state = getState(self)
	return getPropSignal(state, tostring(propertyName))
end

baseMethods.GetAttributeChangedSignal = function(self: any, attributeName: string): any
	local state = getState(self)
	return getAttrSignal(state, tostring(attributeName))
end

baseMethods.SetAttribute = function(self: any, name: string, value: any)
	local state = getState(self)
	local old = state.real:GetAttribute(name)
	state.real:SetAttribute(name, realOf(value))
	local new = state.real:GetAttribute(name)
	if old ~= new or (old == nil) ~= (new == nil) then
		local signal = getAttrSignal(state, name)
		signal:Fire()
		fireEvent(state, "AttributeChanged", name)
	end
end

baseMethods.GetAttribute = function(self: any, name: string): any
	local state = getState(self)
	return mapValue(state.real:GetAttribute(name))
end

baseMethods.GetAttributes = function(self: any): any
	local state = getState(self)
	return mapValue(state.real:GetAttributes())
end

baseMethods.Destroy = function(self: any)
	destroyProxy(self)
end

baseMethods.ClearAllChildren = function(self: any)
	local state = getState(self)
	local rawChildren = state.real:GetChildren()
	local children = {}
	for _, rawChild in ipairs(rawChildren) do
		table.insert(children, wrapInstance(rawChild))
	end
	for _, child in ipairs(children) do
		destroyProxy(child)
	end
end

baseMethods.WaitForChild = function(self: any, name: string, timeout: number?): any
	local existing = self:FindFirstChild(name)
	if existing ~= nil then
		return existing
	end
	local deadline = os.clock() + (tonumber(timeout) or 0.25)
	while os.clock() < deadline do
		engineTask.wait(0.01)
		existing = self:FindFirstChild(name)
		if existing ~= nil then
			return existing
		end
	end
	return nil
end

baseMethods.IsA = function(self: any, className: string): boolean
	local state = getState(self)
	if
		state.classNameOverride ~= nil and (className == state.classNameOverride or className == "Instance")
	then
		return true
	end
	return state.real:IsA(className)
end

-- ---------------------------------------------------------------------------
-- Proxy metamethods
-- ---------------------------------------------------------------------------

local function resolveMethod(state: any, key: string): any
	local override = rawget(state.methodOverrides, key)
	if override ~= nil then
		return override
	end
	local classMethod = state.classMethods[key]
	if classMethod ~= nil then
		return classMethod
	end
	return baseMethods[key]
end

local function wrapCustomMethod(proxy: any, state: any, key: string, method: any): any
	local classMethod = state.classMethods[key]
	local isOverride = rawget(state.methodOverrides, key) ~= nil
	if classMethod ~= nil or isOverride then
		return function(selfArg: any, ...)
			if isOverride then
				if selfArg == proxy or stateByProxy[selfArg] ~= nil then
					return callWithOptionalSelf(method, proxy, ...)
				end
				return callWithOptionalSelf(method, proxy, selfArg, ...)
			end
			local actualSelf = if selfArg == nil then proxy else selfArg
			if actualSelf ~= proxy and stateByProxy[actualSelf] ~= nil then
				return method(actualSelf, ...)
			end
			return method(proxy, ...)
		end
	end
	return function(...)
		local first = select(1, ...)
		if first == proxy or stateByProxy[first] ~= nil then
			return method(proxy, select(2, ...))
		end
		return method(proxy, ...)
	end
end

local function callRealMethod(proxy: any, state: any, key: string, ...): any
	local rawMethod = state.real[key]
	if type(rawMethod) ~= "function" then
		error(key .. " is not a valid member of " .. state.className, 2)
	end
	local args = pack(...)
	for i = 1, args.n do
		args[i] = realOf(args[i])
	end
	local result = rawMethod(state.real, table.unpack(args, 1, args.n))
	return mapValue(result)
end

ProxyMT.__index = function(proxy: any, key: any): any
	local state = stateByProxy[proxy]
	if state == nil then
		error("invalid mock instance", 2)
	end
	if type(key) ~= "string" then
		error("invalid member key", 2)
	end

	if key == "ClassName" then
		return state.className
	end
	if key == "Parent" then
		if state.parentOverrideSet then
			return state.parentOverride
		end
		local rawParent = state.real.Parent
		if rawParent == nil then
			return nil
		end
		return wrapInstance(rawParent)
	end
	if key == "LocalPlayer" and state.className == "Players" then
		return state.localPlayer
	end
	if key == "PlayerGui" and state.className == "Player" then
		return state.playerGui
	end

	if state.customKeys[key] then
		return state.customProps[key]
	end

	local method = resolveMethod(state, key)
	if method ~= nil then
		return wrapCustomMethod(proxy, state, key, method)
	end

	local ok, value = pcall(function()
		return state.real[key]
	end)
	if not ok then
		if EventNames[key] then
			return getEventSignal(state, key)
		end
		error(value, 2)
	end
	if isSignal(value) then
		return getEventSignal(state, key)
	end
	if type(value) == "function" then
		return function(_self: any, ...)
			return callRealMethod(proxy, state, key, ...)
		end
	end
	return mapValue(value)
end

ProxyMT.__newindex = function(proxy: any, key: any, value: any)
	local state = stateByProxy[proxy]
	if state == nil then
		error("invalid mock instance", 2)
	end
	if type(key) ~= "string" then
		error("invalid member key", 2)
	end
	if state.destroyed then
		error("The Parent property of " .. tostring(state.real.Name) .. " is locked", 2)
	end

	if key == "Parent" then
		setParent(proxy, value)
		return
	end

	local method = resolveMethod(state, key)
	local realOk, realExisting = pcall(function()
		return state.real[key]
	end)
	if method ~= nil or (realOk and type(realExisting) == "function") then
		if value == nil then
			state.methodOverrides[key] = nil
		else
			state.methodOverrides[key] = value
		end
		return
	end

	if state.customKeys[key] then
		local oldValue = state.customProps[key]
		state.customProps[key] = value
		if oldValue ~= value then
			firePropChanged(state, key, value)
		end
		return
	end

	local oldOk, oldRaw = pcall(function()
		return state.real[key]
	end)
	local mappedValue = realOf(value)
	state.real[key] = mappedValue
	local newOk, newRaw = pcall(function()
		return state.real[key]
	end)
	if oldOk and newOk and oldRaw ~= newRaw then
		firePropChanged(state, key, mapValue(newRaw))
	end
end

ProxyMT.__tostring = function(proxy: any): string
	local state = stateByProxy[proxy]
	if state == nil then
		return "MockInstance"
	end
	local ok, name = pcall(function()
		return state.real.Name
	end)
	if ok and name ~= nil then
		return tostring(name)
	end
	return state.className
end

wrapInstance = function(raw: any, classNameOverride: string?): any
	if raw == nil then
		return nil
	end
	local existing = proxyByReal[raw]
	if existing ~= nil then
		return existing
	end
	local className = raw.ClassName
	local proxy = setmetatable({}, ProxyMT)
	local state: any = {
		real = raw,
		proxy = proxy,
		className = classNameOverride or className,
		classNameOverride = classNameOverride,
		signals = {},
		propSignals = {},
		attrSignals = {},
		customKeys = {},
		customProps = {},
		classMethods = {},
		methodOverrides = {},
		destroyed = false,
		parentOverrideSet = false,
		parentOverride = nil,
	}
	stateByProxy[proxy] = state
	proxyByReal[raw] = proxy
	augmentState(state)
	return proxy
end

-- ---------------------------------------------------------------------------
-- Instance constructor
-- ---------------------------------------------------------------------------

local InstanceEnv: any = {}
function InstanceEnv.new(className: string, parent: any?): any
	local override = nil
	local raw
	if className == "PlayerGui" or className == "Player" then
		-- PlayerGui/Player are NotCreatable. Use a real Folder container with an
		-- overridden ClassName so the mock env's Player/PlayerGui shape works.
		raw = rawInstance.new("Folder")
		raw.Name = className
		override = className
	else
		raw = rawInstance.new(className)
	end
	local proxy = wrapInstance(raw, override)
	if parent ~= nil then
		proxy.Parent = parent
	end
	return proxy
end

-- ---------------------------------------------------------------------------
-- Mock helpers
-- ---------------------------------------------------------------------------

local Mock: any = {}

function Mock.click(button: any)
	local state = getState(button)
	fireEvent(state, "Activated", fakeInputObject())
	fireEvent(state, "MouseButton1Click")
end

function Mock.type(textbox: any, text: string, enterPressed: boolean?)
	local state = getState(textbox)
	textbox.Text = text
	fireEvent(state, "FocusLost", enterPressed == true, fakeInputObject(Enum.UserInputType.Keyboard))
end

function Mock.fire(target: any, eventName: string, ...)
	local targetState = stateByProxy[target]
	if targetState ~= nil then
		getEventSignal(targetState, eventName):Fire(...)
		return
	end
	if type(target) == "table" and rawget(target, "_handlers") ~= nil and target.Connect ~= nil then
		target:Fire(...)
		return
	end
	if type(target) == "table" then
		local ok, signal = pcall(function()
			return target[eventName]
		end)
		if ok and signal ~= nil and type(signal) == "table" and signal.Fire ~= nil then
			signal:Fire(...)
			return
		end
	end
	error("Mock.fire expects a mock Instance, Signal or table with a signal", 2)
end

function Mock.step(dt: number?)
	local delta = dt or (1 / 60)
	local runState = stateByProxy[env.RunService]
	if runState ~= nil then
		getEventSignal(runState, "RenderStepped"):Fire(delta)
		getEventSignal(runState, "Stepped"):Fire(delta, delta)
		getEventSignal(runState, "Heartbeat"):Fire(delta)
	end
end

function Mock.layout(rootGui: any, viewportSize: any, extraW: number?, extraH: number?)
	-- Let the engine compute real layout for a frame.
	engineTask.wait()
	return rootGui
end

local function formatNumber(value: number): string
	if math.abs(value - math.floor(value + 0.5)) < 0.0001 then
		return tostring(math.floor(value + 0.5))
	end
	return string.format("%.2f", value)
end

local function safeProp(proxy: any, key: string, default: any): any
	local ok, value = pcall(function()
		return proxy[key]
	end)
	if not ok or value == nil then
		return default
	end
	return value
end

local function dumpNode(proxy: any, indent: string, lines: { string })
	local state = stateByProxy[proxy]
	if state == nil then
		return
	end
	local parts: { string } = { indent .. state.className }
	local okName, name = pcall(function()
		return state.real.Name
	end)
	if okName and name ~= nil then
		table.insert(parts, string.format("%q", tostring(name)))
	end
	if state.isGuiObject or state.isLayerCollector then
		local pos = safeProp(proxy, "Position", UDim2.new(0, 0, 0, 0))
		table.insert(parts, "Position=" .. tostring(pos))
		local size = safeProp(proxy, "Size", UDim2.new(0, 0, 0, 0))
		table.insert(parts, "Size=" .. tostring(size))
	end
	local absPos = safeProp(proxy, "AbsolutePosition", Vector2.new(0, 0))
	local absSize = safeProp(proxy, "AbsoluteSize", Vector2.new(0, 0))
	table.insert(
		parts,
		string.format("AbsolutePosition=(%s, %s)", formatNumber(absPos.X), formatNumber(absPos.Y))
	)
	table.insert(
		parts,
		string.format("AbsoluteSize=(%s, %s)", formatNumber(absSize.X), formatNumber(absSize.Y))
	)
	table.insert(lines, table.concat(parts, " "))
	local okChildren, children = pcall(function()
		return proxy:GetChildren()
	end)
	if okChildren then
		for _, child in ipairs(children) do
			if stateByProxy[child] ~= nil then
				dumpNode(child, indent .. "  ", lines)
			end
		end
	end
end

function Mock.dump(instance: any): string
	local lines: { string } = {}
	dumpNode(instance, "", lines)
	return table.concat(lines, "\n")
end

local function resetMock()
	local userInputService = env.UserInputService
	if userInputService ~= nil then
		local state = stateByProxy[userInputService]
		if state ~= nil then
			state.customProps.TouchEnabled = false
			state.customProps.GamepadEnabled = false
			state.customProps.KeyboardEnabled = true
			state.customProps.MouseEnabled = true
		end
	end
	local runService = env.RunService
	if runService ~= nil then
		local state = stateByProxy[runService]
		if state ~= nil then
			state.customProps.IsStudio = false
			state.customProps.IsServer = false
			state.customProps.IsClient = true
			state.customProps.IsRunning = true
		end
	end
	local guiService = env.GuiService
	if guiService ~= nil then
		local state = stateByProxy[guiService]
		if state ~= nil then
			state.customProps.SelectedObject = nil
			state.customProps.ReducedMotionEnabled = false
		end
	end
	httpFakes.RequestAsync = nil
	httpFakes.CreateWebStreamClient = nil
end

function Mock.injectHttp(fakes: any)
	if type(fakes) ~= "table" then
		error("Mock.injectHttp expects a table", 2)
	end
	if fakes.RequestAsync ~= nil then
		httpFakes.RequestAsync = fakes.RequestAsync
	end
	if fakes.CreateWebStreamClient ~= nil then
		httpFakes.CreateWebStreamClient = fakes.CreateWebStreamClient
	end
end

Mock.http = httpFakes
Mock.reset = resetMock

-- ---------------------------------------------------------------------------
-- Environment shape (matches tests/mock/roblox.luau)
-- ---------------------------------------------------------------------------

env.Instance = InstanceEnv
env.UDim = UDim
env.UDim2 = UDim2
env.Vector2 = Vector2
env.Vector3 = Vector3
env.Color3 = Color3
env.ColorSequence = ColorSequence
env.ColorSequenceKeypoint = ColorSequenceKeypoint
env.NumberSequence = NumberSequence
env.NumberSequenceKeypoint = NumberSequenceKeypoint
env.Rect = Rect
env.Font = Font
env.Enum = Enum
env.TweenInfo = TweenInfo
env.CFrame = CFrame
env.NumberRange = NumberRange
env.BrickColor = BrickColor
env.Signal = Signal
env.task = {
	spawn = function(fn, ...)
		return engineTask.spawn(fn, ...)
	end,
	defer = function(fn, ...)
		return engineTask.defer(fn, ...)
	end,
	delay = function(seconds, fn, ...)
		return engineTask.delay(seconds, fn, ...)
	end,
	wait = function(seconds)
		return engineTask.wait(seconds)
	end,
	cancel = function(thread)
		return engineTask.cancel(thread)
	end,
}
env.wait = function(seconds)
	return engineTask.wait(seconds)
end
env.spawn = function(fn, ...)
	return engineTask.spawn(fn, ...)
end
env.delay = function(seconds, fn, ...)
	return engineTask.delay(seconds, fn, ...)
end
env.Mock = Mock

local gameProxy = wrapInstance(engineGame)
env.game = gameProxy

local serviceNames = {
	"Workspace",
	"Players",
	"ReplicatedStorage",
	"ReplicatedFirst",
	"ServerScriptService",
	"ServerStorage",
	"StarterGui",
	"StarterPlayer",
	"StarterPack",
	"Lighting",
	"Teams",
	"SoundService",
	"TextService",
	"TweenService",
	"UserInputService",
	"GuiService",
	"RunService",
	"HttpService",
	"CollectionService",
	"ContextActionService",
	"MarketplaceService",
	"TeleportService",
	"Debris",
	"PhysicsService",
	"InsertService",
	"DataStoreService",
	"MemoryStoreService",
	"MessagingService",
	"TextChatService",
	"PathfindingService",
	"VirtualInputManager",
	"HapticService",
}

for _, serviceName in ipairs(serviceNames) do
	local ok, service = pcall(function()
		return engineGame:GetService(serviceName)
	end)
	if ok and service ~= nil then
		env[serviceName] = wrapInstance(service)
	end
end

if env.Workspace ~= nil then
	env.workspace = env.Workspace
else
	local ok, workspaceService = pcall(function()
		return engineGame:GetService("Workspace")
	end)
	if ok and workspaceService ~= nil then
		env.Workspace = wrapInstance(workspaceService)
		env.workspace = env.Workspace
	end
end

-- Mock env's Players.LocalPlayer + PlayerGui. The real server has no LocalPlayer;
-- keep a detached fake Player container with a real PlayerGui-named child so
-- hierarchy-based tests work without touching the real Players service.
do
	local playersProxy = env.Players
	if playersProxy ~= nil then
		local playersState = stateByProxy[playersProxy]
		local rawPlayer = rawInstance.new("Folder")
		rawPlayer.Name = "LocalPlayer"
		local localPlayer = wrapInstance(rawPlayer, "Player")
		local localPlayerState = stateByProxy[localPlayer]
		localPlayerState.parentOverrideSet = true
		localPlayerState.parentOverride = playersProxy

		local rawPlayerGui = rawInstance.new("Folder")
		rawPlayerGui.Name = "PlayerGui"
		rawPlayerGui.Parent = rawPlayer
		local playerGui = wrapInstance(rawPlayerGui, "PlayerGui")
		localPlayerState.playerGui = playerGui
		if playersState ~= nil then
			playersState.localPlayer = localPlayer
		end
	end
end

return env
