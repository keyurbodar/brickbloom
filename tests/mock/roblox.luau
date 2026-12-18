--!strict
-- Roblox engine stand-in for the OpenUI renderer tests.
--
-- Built on top of Lune's `@lune/roblox` library, which provides real Instance
-- userdata, property type checks, children/Parent, FindFirstChild, Clone,
-- attributes and the GUI/UI datatypes (UDim2, Color3, Enum, ...). Lune does not
-- expose events, service methods, TweenInfo or computed layout, so instances are
-- wrapped in transparent proxies that add signals, interceptions (property and
-- attribute changes, Parent) and the missing service/GUI API.

local roblox: any = (require :: any)("@lune/roblox")
local serde: any = (require :: any)("@lune/serde")
local tasklib: any = (require :: any)("@lune/task")

local rawInstance: any = roblox.Instance

-- ---------------------------------------------------------------------------
-- Datatypes
-- ---------------------------------------------------------------------------

local UDim = roblox.UDim
local UDim2 = roblox.UDim2
local Vector2 = roblox.Vector2
local Vector3 = roblox.Vector3
local Color3 = roblox.Color3
local ColorSequence = roblox.ColorSequence
local ColorSequenceKeypoint = roblox.ColorSequenceKeypoint
local NumberSequence = roblox.NumberSequence
local NumberSequenceKeypoint = roblox.NumberSequenceKeypoint
local Rect = roblox.Rect
local Font = roblox.Font
local Enum = roblox.Enum
local CFrame = roblox.CFrame
local NumberRange = roblox.NumberRange
local BrickColor = roblox.BrickColor
local TweenInfo = roblox.TweenInfo

if TweenInfo == nil then
	local TweenInfoImpl: any = {}
	TweenInfoImpl.__index = TweenInfoImpl

	function TweenInfoImpl.new(
		time: number?,
		easingStyle: any?,
		easingDirection: any?,
		repeatCount: number?,
		reverses: boolean?,
		delayTime: number?
	): any
		local self = setmetatable({}, TweenInfoImpl) :: any
		self.Time = time or 0
		self.EasingStyle = easingStyle or Enum.EasingStyle.Quad
		self.EasingDirection = easingDirection or Enum.EasingDirection.Out
		self.RepeatCount = repeatCount or 0
		self.Reverses = reverses or false
		self.DelayTime = delayTime or 0
		return self
	end

	function TweenInfoImpl.__tostring(self: any): string
		return string.format(
			"TweenInfo(Time=%s, EasingStyle=%s, EasingDirection=%s, RepeatCount=%s, Reverses=%s, DelayTime=%s)",
			tostring(self.Time),
			tostring(self.EasingStyle),
			tostring(self.EasingDirection),
			tostring(self.RepeatCount),
			tostring(self.Reverses),
			tostring(self.DelayTime)
		)
	end

	function TweenInfoImpl.__eq(a: any, b: any): boolean
		return a.Time == b.Time
			and a.EasingStyle == b.EasingStyle
			and a.EasingDirection == b.EasingDirection
			and a.RepeatCount == b.RepeatCount
			and a.Reverses == b.Reverses
			and a.DelayTime == b.DelayTime
	end

	TweenInfo = TweenInfoImpl
end

-- Task shim. @lune/task is available in the Lune test runtime.
local taskShim: any = {
	spawn = tasklib.spawn,
	defer = tasklib.defer,
	delay = tasklib.delay,
	wait = tasklib.wait,
	cancel = tasklib.cancel,
}

local env: any = {}
local HttpJsonEncode: any
local HttpJsonDecode: any
local createTween: any
local guidCounter = 1

-- ---------------------------------------------------------------------------
-- Signals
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
	local waiter: any = { thread = thread }
	table.insert(self._waiters, waiter)
	return coroutine.yield(...)
end

function Signal:Fire(...)
	local handlerSnapshot: { any } = {}
	for _, conn in ipairs(self._handlers) do
		table.insert(handlerSnapshot, conn)
	end
	local firstError: any = nil
	for _, conn in ipairs(handlerSnapshot) do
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
			local ok, err = coroutine.resume((waiter :: any).thread, ...)
			if not ok and firstError == nil then
				firstError = err
			end
		end
	end

	if firstError ~= nil then
		error(firstError, 0)
	end
end

-- Instance:Destroy disconnects every connection on the instance, as in the engine.
function Signal:DisconnectAll()
	for _, conn in ipairs(self._handlers) do
		conn.Connected = false
	end
	table.clear(self._handlers)
	self._waiters = {}
end

function Signal:IsA(className: string): boolean
	return className == "RBXScriptSignal"
end

-- ---------------------------------------------------------------------------
-- Proxy registry and class extensions
-- ---------------------------------------------------------------------------

local ProxyMT: any = {}
local stateByProxy: any = setmetatable({}, { __mode = "k" })
local proxyByReal: any = {}

local localPlayerProxy: any = nil
local playersProxy: any = nil
local httpFakes: any = {
	RequestAsync = nil,
	CreateWebStreamClient = nil,
}
local Mock: any = {}

local function getState(proxy: any): any
	local state = stateByProxy[proxy]
	if state == nil then
		error("expected a mock Roblox Instance", 2)
	end
	return state
end

local function isA(state: any, className: string): boolean
	local ok, res = pcall(function()
		return state.real:IsA(className)
	end)
	return ok and res == true
end

local GeneralEvents: any = {
	Changed = true,
	ChildAdded = true,
	ChildRemoved = true,
	DescendantAdded = true,
	DescendantRemoving = true,
	AncestryChanged = true,
	Destroying = true,
	AttributeChanged = true,
}

local GuiEvents: any = {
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
}

local TextBoxEvents: any = {
	Focused = true,
	FocusLost = true,
	ReturnPressedFromOnScreenKeyboard = true,
}

local ServiceEvents: any = {
	UserInputService = {
		InputBegan = true,
		InputEnded = true,
		InputChanged = true,
		TouchStarted = true,
		TouchEnded = true,
		TouchMoved = true,
		WindowFocused = true,
		WindowFocusReleased = true,
		GamepadConnected = true,
		GamepadDisconnected = true,
	},
	RunService = {
		Heartbeat = true,
		Stepped = true,
		RenderStepped = true,
	},
	Players = {
		PlayerAdded = true,
		PlayerRemoving = true,
	},
	SoundService = {
		PlayLocalSound = true,
	},
	HttpService = {
		HttpEnabledChanged = true,
	},
}

local SoundEvents: any = {
	Played = true,
	Stopped = true,
	Paused = true,
	Resumed = true,
	Ended = true,
}

local function isSignalKey(state: any, key: string): boolean
	if GeneralEvents[key] then
		return true
	end
	if state.isGuiObject and GuiEvents[key] then
		return true
	end
	if state.isTextBox and TextBoxEvents[key] then
		return true
	end
	if state.className == "RemoteEvent" and (key == "OnServerEvent" or key == "OnClientEvent") then
		return true
	end
	if state.className == "Sound" and SoundEvents[key] then
		return true
	end
	if state.className == "BindableEvent" and key == "Event" then
		return true
	end
	local serviceEvents = ServiceEvents[state.className]
	if serviceEvents and serviceEvents[key] then
		return true
	end
	if state.customSignals and state.customSignals[key] then
		return true
	end
	return false
end

local function getSignal(state: any, key: string): any
	local existing = state.signals[key]
	if existing ~= nil then
		return existing
	end
	local signal = Signal.new(state.className .. "." .. key)
	state.signals[key] = signal
	return signal
end

local function fireEvent(state: any, key: string, ...)
	local signal = state.signals[key]
	if signal ~= nil then
		signal:Fire(...)
	end
end

-- ---------------------------------------------------------------------------
-- Text measurement (deterministic; shared by TextService and layout)
-- ---------------------------------------------------------------------------

-- Optional width hook installed by tooling (snapshot previews). When nil, the
-- historical average-char-width formula is used so existing tests stay identical.
local textWidthHook: ((text: string, size: number, font: any) -> number)? = nil
-- Optional layout extensions used by tooling; defaults preserve historical test layout.
local layoutOptions: any = {
	flexItems = false,
	cacheSizes = false,
}
local sizeCache: { [any]: { [string]: any } } = {}

