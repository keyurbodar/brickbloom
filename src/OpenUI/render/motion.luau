--!strict
-- Motion: calm, streamed UI motion for Brickbloom.
--
-- Design rules:
--   enter     fade from transparency +1 and move 6px up, 0.18s Quint Out; sibling stagger
--             0.03s, capped at 0.15s total. Never animates on keyboard/gamepad navigation.
--   press     UIScale 0.96 down in 0.08s, back to 1 in 0.14s Quint Out; interruptible.
--   count-up  metrics count in over 0.4s Quad Out and land on the exact formatted value.
--   exit      none; removal is instant.
--   Reduced Motion: enter is a 0.12s fade only (no movement), press feedback is disabled,
--                  and count-up jumps straight to the final value.
--
-- Services are injected through `host`:
--   { TweenService, GuiService, TweenInfo = TweenInfo.new-like constructor, clock }
-- Optional extras used when present: `theme` (for duration tokens), `Instance`, `task`.

local Motion = {}

export type Host = {
	TweenService: any?,
	GuiService: any?,
	TweenInfo: any?,
	clock: any?,
	theme: any?,
	Instance: any?,
	task: any?,
	[string]: any,
}

export type EnterProps = {
	from: { [string]: any },
	info: any,
}

local DEFAULTS = {
	enter = 0.18,
	pressDown = 0.08,
	pressUp = 0.14,
	countUp = 0.4,
	reducedFade = 0.12,
	stagger = 0.03,
	staggerCap = 0.15,
}

local function global(name: string): any
	local env: any = getfenv()
	return env[name]
end

local function enumItem(enumName: string, itemName: string): any
	local en = global("Enum")
	if en ~= nil then
		local okGroup, group = pcall(function()
			return en[enumName]
		end)
		if okGroup and group ~= nil then
			local okItem, item = pcall(function()
				return group[itemName]
			end)
			if okItem and item ~= nil then
				return item
			end
		end
	end
	return itemName
end

local function tokenTime(token: any): number?
	if type(token) == "number" then
		return token
	end
	if token ~= nil then
		local ok, value = pcall(function()
			return (token :: any).Time
		end)
		if ok and type(value) == "number" then
			return value
		end
	end
	return nil
end

local function duration(theme: any, names: { string }, fallback: number): number
	if type(theme) ~= "table" then
		return fallback
	end
	local motion = (theme :: any).motion
	if type(motion) ~= "table" then
		return fallback
	end
	for _, name in names do
		local value = tokenTime((motion :: any)[name])
		if value ~= nil then
			return value
		end
	end
	return fallback
end

local function makeInfo(
	host: Host?,
	seconds: number,
	easingStyle: any,
	easingDirection: any,
	delay: number?
): any
	local delayTime = delay or 0
	local ctor: any = if type(host) == "table" then (host :: any).TweenInfo else nil
	local info: any = nil
	if type(ctor) == "function" then
		local ok, created = pcall(ctor, seconds, easingStyle, easingDirection, 0, false, delayTime)
		if ok then
			info = created
		end
	elseif ctor ~= nil then
		local newFn: any = nil
		pcall(function()
			newFn = (ctor :: any).new
		end)
		if type(newFn) == "function" then
			local ok, created = pcall(newFn, seconds, easingStyle, easingDirection, 0, false, delayTime)
			if ok then
				info = created
			end
		end
	end
	if info == nil then
		local fallbackCtor = global("TweenInfo")
		local newFn: any = nil
		if fallbackCtor ~= nil then
			pcall(function()
				if type(fallbackCtor) == "function" then
					newFn = fallbackCtor
				else
					newFn = (fallbackCtor :: any).new
				end
			end)
		end
		if type(newFn) == "function" then
			local ok, created = pcall(newFn, seconds, easingStyle, easingDirection, 0, false, delayTime)
			if ok then
				info = created
			end
		end
	end
	if info == nil then
		info = {
			Time = seconds,
			EasingStyle = easingStyle,
			EasingDirection = easingDirection,
			RepeatCount = 0,
			Reverses = false,
			DelayTime = delayTime,
		}
	end
	return info
end

local function offsetPosition(x: number, y: number): any
	local udim2: any = global("UDim2")
	if udim2 ~= nil then
		local fromOffset: any = udim2.fromOffset
		if type(fromOffset) == "function" then
			local ok, position = pcall(function()
				return (fromOffset :: any)(x, y)
			end)
			if ok and position ~= nil then
				return position
			end
		end
	end
	return {
		X = { Scale = 0, Offset = x },
		Y = { Scale = 0, Offset = y },
	}
end

local function cancelTween(tween: any)
	if tween ~= nil then
		local ok = pcall(function()
			tween:Cancel()
		end)
		if not ok then
			pcall(function()
				(tween :: any).Cancel(tween)
			end)
		end
	end
end

local function playTween(
	host: Host?,
	target: any,
	info: any,
	goals: { [string]: any },
	onCompleted: (() -> ())?
): any
	local tweens: any = if type(host) == "table" then (host :: any).TweenService else nil
	if tweens == nil then
		return nil
	end
	local tween: any = nil
	local okCreate = pcall(function()
		tween = tweens:Create(target, info, goals)
	end)
	if not okCreate or tween == nil then
		local okCreate2, created = pcall(function()
			return tweens.Create(tweens, target, info, goals)
		end)
		if okCreate2 then
			tween = created
		end
	end
	if tween == nil then
		return nil
	end
	if onCompleted ~= nil then
		local completedSignal: any = nil
		pcall(function()
			completedSignal = tween.Completed
		end)
		if completedSignal ~= nil then
			local okConnect = pcall(function()
				completedSignal:Connect(onCompleted)
			end)
			if not okConnect then
				pcall(function()
					completedSignal.Connect(completedSignal, onCompleted)
				end)
			end
		end
	end
	local okPlay = pcall(function()
		tween:Play()
	end)
	if not okPlay then
		pcall(function()
			tween.Play(tween)
		end)
	end
	return tween
end

local scaleCache: any = setmetatable({}, { __mode = "k" })
local countUpActive: any = setmetatable({}, { __mode = "k" })

local function findExistingScale(button: any): any
	local findClass: any = nil
	pcall(function()
		findClass = button.FindFirstChildOfClass
	end)
	if type(findClass) == "function" then
		local ok, found = pcall(function()
			return button:FindFirstChildOfClass("UIScale")
		end)
		if ok and found ~= nil then
			return found
		end
	end
	local findChild: any = nil
	pcall(function()
		findChild = button.FindFirstChild
	end)
	if type(findChild) == "function" then
		for _, name in { "PressScale", "UIScale", "MotionScale" } do
			local ok, found = pcall(function()
				return button:FindFirstChild(name)
			end)
			if ok and found ~= nil then
				return found
			end
		end
	end
	local children: any = nil
	pcall(function()
		local getChildren: any = button.GetChildren
		if type(getChildren) == "function" then
			children = (getChildren :: any)(button)
		else
			children = button.children
		end
	end)
	if type(children) == "table" then
		for _, child in children do
			if type(child) == "table" or type(child) == "userdata" then
				local okClass, class = pcall(function()
					return child.ClassName
				end)
				if okClass and class == "UIScale" then
					return child
				end
				local okName, name = pcall(function()
					return child.Name
				end)
				if okName and (name == "PressScale" or name == "UIScale" or name == "MotionScale") then
					return child
				end
			end
		end
	end
	return nil
end

local function createScale(button: any, host: Host?): any
	local api: any = nil
	if type(host) == "table" then
		local candidate = (host :: any).Instance
		if candidate ~= nil then
			local okNew, newFn = pcall(function()
				return candidate.new
			end)
			if okNew and type(newFn) == "function" then
				api = candidate
			end
		end
	end
	if api == nil then
		local candidate = global("Instance")
		if candidate ~= nil then
			local okNew, newFn = pcall(function()
				return candidate.new
			end)
			if okNew and type(newFn) == "function" then
				api = candidate
			end
		end
	end
	if api == nil then
		local candidate: any = nil
		pcall(function()
			candidate = button.Instance
		end)
		if candidate ~= nil then
			local okNew, newFn = pcall(function()
				return candidate.new
			end)
			if okNew and type(newFn) == "function" then
				api = candidate
			end
		end
	end
	local scale: any = nil
	if api ~= nil then
		local ok, created = pcall(function()
			return api.new("UIScale")
		end)
		if ok and created ~= nil then
			scale = created
		end
	end
	if scale == nil then
		scale = {
			ClassName = "UIScale",
			Name = "PressScale",
			Scale = 1,
		}
	end
	pcall(function()
		scale.Name = "PressScale"
	end)
	pcall(function()
		scale.Scale = 1
	end)
	pcall(function()
		scale.Parent = button
	end)
	local addChild: any = nil
	pcall(function()
		addChild = button.AddChild
	end)
	if type(addChild) == "function" then
		local ok = pcall(function()
			button:AddChild(scale)
		end)
		if not ok then
			pcall(function()
				(addChild :: any)(button, scale)
			end)
		end
	else
		local addChildLower: any = nil
		pcall(function()
			addChildLower = button.addChild
		end)
		if type(addChildLower) == "function" then
			local ok = pcall(function()
				button:addChild(scale)
			end)
			if not ok then
				pcall(function()
					(addChildLower :: any)(button, scale)
				end)
			end
		end
	end
	local okChildren, children = pcall(function()
		return button.children
	end)
	if okChildren and type(children) == "table" then
		local present = false
		for _, child in children do
			if child == scale then
				present = true
				break
			end
		end
		if not present then
			table.insert(children, scale)
		end
	end
	return scale