local function measureText(text: string, size: number, maxWidth: number?, font: any?): (any, number)
	local charWidth = size * 0.5
	local useHook = textWidthHook ~= nil
	local width = if useHook then 0 else #text * charWidth
	local function hookWidth(segment: string): number
		local ok, hooked = pcall(textWidthHook :: any, segment, size, font)
		if ok and type(hooked) == "number" and hooked >= 0 then
			return hooked
		end
		return #segment * charWidth
	end
	local spaceWidth = if useHook then hookWidth(" ") else charWidth
	local function wrappedLineCount(segment: string, segWidth: number): number
		if not useHook or maxWidth == nil or maxWidth <= 0 or segWidth <= maxWidth + 0.001 then
			local count = 1
			if maxWidth ~= nil and maxWidth > 0 and segWidth > maxWidth then
				count = math.ceil(segWidth / maxWidth)
			end
			return count
		end
		if segment == "" then
			return 1
		end
		local lineCount = 0
		local cursor = 0
		local hasToken = false
		for word in string.gmatch(segment, "%S+") do
			local wordWidth = hookWidth(word)
			if wordWidth > maxWidth then
				if hasToken then
					lineCount += 1
					cursor = 0
					hasToken = false
				end
				local fullLines = math.floor(wordWidth / maxWidth)
				local remainder = wordWidth - fullLines * maxWidth
				if fullLines > 0 then
					lineCount += fullLines
					if remainder > 0.001 then
						cursor = remainder
						hasToken = true
					end
				else
					cursor = wordWidth
					hasToken = true
				end
			elseif hasToken then
				if cursor + spaceWidth + wordWidth > maxWidth + 0.001 then
					lineCount += 1
					cursor = wordWidth
				else
					cursor += spaceWidth + wordWidth
				end
			else
				cursor = wordWidth
				hasToken = true
			end
		end
		if hasToken then
			lineCount += 1
		end
		if lineCount < 1 then
			lineCount = 1
		end
		return lineCount
	end
	local lines = 0
	local pos = 1
	while true do
		local nl = string.find(text, "\n", pos, true)
		local segment = if nl then string.sub(text, pos, nl - 1) else string.sub(text, pos)
		local segWidth = if useHook then hookWidth(segment) else #segment * charWidth
		if useHook and segWidth > width then
			width = segWidth
		end
		lines += wrappedLineCount(segment, segWidth)
		if nl == nil then
			break
		end
		pos = nl + 1
	end
	if lines < 1 then
		lines = 1
	end
	return Vector2.new(width, size * lines), lines
end

local function getTextSize(_self: any, text: string, size: number, font: any, maxWidth: number?): any
	local vector = measureText(tostring(text or ""), tonumber(size) or 0, tonumber(maxWidth), font)
	return vector
end

-- ---------------------------------------------------------------------------
-- Layout helpers
-- ---------------------------------------------------------------------------

local function safeProp(proxy: any, key: string, default: any): any
	local state = stateByProxy[proxy]
	if state == nil then
		return default
	end
	local ok, value = pcall(function()
		return proxy[key]
	end)
	if not ok or value == nil then
		return default
	end
	return value
end

local function findComponent(proxy: any, className: string): any
	local ok, children = pcall(function()
		return proxy:GetChildren()
	end)
	if not ok then
		return nil
	end
	for _, child in ipairs(children) do
		local childState = stateByProxy[child]
		if childState ~= nil and isA(childState, className) then
			return child
		end
	end
	return nil
end

local function getGuiChildren(proxy: any): { any }
	local result: { any } = {}
	local ok, children = pcall(function()
		return proxy:GetChildren()
	end)
	if not ok then
		return result
	end
	for _, child in ipairs(children) do
		local childState = stateByProxy[child]
		if childState ~= nil and childState.isGuiObject then
			table.insert(result, child)
		end
	end
	return result
end

local function getUIPadding(proxy: any): any
	local paddingProxy = findComponent(proxy, "UIPadding")
	if paddingProxy == nil then
		return {
			left = UDim.new(0, 0),
			right = UDim.new(0, 0),
			top = UDim.new(0, 0),
			bottom = UDim.new(0, 0),
		}
	end
	return {
		left = safeProp(paddingProxy, "PaddingLeft", UDim.new(0, 0)),
		right = safeProp(paddingProxy, "PaddingRight", UDim.new(0, 0)),
		top = safeProp(paddingProxy, "PaddingTop", UDim.new(0, 0)),
		bottom = safeProp(paddingProxy, "PaddingBottom", UDim.new(0, 0)),
	}
end

local function resolvePadding(padding: any, width: number, height: number, scale: number): any
	local function resolveUdim(udim: any, parentDim: number): number
		if udim == nil then
			return 0
		end
		return (udim.Scale or 0) * parentDim + (udim.Offset or 0) * scale
	end
	return {
		left = resolveUdim(padding.left, width),
		right = resolveUdim(padding.right, width),
		top = resolveUdim(padding.top, height),
		bottom = resolveUdim(padding.bottom, height),
	}
end

local function getUIScale(proxy: any): number
	local scaleProxy = findComponent(proxy, "UIScale")
	if scaleProxy == nil then
		return 1
	end
	local value = safeProp(scaleProxy, "Scale", 1)
	if type(value) ~= "number" then
		return 1
	end
	return value
end

local function getSizeConstraint(proxy: any): any
	local constraint = findComponent(proxy, "UISizeConstraint")
	if constraint == nil then
		return nil
	end
	local minSize = safeProp(constraint, "MinSize", Vector2.new(0, 0))
	local maxSize = safeProp(constraint, "MaxSize", Vector2.new(math.huge, math.huge))
	return { min = minSize, max = maxSize }
end

local function getAspectConstraint(proxy: any): any
	local constraint = findComponent(proxy, "UIAspectRatioConstraint")
	if constraint == nil then
		return nil
	end
	local ratio = safeProp(constraint, "AspectRatio", 1)
	if type(ratio) ~= "number" or ratio <= 0 then
		return nil
	end
	return {
		ratio = ratio,
		aspectType = safeProp(constraint, "AspectType", Enum.AspectType.FitWithinMaxSize),
		dominantAxis = safeProp(constraint, "DominantAxis", Enum.DominantAxis.Width),
	}
end

local function getLayoutComponent(proxy: any): (any, string?)
	local list = findComponent(proxy, "UIListLayout")
	if list ~= nil then
		return list, "list"
	end
	local grid = findComponent(proxy, "UIGridLayout")
	if grid ~= nil then
		return grid, "grid"
	end
	return nil, nil
end

local function getAutomaticAxes(proxy: any): (boolean, boolean)
	local auto = safeProp(proxy, "AutomaticSize", Enum.AutomaticSize.None)
	local name = if type(auto) == "userdata" and auto.Name then auto.Name else tostring(auto)
	return name == "X" or name == "XY", name == "Y" or name == "XY"
end

local function sortChildren(children: { any }, sortOrder: string): { any }
	local indexed: { any } = {}
	for i, child in ipairs(children) do
		table.insert(indexed, { child = child, index = i })
	end
	local function keyOrder(item: any): number
		local v = safeProp(item.child, "LayoutOrder", 0)
		return if type(v) == "number" then v else 0
	end
	local function keyName(item: any): string
		local v = safeProp(item.child, "Name", "")
		return tostring(v)
	end
	table.sort(indexed, function(a: any, b: any): boolean
		if sortOrder == "LayoutOrder" then
			local ka, kb = keyOrder(a), keyOrder(b)
			if ka ~= kb then
				return ka < kb
			end
		elseif sortOrder == "Name" then
			local ka, kb = keyName(a), keyName(b)
			if ka ~= kb then
				return ka < kb
			end
		end
		return a.index < b.index
	end)
	local result: { any } = {}
	for _, item in ipairs(indexed) do
		table.insert(result, item.child)
	end
	return result
end

local function alignOffset(alignment: string, available: number, content: number): number
	if alignment == "Center" then
		return (available - content) / 2
	elseif alignment == "Right" or alignment == "Bottom" then
		return available - content
	end
	return 0
end

local computeOwnSize: any
local computeWrappedRows: any
local computeListOwnSizes: any
local layoutNode: any
local layoutChildren: any