end

local function ensureScale(button: any, host: Host?): any
	local cached = scaleCache[button]
	if cached ~= nil then
		return cached
	end
	local scale = findExistingScale(button)
	if scale == nil then
		scale = createScale(button, host)
	end
	scaleCache[button] = scale
	return scale
end

local function connectSignal(button: any, name: string, handler: (...any) -> ()): any?
	local signal: any = nil
	local okSignal, found = pcall(function()
		return (button :: any)[name]
	end)
	if okSignal then
		signal = found
	end
	if signal == nil then
		return nil
	end
	local ok, connection = pcall(function()
		return signal:Connect(handler)
	end)
	if ok and connection ~= nil then
		return connection
	end
	local ok2, connection2 = pcall(function()
		return signal.Connect(signal, handler)
	end)
	if ok2 then
		return connection2
	end
	return nil
end

local function disconnectConnection(connection: any)
	local ok = pcall(function()
		connection:Disconnect()
	end)
	if not ok then
		pcall(function()
			connection.Disconnect(connection)
		end)
	end
end

local function isBlockedInput(input: any): boolean
	if type(input) ~= "table" and type(input) ~= "userdata" then
		return false
	end
	local userInputType: any = nil
	pcall(function()
		userInputType = (input :: any).UserInputType
	end)
	if userInputType ~= nil then
		local name = tostring(userInputType)
		local okName, enumName = pcall(function()
			return (userInputType :: any).Name
		end)
		if okName and type(enumName) == "string" then
			name = enumName
		end
		local lower = string.lower(name)
		if string.find(lower, "keyboard", 1, true) or string.find(lower, "gamepad", 1, true) then
			return true
		end
		if string.find(lower, "key", 1, true) and not string.find(lower, "unknown", 1, true) then
			return true
		end
	end
	local keyCode: any = nil
	pcall(function()
		keyCode = (input :: any).KeyCode
	end)
	if keyCode ~= nil then
		local name = tostring(keyCode)
		local okName, enumName = pcall(function()
			return (keyCode :: any).Name
		end)
		if okName and type(enumName) == "string" then
			name = enumName
		end
		local lower = string.lower(name)
		if
			lower ~= ""
			and not string.find(lower, "unknown", 1, true)
			and not string.find(lower, "none", 1, true)
		then
			return true
		end
	end
	return false
end

local function resolveClock(host: Host?): () -> number
	local clockService: any = if type(host) == "table" then (host :: any).clock else nil
	if type(clockService) == "function" then
		return function(): number
			local ok, value = pcall(clockService)
			if ok and type(value) == "number" then
				return value
			end
			return 0
		end
	end
	if clockService ~= nil then
		local fn: any = nil
		local owner: any = nil
		pcall(function()
			if type(clockService.now) == "function" then
				fn = clockService.now
				owner = clockService
			elseif type(clockService.getTime) == "function" then
				fn = clockService.getTime
				owner = clockService
			elseif type(clockService.clock) == "function" then
				fn = clockService.clock
				owner = clockService
			end
		end)
		if type(fn) == "function" then
			return function(): number
				local ok, value = pcall(fn, owner)
				if ok and type(value) == "number" then
					return value
				end
				return 0
			end
		end
	end
	local osLib = global("os")
	if type(osLib) == "table" and type(osLib.clock) == "function" then
		local clockFn: any = osLib.clock
		return function(): number
			return clockFn()
		end
	end
	return function(): number
		return 0
	end