local function measureContent(
	proxy: any,
	absW: number,
	absH: number,
	childTransformScale: number
): (number, number)
	local state = stateByProxy[proxy]
	local rawPadding = getUIPadding(proxy)
	local padding = resolvePadding(rawPadding, absW, absH, childTransformScale)
	local innerW = math.max(0, absW - padding.left - padding.right)
	local innerH = math.max(0, absH - padding.top - padding.bottom)

	local desiredW = 0
	local desiredH = 0

	local children = getGuiChildren(proxy)
	local layout, layoutKind = getLayoutComponent(proxy)

	if layoutKind == "list" then
		local fillDir = safeProp(layout, "FillDirection", Enum.FillDirection.Vertical)
		local direction = if type(fillDir) == "userdata" and fillDir.Name
			then fillDir.Name
			else tostring(fillDir)
		local sortOrder = safeProp(layout, "SortOrder", Enum.SortOrder.Name)
		local sortName = if type(sortOrder) == "userdata" and sortOrder.Name
			then sortOrder.Name
			else tostring(sortOrder)
		local sorted = sortChildren(children, sortName)
		local padUdim = safeProp(layout, "Padding", UDim.new(0, 0))
		local pad = if direction == "Vertical"
			then (padUdim.Scale or 0) * innerH + (padUdim.Offset or 0) * childTransformScale
			else (padUdim.Scale or 0) * innerW + (padUdim.Offset or 0) * childTransformScale

		local wraps = direction == "Horizontal" and safeProp(layout, "Wraps", false) == true
		if wraps then
			local rows = computeWrappedRows(sorted, innerW, innerH, childTransformScale, pad)
			local maxRowW = 0
			local totalRowH = 0
			for i, row in ipairs(rows) do
				maxRowW = math.max(maxRowW, row.width)
				totalRowH += row.height
				if i > 1 then
					totalRowH += pad
				end
			end
			desiredW = maxRowW
			desiredH = totalRowH
		else
			local ownSizes = computeListOwnSizes(sorted, innerW, innerH, childTransformScale, pad, direction)
			local totalMain = 0
			local maxCross = 0
			for i, child in ipairs(sorted) do
				local size = ownSizes[child]
				if direction == "Vertical" then
					totalMain += size.h
					maxCross = math.max(maxCross, size.w)
				else
					totalMain += size.w
					maxCross = math.max(maxCross, size.h)
				end
				if i > 1 then
					totalMain += pad
				end
			end
			if direction == "Vertical" then
				desiredW = maxCross
				desiredH = totalMain
			else
				desiredW = totalMain
				desiredH = maxCross
			end
		end
	elseif layoutKind == "grid" then
		local cellSize = safeProp(layout, "CellSize", UDim2.fromOffset(100, 100))
		local cellPadding = safeProp(layout, "CellPadding", UDim2.fromOffset(0, 0))
		local cellW = cellSize.X.Scale * innerW + cellSize.X.Offset * childTransformScale
		local cellH = cellSize.Y.Scale * innerH + cellSize.Y.Offset * childTransformScale
		local padX = cellPadding.X.Scale * innerW + cellPadding.X.Offset * childTransformScale
		local padY = cellPadding.Y.Scale * innerH + cellPadding.Y.Offset * childTransformScale
		local count = #children
		local columns, rows = 0, 0
		if count > 0 then
			local fillDir = safeProp(layout, "FillDirection", Enum.FillDirection.Horizontal)
			local direction = if type(fillDir) == "userdata" and fillDir.Name
				then fillDir.Name
				else tostring(fillDir)
			if direction == "Vertical" then
				rows = math.max(1, math.floor((innerH + padY) / (cellH + padY)))
				columns = math.ceil(count / rows)
			else
				if innerW > 0 then
					columns = math.max(1, math.floor((innerW + padX) / (cellW + padX)))
				else
					columns = math.max(1, math.ceil(math.sqrt(count)))
				end
				rows = math.ceil(count / columns)
			end
			desiredW = columns * cellW + math.max(0, columns - 1) * padX
			desiredH = rows * cellH + math.max(0, rows - 1) * padY
		end
	else
		-- Manual children: bounds of positioned children from the parent's top-left.
		local maxRight = 0
		local maxBottom = 0
		for _, child in ipairs(children) do
			local size = computeOwnSize(child, innerW, innerH, childTransformScale)
			local pos = safeProp(child, "Position", UDim2.new(0, 0, 0, 0))
			local anchor = safeProp(child, "AnchorPoint", Vector2.new(0, 0))
			local x = pos.X.Scale * innerW + pos.X.Offset * childTransformScale - anchor.X * size.w
			local y = pos.Y.Scale * innerH + pos.Y.Offset * childTransformScale - anchor.Y * size.h
			maxRight = math.max(maxRight, x + size.w)
			maxBottom = math.max(maxBottom, y + size.h)
		end
		desiredW = math.max(0, maxRight)
		desiredH = math.max(0, maxBottom)
	end

	if state.isText then
		local text = safeProp(proxy, "Text", "")
		local textSize = tonumber(safeProp(proxy, "TextSize", 14)) or 14
		local wrapped = safeProp(proxy, "TextWrapped", false) == true
		local maxWidth = 0
		if wrapped and innerW > 0 then
			maxWidth = innerW
		end
		local fontFace = safeProp(proxy, "FontFace", nil)
		if fontFace == nil then
			fontFace = safeProp(proxy, "Font", nil)
		end
		local textVector = measureText(tostring(text), textSize, maxWidth, fontFace)
		local tw = textVector.X
		local th = textVector.Y
		if wrapped and maxWidth > 0 and tw > maxWidth then
			tw = maxWidth
		end
		if #children == 0 or layoutKind == nil then
			if tw > desiredW then
				desiredW = tw
			end
			if th > desiredH then
				desiredH = th
			end
		end
	end

	return desiredW + padding.left + padding.right, desiredH + padding.top + padding.bottom
end

function computeOwnSize(
	proxy: any,
	parentW: number,
	parentH: number,
	parentTransformScale: number,
	forcedSize: any?,
	forcedAbsWidth: number?,
	forcedAbsHeight: number?
): any
	local cacheKey: string? = nil
	if layoutOptions.cacheSizes == true then
		local forcedKey = if forcedSize ~= nil
			then tostring(forcedSize.X) .. ":" .. tostring(forcedSize.Y)
			else "-"
		cacheKey = tostring(parentW)
			.. ","
			.. tostring(parentH)
			.. ","
			.. tostring(parentTransformScale)
			.. ","
			.. forcedKey
			.. ","
			.. tostring(forcedAbsWidth)
			.. ","
			.. tostring(forcedAbsHeight)
		local byProxy = sizeCache[proxy]
		if byProxy ~= nil then
			local cached = byProxy[cacheKey]
			if cached ~= nil then
				return cached
			end
		end
	end
	local ownScale = getUIScale(proxy)
	local baseW: number
	local baseH: number

	if forcedSize ~= nil then
		baseW = forcedSize.X
		baseH = forcedSize.Y
	else
		local size = safeProp(proxy, "Size", UDim2.new(0, 0, 0, 0))
		if forcedAbsWidth ~= nil then
			baseW = if ownScale ~= 0 then forcedAbsWidth / ownScale else forcedAbsWidth
		else
			baseW = size.X.Scale * parentW + size.X.Offset * parentTransformScale
		end
		if forcedAbsHeight ~= nil then
			baseH = if ownScale ~= 0 then forcedAbsHeight / ownScale else forcedAbsHeight
		else
			baseH = size.Y.Scale * parentH + size.Y.Offset * parentTransformScale
		end
	end

	local autoX, autoY = getAutomaticAxes(proxy)
	local transformScale = parentTransformScale * ownScale
	if forcedSize == nil and (autoX or autoY) then
		local desiredW, desiredH = measureContent(proxy, baseW * ownScale, baseH * ownScale, transformScale)
		if autoX and forcedAbsWidth == nil then
			baseW = if ownScale ~= 0 then desiredW / ownScale else desiredW
		end
		if autoY and forcedAbsHeight == nil then
			baseH = if ownScale ~= 0 then desiredH / ownScale else desiredH
		end
	end

	local absW = baseW * ownScale
	local absH = baseH * ownScale

	local constraint = getSizeConstraint(proxy)
	if constraint ~= nil then
		local minSize = constraint.min
		local maxSize = constraint.max
		absW = math.clamp(absW, minSize.X, math.max(minSize.X, maxSize.X))
		absH = math.clamp(absH, minSize.Y, math.max(minSize.Y, maxSize.Y))
	end

	local aspect = getAspectConstraint(proxy)
	if aspect ~= nil and absW > 0 and absH > 0 then
		local ratio = absW / absH
		if ratio > aspect.ratio then
			absW = absH * aspect.ratio
		elseif ratio < aspect.ratio then
			absH = absW / aspect.ratio
		end
	end

	local result = {
		w = absW,
		h = absH,
		ownScale = ownScale,
		transformScale = transformScale,
	}
	if cacheKey ~= nil then
		local byProxy = sizeCache[proxy]
		if byProxy == nil then
			byProxy = {}
			sizeCache[proxy] = byProxy
		end
		byProxy[cacheKey] = result
	end
	return result