end

local function resolveTask(host: Host?): any
	local taskLib: any = nil
	if type(host) == "table" then
		local ok, value = pcall(function()
			return (host :: any).task
		end)
		if ok then
			taskLib = value
		end
	end
	if taskLib == nil then
		taskLib = global("task")
	end
	return taskLib
end

local function quadOut(alpha: number): number
	local inverse = 1 - alpha
	return 1 - inverse * inverse
end

local function interpolate(fromValue: number, toValue: number, alpha: number): number
	return fromValue + (toValue - fromValue) * quadOut(alpha)
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

function Motion.reduced(host: Host?): boolean
	local guiService: any = if type(host) == "table" then (host :: any).GuiService else nil
	if guiService == nil then
		local gameService = global("game")
		if gameService ~= nil then
			pcall(function()
				guiService = gameService:GetService("GuiService")
			end)
		end
	end
	if guiService == nil then
		return false
	end
	local ok, value = pcall(function()
		return (guiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

function Motion.enterProps(theme: any, host: Host?, indexInFrame: number?): EnterProps
	local reduced = Motion.reduced(host)
	local index = if type(indexInFrame) == "number" and indexInFrame > 0 then indexInFrame else 0
	local staggerStep = duration(theme, { "stagger", "staggerStep" }, DEFAULTS.stagger)
	local staggerCap = duration(theme, { "staggerCap", "staggerMax" }, DEFAULTS.staggerCap)
	local delay = math.min(index * math.max(staggerStep, 0), math.max(staggerCap, 0))

	if reduced then
		local fadeTime = duration(theme, { "reducedFade", "reduced" }, DEFAULTS.reducedFade)
		return {
			from = {
				BackgroundTransparency = 1,
			},
			info = makeInfo(
				host,
				fadeTime,
				enumItem("EasingStyle", "Quad"),
				enumItem("EasingDirection", "Out"),
				delay
			),
		}
	end

	local enterTime = duration(theme, { "enter", "base" }, DEFAULTS.enter)
	return {
		from = {
			BackgroundTransparency = 1,
			Position = offsetPosition(0, 6),
		},
		info = makeInfo(
			host,
			enterTime,
			enumItem("EasingStyle", "Quint"),
			enumItem("EasingDirection", "Out"),
			delay
		),
	}
end

function Motion.press(button: any, host: Host?): () -> ()
	if button == nil then
		return function() end
	end
	local theme: any = if type(host) == "table" then (host :: any).theme else nil
	local scale = ensureScale(button, host)
	local downInfo = makeInfo(
		host,
		duration(theme, { "pressDown", "press", "down", "fast" }, DEFAULTS.pressDown),
		enumItem("EasingStyle", "Quad"),
		enumItem("EasingDirection", "Out"),
		0
	)
	local upInfo = makeInfo(
		host,
		duration(theme, { "pressUp", "release", "up" }, DEFAULTS.pressUp),
		enumItem("EasingStyle", "Quint"),
		enumItem("EasingDirection", "Out"),
		0
	)

	local currentTween: any = nil
	local pressed = false

	local function stopCurrent()
		if currentTween ~= nil then
			cancelTween(currentTween)
			currentTween = nil
		end
	end

	local function startTween(targetScale: number, info: any)
		stopCurrent()
		local holder: { tween: any } = { tween = nil }
		local tween = playTween(host, scale, info, { Scale = targetScale }, function()
			if currentTween ~= nil and currentTween == holder.tween then
				currentTween = nil
				holder.tween = nil
			end
		end)
		holder.tween = tween
		currentTween = tween
	end

	local function disabled(): boolean
		if Motion.reduced(host) then
			return true
		end
		local active: any = nil
		local ok = pcall(function()
			active = (button :: any).Active
		end)
		return ok and active == false
	end

	local function onInputBegan(input: any)
		if disabled() or isBlockedInput(input) then
			return
		end
		pressed = true
		startTween(0.96, downInfo)
	end

	local function onInputEnded(input: any)
		if not pressed then
			return
		end
		pressed = false
		if Motion.reduced(host) then
			stopCurrent()
			pcall(function()
				scale.Scale = 1
			end)
			return
		end
		if isBlockedInput(input) then
			return
		end
		startTween(1, upInfo)
	end

	local function onActivated(input: any)
		if not pressed then
			return
		end
		pressed = false
		if Motion.reduced(host) then
			stopCurrent()
			pcall(function()
				scale.Scale = 1
			end)
			return
		end
		if isBlockedInput(input) then
			return
		end
		startTween(1, upInfo)
	end

	local connections: { any } = {}
	local function addConnection(name: string, handler: (...any) -> ())
		local connection = connectSignal(button, name, handler)
		if connection ~= nil then
			table.insert(connections, connection)
		end
	end
	addConnection("InputBegan", onInputBegan)
	addConnection("InputEnded", onInputEnded)
	addConnection("Activated", onActivated)

	return function()
		for _, connection in connections do
			disconnectConnection(connection)
		end
		connections = {}
	end
end

function Motion.countUp(
	label: any,
	fromValue: number,
	toValue: number,
	format: ((number) -> string)?,
	host: Host?
): () -> ()
	local fromNumber = tonumber(fromValue) or 0
	local toNumber = tonumber(toValue) or 0

	local function formatter(value: number): string
		if type(format) == "function" then
			local ok, text = pcall(format, value)
			if ok and text ~= nil then
				return tostring(text)
			end
		end
		return tostring(value)
	end

	local function apply(value: number)
		if label == nil then
			return
		end
		local text = formatter(value)
		pcall(function()
			(label :: any).Text = text
		end)
	end

	local previous: any = nil
	if label ~= nil then
		previous = countUpActive[label]
	end
	if type(previous) == "function" then
		pcall(previous)
	end

	local cancelled = false
	local function cancel()
		cancelled = true
		if label ~= nil and countUpActive[label] == cancel then
			countUpActive[label] = nil
		end
	end

	if label ~= nil then
		countUpActive[label] = cancel
	end

	if fromNumber == toNumber or Motion.reduced(host) or label == nil then
		apply(toNumber)
		cancel()
		return cancel
	end

	local theme: any = if type(host) == "table" then (host :: any).theme else nil
	local seconds = duration(theme, { "countUp", "metric" }, DEFAULTS.countUp)
	if seconds <= 0 then
		apply(toNumber)
		cancel()
		return cancel
	end

	local clock = resolveClock(host)
	local started = clock()
	apply(fromNumber)

	local taskLib: any = resolveTask(host)
	local spawnFn: any = if type(taskLib) == "table" then taskLib.spawn else nil
	local waitFn: any = if type(taskLib) == "table" then taskLib.wait else nil
	if type(spawnFn) == "function" and type(waitFn) == "function" then
		local spawn: any = spawnFn
		local wait: any = waitFn
		spawn(function()
			local previousTime = started
			local stalled = 0
			while not cancelled do
				if Motion.reduced(host) then
					apply(toNumber)
					cancel()
					break
				end
				local now = clock()
				local elapsed = now - started
				if elapsed >= seconds then
					apply(toNumber)
					cancel()
					break
				end
				local alpha = math.clamp(elapsed / seconds, 0, 1)
				if alpha > 0 then
					apply(interpolate(fromNumber, toNumber, alpha))
				end
				if now <= previousTime then
					stalled += 1
					if stalled >= 3 then
						apply(toNumber)
						cancel()
						break
					end
				else
					stalled = 0
				end
				previousTime = now
				wait()
			end
		end)
		return cancel
	end

	-- Without a running scheduler (e.g. deterministic Lune tests), advance while the
	-- injected clock moves; a clock that does not advance jumps to the exact final value.
	local previousTime = started
	local guard = 0
	while not cancelled and guard < 10000 do
		guard += 1
		if Motion.reduced(host) then
			apply(toNumber)
			cancel()
			break
		end
		local now = clock()
		local elapsed = now - started
		if elapsed <= 0 then
			break
		end
		local alpha = math.clamp(elapsed / seconds, 0, 1)
		if alpha >= 1 then
			apply(toNumber)
			cancel()
			break
		end
		apply(interpolate(fromNumber, toNumber, alpha))
		if now <= previousTime then
			break
		end
		previousTime = now
	end
	if not cancelled then
		apply(toNumber)
		cancel()
	end
	return cancel
end

return Motion