end

computeWrappedRows = function(
	sorted: { any },
	innerW: number,
	innerH: number,
	childTransformScale: number,
	pad: number
): { any }
	local rows: { any } = {}
	local row: any = nil
	local cursorX = 0
	for _, child in ipairs(sorted) do
		local size = computeOwnSize(child, innerW, innerH, childTransformScale)
		if row == nil then
			row = { items = {}, width = 0, height = 0 }
		end
		local advance = if #row.items > 0 then pad + size.w else size.w
		if #row.items > 0 and innerW > 0 and cursorX + advance > innerW + 0.001 then
			table.insert(rows, row)
			row = { items = {}, width = 0, height = 0 }
			cursorX = 0
			advance = size.w
		end
		table.insert(row.items, { child = child, size = size })
		cursorX += advance
		row.width = cursorX
		if size.h > row.height then
			row.height = size.h
		end
	end
	if row ~= nil and #row.items > 0 then
		table.insert(rows, row)
	end
	return rows
end

local function getFlexMode(proxy: any): string?
	if layoutOptions.flexItems ~= true then
		return nil
	end
	local flex = findComponent(proxy, "UIFlexItem")
	if flex == nil then
		return nil
	end
	local mode = safeProp(flex, "FlexMode", nil)
	if mode == nil then
		return nil
	end
	if type(mode) == "userdata" and mode.Name then
		return mode.Name
	end
	return tostring(mode)
end

computeListOwnSizes = function(
	sorted: { any },
	innerW: number,
	innerH: number,
	childTransformScale: number,
	pad: number,
	direction: string
): { [any]: any }
	local sizes: { [any]: any } = {}
	local modes: { [any]: string? } = {}
	local fillChildren: { any } = {}
	for _, child in ipairs(sorted) do
		sizes[child] = computeOwnSize(child, innerW, innerH, childTransformScale)
		local mode = getFlexMode(child)
		modes[child] = mode
		if mode == "Fill" then
			table.insert(fillChildren, child)
		end
	end
	if #fillChildren > 0 then
		local available = if direction == "Vertical" then innerH else innerW
		local used = pad * math.max(0, #sorted - 1)
		for _, child in ipairs(sorted) do
			if modes[child] ~= "Fill" then
				local size = sizes[child]
				used += if direction == "Vertical" then size.h else size.w
			end
		end
		local each = math.max(0, (available - used) / #fillChildren)
		for _, child in ipairs(fillChildren) do
			if direction == "Vertical" then
				sizes[child] = computeOwnSize(child, innerW, innerH, childTransformScale, nil, nil, each)
			else
				sizes[child] = computeOwnSize(child, innerW, innerH, childTransformScale, nil, each, nil)
			end
		end
	end
	return sizes
end

function layoutNode(proxy: any, x: number, y: number, own: any)
	local state = stateByProxy[proxy]
	state.absPos = Vector2.new(x, y)
	state.absSize = Vector2.new(own.w, own.h)
	layoutChildren(proxy, x, y, own.w, own.h, own.transformScale)
end

function layoutChildren(
	container: any,
	absX: number,
	absY: number,
	absW: number,
	absH: number,
	containerTransformScale: number
)
	local rawPadding = getUIPadding(container)
	local padding = resolvePadding(rawPadding, absW, absH, containerTransformScale)
	local innerX = absX + padding.left
	local innerY = absY + padding.top
	local innerW = math.max(0, absW - padding.left - padding.right)
	local innerH = math.max(0, absH - padding.top - padding.bottom)

	local children = getGuiChildren(container)
	local layout, layoutKind = getLayoutComponent(container)

	if layoutKind == "list" then
		local fillDir = safeProp(layout, "FillDirection", Enum.FillDirection.Vertical)
		local direction = if type(fillDir) == "userdata" and fillDir.Name
			then fillDir.Name
			else tostring(fillDir)
		local sortOrder = safeProp(layout, "SortOrder", Enum.SortOrder.Name)
		local sortName = if type(sortOrder) == "userdata" and sortOrder.Name
			then sortOrder.Name
			else tostring(sortOrder)
		local sorted = sortChildren(children, sortName)
		local horizontalAlignment = safeProp(layout, "HorizontalAlignment", Enum.HorizontalAlignment.Left)
		local horizontalName = if type(horizontalAlignment) == "userdata" and horizontalAlignment.Name
			then horizontalAlignment.Name
			else tostring(horizontalAlignment)
		local verticalAlignment = safeProp(layout, "VerticalAlignment", Enum.VerticalAlignment.Top)
		local verticalName = if type(verticalAlignment) == "userdata" and verticalAlignment.Name
			then verticalAlignment.Name
			else tostring(verticalAlignment)
		local padUdim = safeProp(layout, "Padding", UDim.new(0, 0))
		local pad = if direction == "Vertical"
			then (padUdim.Scale or 0) * innerH + (padUdim.Offset or 0) * containerTransformScale
			else (padUdim.Scale or 0) * innerW + (padUdim.Offset or 0) * containerTransformScale

		local wraps = direction == "Horizontal" and safeProp(layout, "Wraps", false) == true
		if wraps then
			local rows = computeWrappedRows(sorted, innerW, innerH, containerTransformScale, pad)
			local totalH = 0
			for i, row in ipairs(rows) do
				totalH += row.height
				if i > 1 then
					totalH += pad
				end
			end
			local rowY = innerY + alignOffset(verticalName, innerH, totalH)
			for _, row in ipairs(rows) do
				local cursorX = innerX + alignOffset(horizontalName, innerW, row.width)
				for _, item in ipairs(row.items) do
					local own = item.size
					local childY = rowY + alignOffset(verticalName, row.height, own.h)
					layoutNode(item.child, cursorX, childY, own)
					cursorX += own.w + pad
				end
				rowY += row.height + pad
			end
		else
			local ownSizes =
				computeListOwnSizes(sorted, innerW, innerH, containerTransformScale, pad, direction)
			local totalMain = 0
			for i, child in ipairs(sorted) do
				local own = ownSizes[child]
				if direction == "Vertical" then
					totalMain += own.h
				else
					totalMain += own.w
				end
				if i > 1 then
					totalMain += pad
				end
			end

			if direction == "Vertical" then
				local cursorY = innerY + alignOffset(verticalName, innerH, totalMain)
				for _, child in ipairs(sorted) do
					local own = ownSizes[child]
					local childX = innerX + alignOffset(horizontalName, innerW, own.w)
					layoutNode(child, childX, cursorY, own)
					cursorY += own.h + pad
				end
			else
				local cursorX = innerX + alignOffset(horizontalName, innerW, totalMain)
				for _, child in ipairs(sorted) do
					local own = ownSizes[child]
					local childY = innerY + alignOffset(verticalName, innerH, own.h)
					layoutNode(child, cursorX, childY, own)
					cursorX += own.w + pad
				end
			end
		end
	elseif layoutKind == "grid" then
		local cellSize = safeProp(layout, "CellSize", UDim2.fromOffset(100, 100))
		local cellPadding = safeProp(layout, "CellPadding", UDim2.fromOffset(0, 0))
		local cellW = cellSize.X.Scale * innerW + cellSize.X.Offset * containerTransformScale
		local cellH = cellSize.Y.Scale * innerH + cellSize.Y.Offset * containerTransformScale
		local padX = cellPadding.X.Scale * innerW + cellPadding.X.Offset * containerTransformScale
		local padY = cellPadding.Y.Scale * innerH + cellPadding.Y.Offset * containerTransformScale
		local fillDir = safeProp(layout, "FillDirection", Enum.FillDirection.Horizontal)
		local direction = if type(fillDir) == "userdata" and fillDir.Name
			then fillDir.Name
			else tostring(fillDir)
		local sortOrder = safeProp(layout, "SortOrder", Enum.SortOrder.Name)
		local sortName = if type(sortOrder) == "userdata" and sortOrder.Name
			then sortOrder.Name
			else tostring(sortOrder)
		local sorted = sortChildren(children, sortName)
		local horizontalAlignment = safeProp(layout, "HorizontalAlignment", Enum.HorizontalAlignment.Left)
		local horizontalName = if type(horizontalAlignment) == "userdata" and horizontalAlignment.Name
			then horizontalAlignment.Name
			else tostring(horizontalAlignment)
		local verticalAlignment = safeProp(layout, "VerticalAlignment", Enum.VerticalAlignment.Top)
		local verticalName = if type(verticalAlignment) == "userdata" and verticalAlignment.Name
			then verticalAlignment.Name
			else tostring(verticalAlignment)
		local count = #sorted
		local columns, rows = 0, 0
		if count > 0 then
			if direction == "Vertical" then
				rows = math.max(1, math.floor((innerH + padY) / (cellH + padY)))
				columns = math.ceil(count / rows)
			else
				if innerW > 0 then
					columns = math.max(1, math.floor((innerW + padX) / (cellW + padX)))
				else
					columns = math.max(1, math.ceil(math.sqrt(count)))
				end
				rows = math.ceil(count / columns)
			end
		end
		local totalW = columns * cellW + math.max(0, columns - 1) * padX
		local totalH = rows * cellH + math.max(0, rows - 1) * padY
		local startX = innerX + alignOffset(horizontalName, innerW, totalW)
		local startY = innerY + alignOffset(verticalName, innerH, totalH)
		for i, child in ipairs(sorted) do
			local col, row
			if direction == "Vertical" then
				row = (i - 1) % rows
				col = math.floor((i - 1) / rows)
			else
				col = (i - 1) % columns
				row = math.floor((i - 1) / columns)
			end
			local x = startX + col * (cellW + padX)
			local y = startY + row * (cellH + padY)
			layoutNode(child, x, y, {
				w = cellW,
				h = cellH,
				ownScale = 1,
				transformScale = containerTransformScale,
			})
		end
	else
		for _, child in ipairs(children) do
			local own = computeOwnSize(child, innerW, innerH, containerTransformScale)
			local pos = safeProp(child, "Position", UDim2.new(0, 0, 0, 0))
			local anchor = safeProp(child, "AnchorPoint", Vector2.new(0, 0))
			local x = innerX
				+ pos.X.Scale * innerW
				+ pos.X.Offset * containerTransformScale
				- anchor.X * own.w
			local y = innerY
				+ pos.Y.Scale * innerH
				+ pos.Y.Offset * containerTransformScale
				- anchor.Y * own.h
			layoutNode(child, x, y, own)
		end
	end
end

local function parseViewport(viewport: any, extraW: number?, extraH: number?): (number, number)
	if type(viewport) == "number" then
		return viewport, tonumber(extraH or extraW) or 844
	end
	if viewport ~= nil then
		local x = viewport.X or viewport.x or viewport.Width or viewport.width or viewport[1]
		local y = viewport.Y or viewport.y or viewport.Height or viewport.height or viewport[2]
		if type(x) == "number" and type(y) == "number" then
			return x, y
		end
	end
	return 390, 844
end

local function layoutRoot(rootGui: any, viewportSize: any, extraW: number?, extraH: number?)
	local state = getState(rootGui)
	if layoutOptions.cacheSizes == true then
		sizeCache = {}
	end
	local vw, vh = parseViewport(viewportSize, extraW, extraH)
	if state.isLayerCollector then
		state.absPos = Vector2.new(0, 0)
		state.absSize = Vector2.new(vw, vh)
		layoutChildren(rootGui, 0, 0, vw, vh, 1)
		return rootGui
	end
	local own = computeOwnSize(rootGui, vw, vh, 1)
	local pos = safeProp(rootGui, "Position", UDim2.new(0, 0, 0, 0))
	local anchor = safeProp(rootGui, "AnchorPoint", Vector2.new(0, 0))
	local x = pos.X.Scale * vw + pos.X.Offset - anchor.X * own.w
	local y = pos.Y.Scale * vh + pos.Y.Offset - anchor.Y * own.h
	layoutNode(rootGui, x, y, own)
	return rootGui
end

-- ---------------------------------------------------------------------------
-- Instance proxy behaviour
-- ---------------------------------------------------------------------------

local function mapArg(value: any): any
	local state = stateByProxy[value]
	if state ~= nil then
		return state.real
	end
	return value
end

local function isRawInstance(value: any): boolean
	if type(value) ~= "userdata" then
		return false
	end
	local ok, cls = pcall(function()
		return (value :: any).ClassName
	end)
	return ok and type(cls) == "string"
end

local wrapInstance: any

local function mapResult(value: any): any
	if type(value) == "userdata" then
		local existing = proxyByReal[value]
		if existing ~= nil then
			return existing
		end
		if isRawInstance(value) then
			return wrapInstance(value)
		end
		return value
	elseif type(value) == "table" then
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
			local result: { any } = {}
			for i = 1, arrayLen do
				result[i] = mapResult(value[i])
			end
			return result
		end
		local result: any = {}
		for key, item in pairs(value) do
			result[key] = mapResult(item)
		end
		return result
	end
	return value
end

local function safeReadReal(real: any, key: string): (boolean, any)
	local ok, value = pcall(function()
		return real[key]
	end)
	if not ok then
		return false, value
	end
	return true, value
end

local function valuesEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	return false
end

local baseMethods: any = {}
local function getClassMethods(state: any): any
	return state.classMethods
end

local function getCustomKey(state: any, key: string): (boolean, any)
	if state.customKeys[key] then
		return true, state.customProps[key]
	end
	return false, nil
end

local function findChild(proxy: any, name: string): any
	local children = proxy:GetChildren()
	for _, child in ipairs(children) do
		if child.Name == name then
			return child
		end
	end
	return nil
end

local function ancestors(proxy: any): { any }
	local result: { any } = {}
	local current = proxy
	while current ~= nil do
		local state = stateByProxy[current]
		if state == nil then
			break
		end
		local rawParent = state.real.Parent
		if rawParent == nil then
			break
		end
		local parentProxy = proxyByReal[rawParent]
		if parentProxy == nil then
			parentProxy = wrapInstance(rawParent)
		end
		table.insert(result, parentProxy)
		current = parentProxy
	end
	return result
end

local function subtreeProxies(proxy: any): { any }
	local result: { any } = {}
	local state = stateByProxy[proxy]
	if state == nil then
		return result
	end
	local ok, rawChildren = pcall(function()
		return state.real:GetChildren()
	end)
	if ok then
		for _, rawChild in ipairs(rawChildren) do
			local childProxy = proxyByReal[rawChild] or wrapInstance(rawChild)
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
		elseif isRawInstance(value) then
			newRaw = value
			newProxy = proxyByReal[value] or wrapInstance(value)
		else
			error("Parent must be an Instance or nil", 2)
		end
	end
	local oldRaw = state.real.Parent
	local oldProxy = if oldRaw ~= nil then (proxyByReal[oldRaw] or wrapInstance(oldRaw)) else nil
	if oldRaw == newRaw then
		return
	end

	state.real.Parent = newRaw

	local descendants = subtreeProxies(proxy)
	if oldProxy ~= nil then
		local oldAncestors = ancestors(oldProxy)
		fireEvent(stateByProxy[oldProxy], "ChildRemoved", proxy)
		for _, anc in ipairs(oldAncestors) do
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
		local newAncestors = ancestors(newProxy)
		fireEvent(stateByProxy[newProxy], "ChildAdded", proxy)
		for _, anc in ipairs(newAncestors) do
			local ancState = stateByProxy[anc]
			if ancState ~= nil then
				fireEvent(ancState, "DescendantAdded", proxy)
				for _, desc in ipairs(descendants) do
					fireEvent(ancState, "DescendantAdded", desc)
				end
			end
		end
	end
	fireEvent(state, "prop:Parent", newProxy)
	fireEvent(state, "Changed", "Parent")
	fireEvent(state, "AncestryChanged", proxy, newProxy)
end

local function destroyProxy(proxy: any)
	local state = getState(proxy)
	if state.destroyed then
		return
	end
	fireEvent(state, "Destroying")
	local rawChildren = state.real:GetChildren()
	for _, rawChild in ipairs(rawChildren) do
		local childProxy = proxyByReal[rawChild] or wrapInstance(rawChild)
		destroyProxy(childProxy)
	end
	local oldRaw = state.real.Parent
	if oldRaw ~= nil then
		local oldProxy = proxyByReal[oldRaw] or wrapInstance(oldRaw)
		local oldAncestors = ancestors(oldProxy)
		state.real.Parent = nil
		fireEvent(stateByProxy[oldProxy], "ChildRemoved", proxy)
		for _, anc in ipairs(oldAncestors) do
			local ancState = stateByProxy[anc]
			if ancState ~= nil then
				fireEvent(ancState, "DescendantRemoving", proxy)
			end
		end
		fireEvent(state, "prop:Parent", nil)
		fireEvent(state, "Changed", "Parent")
		fireEvent(state, "AncestryChanged", proxy, nil)
	end
	state.destroyed = true
	for _, signal in state.signals do
		signal:DisconnectAll()
	end
end

local function copyClone(rawOrig: any, rawClone: any): any
	local origProxy = proxyByReal[rawOrig]
	local cloneProxy = wrapInstance(rawClone)
	if origProxy ~= nil then
		local origState = stateByProxy[origProxy]
		local cloneState = stateByProxy[cloneProxy]
		if origState.fontOverride ~= nil then
			cloneState.fontOverride = origState.fontOverride
			pcall(function()
				cloneState.real.FontFace = origState.real.FontFace
			end)
		end
	end
	local origChildren = rawOrig:GetChildren()
	local cloneChildren = rawClone:GetChildren()
	for i = 1, #origChildren do
		copyClone(origChildren[i], cloneChildren[i])
	end
	return cloneProxy
end

local function callWithOptionalSelf(fn: any, selfArg: any, ...): any
	local ok, arity = pcall(function()
		return (debug.info :: any)(fn, "a")
	end)
	if ok and type(arity) == "number" and arity == 1 then
		return fn(...)
	end
	return fn(selfArg, ...)
end

local function augmentState(state: any)
	local className = state.className
	state.isGuiObject = isA(state, "GuiObject")
	state.isLayerCollector = isA(state, "LayerCollector")
	state.isTextBox = className == "TextBox"
	state.isText = className == "TextLabel" or className == "TextButton" or className == "TextBox"
	state.classMethods = {}
	state.customKeys = {}
	state.customProps = {}
	state.methodOverrides = {}
	state.signals = state.signals or {}
	state.attrSignals = state.attrSignals or {}
	state.destroyed = state.destroyed or false

	if state.isText then
		state.customKeys.Font = true
		state.fontOverride = nil
	end

	if className == "HttpService" then
		state.customKeys.HttpEnabled = true
		state.customProps.HttpEnabled = true

		state.classMethods.JSONEncode = function(_self: any, value: any): string
			return HttpJsonEncode(value)
		end
		state.classMethods.JSONDecode = function(_self: any, value: string): any
			return HttpJsonDecode(value)
		end
		state.classMethods.GenerateGUID = function(_self: any, wrapInBraces: boolean?): string
			local shouldWrap = wrapInBraces ~= false
			local id = string.format("00000000-0000-4000-8000-%012x", guidCounter)
			guidCounter += 1
			if shouldWrap then
				return "{" .. id .. "}"
			end
			return id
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
	elseif className == "TextService" then
		state.classMethods.GetTextSize = getTextSize
	elseif className == "TweenService" then
		state.classMethods.Create = function(_self: any, instance: any, tweenInfo: any, goals: any): any
			return createTween(instance, tweenInfo, goals)
		end
		state.classMethods.GetValue = function(
			_self: any,
			alpha: number,
			_style: any,
			_direction: any
		): number
			return alpha
		end
	elseif className == "UserInputService" then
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
		state.classMethods.GetGuiInset = function(_self: any): any
			return Vector2.new(0, 0), Vector2.new(0, 0)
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
		state.classMethods.GetPlayers = function(self: any): { any }
			local result: { any } = {}
			for _, child in ipairs(self:GetChildren()) do
				local childState = stateByProxy[child]
				if childState ~= nil and isA(childState, "Player") then
					table.insert(result, child)
				end
			end
			return result
		end
		state.classMethods.GetPlayerFromCharacter = function(self: any, character: any): any
			if character == nil then
				return nil
			end
			local ok, players = pcall(function()
				return self:GetPlayers()
			end)
			if not ok then
				return nil
			end
			for _, player in ipairs(players) do
				local char = safeProp(player, "Character", nil)
				if char == character then
					return player
				end
			end
			return nil
		end
	elseif className == "RemoteEvent" then
		state.classMethods.FireServer = function(_self: any, ...)
			local signal = getSignal(state, "OnServerEvent")
			signal:Fire(localPlayerProxy, ...)
		end
		state.classMethods.FireClient = function(_self: any, player: any, ...)
			if player == nil or player == localPlayerProxy then
				local signal = getSignal(state, "OnClientEvent")
				signal:Fire(...)
			end
		end
		state.classMethods.FireAllClients = function(_self: any, ...)
			local signal = getSignal(state, "OnClientEvent")
			signal:Fire(...)
		end
	elseif className == "Sound" then
		state.classMethods.Play = function(self: any)
			pcall(function()
				self.Playing = true
			end)
			fireEvent(state, "Played", self)
		end
		state.classMethods.Stop = function(self: any)
			pcall(function()
				self.Playing = false
			end)
			fireEvent(state, "Stopped", self)
		end
		state.classMethods.Pause = function(self: any)
			pcall(function()
				self.Playing = false
			end)
			fireEvent(state, "Paused", self)
		end
		state.classMethods.Resume = function(self: any)
			pcall(function()
				self.Playing = true
			end)
			fireEvent(state, "Resumed", self)
		end
	elseif className == "SoundService" then
		state.classMethods.PlayLocalSound = function(_self: any, sound: any)
			if sound ~= nil and stateByProxy[sound] ~= nil then
				pcall(function()
					sound.Playing = true
				end)
				local soundState = stateByProxy[sound]
				if soundState ~= nil then
					fireEvent(soundState, "Played", sound)
				end
			end
		end
	end
end

wrapInstance = function(raw: any): any
	if raw == nil then
		return nil
	end
	local existing = proxyByReal[raw]
	if existing ~= nil then
		return existing
	end
	local className = raw.ClassName
	local state: any = {
		real = raw,
		className = className,
		proxy = nil,
		signals = {},
		attrSignals = {},
		customKeys = {},
		customProps = {},
		classMethods = {},
		methodOverrides = {},
		absSize = nil,
		absPos = nil,
		destroyed = false,
		isGuiObject = false,
		isLayerCollector = false,
		isText = false,
		isTextBox = false,
	}
	local proxy = setmetatable({}, ProxyMT)
	state.proxy = proxy
	stateByProxy[proxy] = state
	proxyByReal[raw] = proxy
	augmentState(state)
	return proxy
end

local function callRealMethod(proxy: any, key: string, ...): any
	local state = getState(proxy)
	local rawMethod = state.real[key]
	if type(rawMethod) ~= "function" then
		error(key .. " is not a valid member of " .. state.className, 2)
	end
	local count = select("#", ...)
	local args = { ... }
	for i = 1, count do
		args[i] = mapArg(args[i])
	end
	local result = (rawMethod :: any)(state.real, table.unpack(args, 1, count))
	return mapResult(result)
end

local function textBounds(proxy: any): any
	local state = getState(proxy)
	local text = tostring(safeProp(proxy, "Text", ""))
	local textSize = tonumber(safeProp(proxy, "TextSize", 14)) or 14
	local wrapped = safeProp(proxy, "TextWrapped", false) == true
	local maxWidth = 0
	if wrapped then
		local absSize = state.absSize
		if absSize ~= nil and absSize.X > 0 then
			maxWidth = absSize.X
		end
	end
	local fontFace = safeProp(proxy, "FontFace", nil)
	if fontFace == nil then
		fontFace = safeProp(proxy, "Font", nil)
	end
	local vector = measureText(text, textSize, maxWidth, fontFace)
	return vector
end

-- Custom methods shared by all instances.
baseMethods.GetPropertyChangedSignal = function(self: any, propertyName: string): any
	local state = getState(self)
	return getSignal(state, "prop:" .. tostring(propertyName))
end

baseMethods.GetAttributeChangedSignal = function(self: any, attributeName: string): any
	local state = getState(self)
	local key = "attr:" .. tostring(attributeName)
	local existing = state.attrSignals[key]
	if existing ~= nil then
		return existing
	end
	local signal = Signal.new(state.className .. ".AttributeChanged(" .. tostring(attributeName) .. ")")
	state.attrSignals[key] = signal
	return signal
end

baseMethods.SetAttribute = function(self: any, name: string, value: any)
	local state = getState(self)
	if state.destroyed then
		error("The Parent property of " .. tostring(state.real.Name) .. " is locked", 2)
	end
	local oldOk, oldValue = pcall(function()
		return state.real:GetAttribute(name)
	end)
	local old = if oldOk then oldValue else nil
	state.real:SetAttribute(name, value)
	local new = state.real:GetAttribute(name)
	if old ~= new or (old == nil) ~= (new == nil) then
		local key = "attr:" .. tostring(name)
		local signal = state.attrSignals[key]
		if signal ~= nil then
			signal:Fire()
		end
		fireEvent(state, "AttributeChanged", name)
	end
end

baseMethods.GetAttributes = function(self: any): any
	local state = getState(self)
	return state.real:GetAttributes()
end

baseMethods.GetAttribute = function(self: any, name: string): any
	local state = getState(self)
	return state.real:GetAttribute(name)
end

baseMethods.Destroy = function(self: any)
	destroyProxy(self)
end

baseMethods.ClearAllChildren = function(self: any)
	local state = getState(self)
	local rawChildren = state.real:GetChildren()
	for _, rawChild in ipairs(rawChildren) do
		local childProxy = proxyByReal[rawChild] or wrapInstance(rawChild)
		destroyProxy(childProxy)
	end
end

baseMethods.WaitForChild = function(self: any, name: string, timeout: number?): any
	local existing = self:FindFirstChild(name)
	if existing ~= nil then
		return existing
	end
	-- Short cooperative wait so a child added by a spawned thread can appear.
	local deadline = os.clock() + (tonumber(timeout) or 0.25)
	while os.clock() < deadline do
		tasklib.wait(0.01)
		existing = self:FindFirstChild(name)
		if existing ~= nil then
			return existing
		end
	end
	return nil
end

baseMethods.Clone = function(self: any): any
	local state = getState(self)
	if state.destroyed then
		error("Cannot clone a destroyed instance", 2)
	end
	local rawClone = state.real:Clone()
	return copyClone(state.real, rawClone)
end

baseMethods.IsDescendantOf = function(self: any, ancestor: any): boolean
	local state = getState(self)
	local ancestorRaw = mapArg(ancestor)
	return state.real:IsDescendantOf(ancestorRaw)
end

baseMethods.IsAncestorOf = function(self: any, descendant: any): boolean
	local state = getState(self)
	local descendantRaw = mapArg(descendant)
	return state.real:IsAncestorOf(descendantRaw)
end

local function resolveMethod(state: any, key: string): any
	local override = rawget(state.methodOverrides, key)
	if override ~= nil then
		return override
	end
	local classMethod = getClassMethods(state)[key]
	if classMethod ~= nil then
		return classMethod
	end
	return baseMethods[key]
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
		local rawParent = state.real.Parent
		if rawParent == nil then
			return nil
		end
		return proxyByReal[rawParent] or wrapInstance(rawParent)
	end
	if key == "AbsoluteSize" and (state.isGuiObject or state.isLayerCollector) then
		return state.absSize or Vector2.new(0, 0)
	end
	if key == "AbsolutePosition" and (state.isGuiObject or state.isLayerCollector) then
		return state.absPos or Vector2.new(0, 0)
	end
	if state.isText and key == "Font" then
		return state.fontOverride or Enum.Font.Legacy
	end
	if state.isText and key == "TextBounds" then
		return textBounds(proxy)
	end
	if state.isText and key == "TextFits" then
		local bounds = textBounds(proxy)
		local absSize = state.absSize or Vector2.new(0, 0)
		return bounds.Y <= absSize.Y + 0.001 or state.absSize == nil
	end
	if state.className == "Player" and key == "PlayerGui" then
		local child = findChild(proxy, "PlayerGui")
		if child ~= nil then
			return child
		end
		local ok, children = pcall(function()
			return proxy:GetChildren()
		end)
		if ok then
			for _, item in ipairs(children) do
				local childState = stateByProxy[item]
				if childState ~= nil and isA(childState, "PlayerGui") then
					return item
				end
			end
		end
		return nil
	end

	local hasCustomKey, customValue = getCustomKey(state, key)
	if hasCustomKey then
		return customValue
	end

	local method = resolveMethod(state, key)
	if method ~= nil then
		if type(method) == "function" then
			local classMethod = getClassMethods(state)[key]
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
						return (method :: any)(actualSelf, ...)
					end
					return (method :: any)(proxy, ...)
				end
			end
			return function(_self: any, ...)
				return (method :: any)(proxy, ...)
			end
		end
		return method
	end

	if isSignalKey(state, key) then
		return getSignal(state, key)
	end

	local ok, value = safeReadReal(state.real, key)
	if not ok then
		error(value, 2)
	end
	if type(value) == "function" then
		return function(_self: any, ...)
			return callRealMethod(proxy, key, ...)
		end
	end
	return mapResult(value)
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
	if
		key == "AbsoluteSize"
		or key == "AbsolutePosition"
		or key == "ClassName"
		or key == "TextBounds"
		or key == "TextFits"
	then
		error(key .. " is read-only", 2)
	end
	if isSignalKey(state, key) then
		error(key .. " is read-only", 2)
	end

	if
		state.methodOverrides ~= nil
		and resolveMethod(state, key) ~= nil
		and (
			state.classMethods[key] ~= nil
			or baseMethods[key] ~= nil
			or rawget(state.methodOverrides, key) ~= nil
		)
	then
		if value == nil then
			state.methodOverrides[key] = nil
		else
			state.methodOverrides[key] = value
		end
		return
	end

	if state.isText and key == "Font" then
		local fontValue = value
		if type(fontValue) == "string" then
			local ok, enumValue = pcall(function()
				return Enum.Font[fontValue]
			end)
			if not ok or enumValue == nil then
				error("Unable to assign property Font. Invalid font name: " .. tostring(fontValue), 2)
			end
			fontValue = enumValue
		end
		local oldFont = state.fontOverride or Enum.Font.Legacy
		state.fontOverride = fontValue
		if type(fontValue) == "userdata" and fontValue.EnumType == Enum.Font then
			pcall(function()
				state.real.FontFace = Font.fromEnum(fontValue)
			end)
		elseif type(fontValue) == "userdata" then
			pcall(function()
				state.real.FontFace = fontValue
			end)
		else
			error("Unable to assign property Font. Enum.Font expected, got " .. typeof(fontValue), 2)
		end
		if oldFont ~= fontValue then
			fireEvent(state, "prop:Font", fontValue)
			fireEvent(state, "Changed", "Font")
		end
		return
	end

	if state.customKeys[key] then
		local oldValue = state.customProps[key]
		state.customProps[key] = value
		if oldValue ~= value then
			fireEvent(state, "prop:" .. key, value)
			fireEvent(state, "Changed", key)
		end
		return
	end

	local oldOk, oldRaw = safeReadReal(state.real, key)
	local mappedValue = mapArg(value)
	state.real[key] = mappedValue
	local newOk, newRaw = safeReadReal(state.real, key)
	if oldOk and newOk and not valuesEqual(oldRaw, newRaw) then
		local newValue = mapResult(newRaw)
		fireEvent(state, "prop:" .. key, newValue)
		fireEvent(state, "Changed", key)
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

-- ---------------------------------------------------------------------------
-- HttpService JSON helpers
-- ---------------------------------------------------------------------------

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
			local parts: { string } = {}
			for _, item in ipairs(value) do
				table.insert(parts, encodeJsonValue(item))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys: { any } = {}
		for key in pairs(value) do
			if key ~= "__jsontype" then
				table.insert(keys, key)
			end
		end
		table.sort(keys, function(a: any, b: any): boolean
			return tostring(a) < tostring(b)
		end)
		local parts: { string } = {}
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

HttpJsonEncode = function(value: any): string
	return encodeJsonValue(value)
end

HttpJsonDecode = function(value: string): any
	local ok, result = pcall(serde.decode, "json", value)
	if not ok then
		error("HttpService:JSONDecode failed: " .. tostring(result), 2)
	end
	return result
end

-- ---------------------------------------------------------------------------
-- TweenService
-- ---------------------------------------------------------------------------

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

createTween = function(instance: any, info: any, goals: any): any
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
-- Mock GUI helpers
-- ---------------------------------------------------------------------------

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
		local signal = getSignal(targetState, eventName)
		signal:Fire(...)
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
		getSignal(runState, "RenderStepped"):Fire(delta)
		getSignal(runState, "Stepped"):Fire(delta, delta)
		getSignal(runState, "Heartbeat"):Fire(delta)
	end
end

function Mock.layout(rootGui: any, viewportSize: any, extraW: number?, extraH: number?)
	return layoutRoot(rootGui, viewportSize, extraW, extraH)
end

-- Optional hook for tooling: fn(text, size, font) -> width in pixels for a single
-- line. Returns a restore function. Passing nil restores the default formula.
function Mock.setTextWidthHook(fn: any): () -> ()
	if fn ~= nil and type(fn) ~= "function" then
		error("Mock.setTextWidthHook expects a function or nil", 2)
	end
	local previous = textWidthHook
	textWidthHook = fn
	return function()
		textWidthHook = previous
	end
end

-- Optional layout extensions for tooling (e.g. UIFlexItem Fill support in UIListLayout).
-- Returns a restore function. Missing keys keep their current value.
function Mock.setLayoutOptions(options: any): () -> ()
	if type(options) ~= "table" then
		error("Mock.setLayoutOptions expects a table", 2)
	end
	local previous = table.clone(layoutOptions)
	for key, value in options do
		layoutOptions[key] = value
	end
	return function()
		layoutOptions = previous
	end
end

local function formatNumber(value: number): string
	if math.abs(value - math.floor(value + 0.5)) < 0.0001 then
		return tostring(math.floor(value + 0.5))
	end
	return string.format("%.2f", value)
end

local function formatPropValue(value: any): string
	if type(value) == "number" then
		return formatNumber(value)
	elseif type(value) == "string" then
		return string.format("%q", value)
	elseif type(value) == "boolean" then
		return tostring(value)
	end
	return tostring(value)
end

local function dumpNode(proxy: any, indent: string, lines: { string })
	local state = getState(proxy)
	local parts: { string } = { indent .. state.className }
	local okName, name = pcall(function()
		return state.real.Name
	end)
	if okName then
		table.insert(parts, string.format("%q", tostring(name)))
	end
	if state.isGuiObject then
		table.insert(parts, "Size=" .. tostring(safeProp(proxy, "Size", UDim2.new(0, 0, 0, 0))))
		local pos = safeProp(proxy, "Position", UDim2.new(0, 0, 0, 0))
		table.insert(parts, "Position=" .. tostring(pos))
		local anchor = safeProp(proxy, "AnchorPoint", Vector2.new(0, 0))
		if anchor.X ~= 0 or anchor.Y ~= 0 then
			table.insert(
				parts,
				string.format("Anchor=(%s,%s)", formatNumber(anchor.X), formatNumber(anchor.Y))
			)
		end
		local visible = safeProp(proxy, "Visible", true)
		if visible ~= true then
			table.insert(parts, "Visible=false")
		end
		local auto = safeProp(proxy, "AutomaticSize", Enum.AutomaticSize.None)
		if tostring(auto) ~= "Enum.AutomaticSize.None" then
			table.insert(parts, "AutomaticSize=" .. tostring(auto))
		end
		if state.isText then
			local text = safeProp(proxy, "Text", "")
			if tostring(text) ~= "" then
				table.insert(parts, "Text=" .. formatPropValue(text))
			end
		end
		if state.className == "ImageLabel" or state.className == "ImageButton" then
			local image = safeProp(proxy, "Image", "")
			if tostring(image) ~= "" then
				table.insert(parts, "Image=" .. formatPropValue(image))
			end
		end
		local order = safeProp(proxy, "LayoutOrder", 0)
		if type(order) == "number" and order ~= 0 then
			table.insert(parts, "LayoutOrder=" .. tostring(order))
		end
	end
	local absPos = state.absPos or Vector2.new(0, 0)
	local absSize = state.absSize or Vector2.new(0, 0)
	table.insert(parts, string.format("AbsPosition=(%s, %s)", formatNumber(absPos.X), formatNumber(absPos.Y)))
	table.insert(
		parts,
		string.format("AbsoluteSize=(%s, %s)", formatNumber(absSize.X), formatNumber(absSize.Y))
	)
	local okAttrs, attrs = pcall(function()
		return state.real:GetAttributes()
	end)
	if okAttrs and type(attrs) == "table" then
		local keys: { string } = {}
		for key in pairs(attrs) do
			table.insert(keys, tostring(key))
		end
		table.sort(keys)
		if #keys > 0 then
			local attrParts: { string } = {}
			for _, key in ipairs(keys) do
				table.insert(attrParts, key .. "=" .. formatPropValue(attrs[key]))
			end
			table.insert(parts, "Attributes={" .. table.concat(attrParts, ", ") .. "}")
		end
	end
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
	local text = table.concat(lines, "\n")
	print(text)
	return text
end

local function resetMock()
	-- Reset per-service test knobs but keep existing instances and connections.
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
		pcall(function()
			guiService.SelectedObject = nil
		end)
	end
	httpFakes.RequestAsync = nil
	httpFakes.CreateWebStreamClient = nil
	textWidthHook = nil
	layoutOptions = {
		flexItems = false,
		cacheSizes = false,
	}
	sizeCache = {}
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
-- Instance constructor and environment
-- ---------------------------------------------------------------------------

local InstanceEnv: any = {}
function InstanceEnv.new(className: string, parent: any?): any
	local raw = rawInstance.new(className)
	local proxy = wrapInstance(raw)
	if parent ~= nil then
		proxy.Parent = parent
	end
	return proxy
end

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
env.task = taskShim
env.wait = taskShim.wait
env.spawn = taskShim.spawn
env.delay = taskShim.delay
env.Mock = Mock

local gameProxy = InstanceEnv.new("DataModel")
env.game = gameProxy

local function ensureService(name: string): any
	local ok, service = pcall(function()
		return gameProxy:GetService(name)
	end)
	if not ok or service == nil then
		return nil
	end
	env[name] = service
	return service
end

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
	ensureService(serviceName)
end

playersProxy = env.Players
local localPlayer = InstanceEnv.new("Player")
localPlayer.Name = "LocalPlayer"
localPlayer.Parent = playersProxy
localPlayerProxy = localPlayer
local playerGui = InstanceEnv.new("PlayerGui")
playerGui.Name = "PlayerGui"
playerGui.Parent = localPlayer
playersProxy.LocalPlayer = localPlayer

-- Ensure the workspace handle exists even if the service lookup failed.
if env.Workspace ~= nil then
	env.workspace = env.Workspace
else
	local workspace = InstanceEnv.new("Workspace")
	env.workspace = workspace
end

return env
