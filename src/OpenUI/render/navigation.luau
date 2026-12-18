--!strict
-- Console and touch navigation for AI-generated panels.
--
-- Every Roblox service and datatype constructor is read from `host` so this module runs under Lune
-- with fakes. A Roblox caller normally passes:
--
--   host = {
--     Instance = Instance, Color3 = Color3, UDim = UDim, UDim2 = UDim2, Vector2 = Vector2,
--     Enum = Enum, GuiService = GuiService, UserInputService = UserInputService,
--     ContextActionService = ContextActionService,
--   }

local Navigation = {}

export type Handle = {
	destroy: () -> (),
}

local BACK_PRIORITY = 3000
local MIN_TOUCH_SIZE = 44
local actionCounter = 0

Navigation.BACK_PRIORITY = BACK_PRIORITY
Navigation.MIN_TOUCH_SIZE = MIN_TOUCH_SIZE

local function hostValue(host: any, key: string): any
	if host ~= nil and host[key] ~= nil then
		return host[key]
	end
	local env = getfenv() :: any
	return env[key]
end

local function enumValue(host: any, enumType: string, item: string): any
	local enumTable = hostValue(host, "Enum")
	if enumTable ~= nil then
		local okType, enum = pcall(function()
			return enumTable[enumType]
		end)
		if okType and enum ~= nil then
			local okItem, value = pcall(function()
				return enum[item]
			end)
			if okItem and value ~= nil then
				return value
			end
		end
	end
	return item
end

-- Lowercase trailing name of an enum item, string, or fake enum value.
local function nameOf(value: any): string?
	if value == nil then
		return nil
	end
	if type(value) == "string" then
		return string.lower(value)
	end
	if type(value) == "table" then
		if type(value.Name) == "string" then
			return string.lower(value.Name)
		end
		return nil
	end
	local text = tostring(value)
	local last = string.match(text, "([%w_]+)$")
	if last ~= nil then
		return string.lower(last)
	end
	return nil
end

local function hostTable(host: any, key: string): any
	return hostValue(host, key)
end

local function makeColor3(host: any, r: number, g: number, b: number): any
	local Color3 = hostTable(host, "Color3")
	if Color3 ~= nil then
		local fromRGB = Color3.fromRGB
		if type(fromRGB) == "function" then
			return fromRGB(r, g, b)
		end
		local new = Color3.new
		if type(new) == "function" then
			return new(r / 255, g / 255, b / 255)
		end
	end
	return { R = r, G = g, B = b }
end

local function makeUDim(host: any, scale: number, offset: number): any
	local UDim = hostTable(host, "UDim")
	if UDim ~= nil then
		local new = UDim.new
		if type(new) == "function" then
			return new(scale, offset)
		end
	end
	return { Scale = scale, Offset = offset }
end

local function makeUDim2Scale(host: any, x: number, y: number): any
	local UDim2 = hostTable(host, "UDim2")
	if UDim2 ~= nil then
		local fromScale = UDim2.fromScale
		if type(fromScale) == "function" then
			return fromScale(x, y)
		end
	end
	return { X = { Scale = x, Offset = 0 }, Y = { Scale = y, Offset = 0 } }
end

local function makeUDim2(host: any, xs: number, xo: number, ys: number, yo: number): any
	local UDim2 = hostTable(host, "UDim2")
	if UDim2 ~= nil then
		local new = UDim2.new
		if type(new) == "function" then
			return new(xs, xo, ys, yo)
		end
	end
	return { X = { Scale = xs, Offset = xo }, Y = { Scale = ys, Offset = yo } }
end

local function makeVector2(host: any, x: number, y: number): any
	local Vector2 = hostTable(host, "Vector2")
	if Vector2 ~= nil then
		local new = Vector2.new
		if type(new) == "function" then
			return new(x, y)
		end
	end
	return { X = x, Y = y }
end

local function isA(inst: any, className: string): boolean
	if inst == nil then
		return false
	end
	if type(inst.IsA) == "function" then
		local ok, result = pcall(inst.IsA, inst, className)
		if ok and result == true then
			return true
		end
	end
	local actual = inst.ClassName
	if actual == className then
		return true
	end
	if className == "GuiButton" and (actual == "TextButton" or actual == "ImageButton") then
		return true
	end
	return false
end

local function isDescendantOf(inst: any, ancestor: any): boolean
	if inst == nil then
		return false
	end
	if inst == ancestor then
		return true
	end
	if type(inst.IsDescendantOf) == "function" then
		local ok, result = pcall(inst.IsDescendantOf, inst, ancestor)
		if ok and result == true then
			return true
		end
	end
	local current = inst
	local depth = 0
	while current ~= nil and depth < 10000 do
		if current == ancestor then
			return true
		end
		current = current.Parent
		depth += 1
	end
	return false
end

local function connect(signal: any, callback: (...any) -> ()): any
	if signal == nil then
		return nil
	end
	local okType, connectFn = pcall(function()
		return signal.Connect
	end)
	if not okType or type(connectFn) ~= "function" then
		return nil
	end
	local ok, connection = pcall(connectFn, signal, callback)
	if ok then
		return connection
	end
	return nil
end

local function disconnect(connection: any)
	if connection == nil then
		return
	end
	local kind = type(connection)
	if kind ~= "table" and kind ~= "userdata" then
		return
	end
	local okType, disconnectFn = pcall(function()
		return connection.Disconnect
	end)
	if okType and type(disconnectFn) == "function" then
		pcall(disconnectFn, connection)
		return
	end
	local okLower, lowerFn = pcall(function()
		return connection.disconnect
	end)
	if okLower and type(lowerFn) == "function" then
		pcall(lowerFn, connection)
	end
end

local function platformFromPreferred(value: any): string?
	local name = nameOf(value)
	if name == "gamepad" then
		return "gamepad"
	elseif name == "touch" then
		return "touch"
	elseif
		name == "keyboardandmouse"
		or name == "keyboard"
		or name == "mouse"
		or name == "mouseandkeyboard"
	then
		return "mouse"
	end
	return nil
end

local function platformFromInputType(value: any): string?
	local name = nameOf(value)
	if name == nil then
		return nil
	end
	if string.find(name, "gamepad", 1, true) ~= nil then
		return "gamepad"
	elseif name == "touch" then
		return "touch"
	elseif name == "keyboard" or string.find(name, "mouse", 1, true) ~= nil then
		return "mouse"
	end
	return nil
end

-- "gamepad" | "touch" | "mouse", preferring UserInputService.PreferredInput when it exists.
function Navigation.detectPlatform(host: any): string
	if host == nil then
		return "mouse"
	end
	local userInputService = host.UserInputService
	if userInputService == nil then
		return "mouse"
	end
	local preferred = userInputService.PreferredInput
	if preferred ~= nil then
		local detected = platformFromPreferred(preferred)
		if detected ~= nil then
			return detected
		end
	end
	if userInputService.GamepadEnabled == true then
		return "gamepad"
	end
	if userInputService.TouchEnabled == true then
		return "touch"
	end
	return "mouse"
end

-- Calls `callback(platform)` whenever the preferred input platform changes. Returns a disconnect.
function Navigation.watchPlatform(host: any, callback: (string) -> ()): () -> ()
	if host == nil then
		return function() end
	end
	local userInputService = host.UserInputService
	if userInputService == nil then
		return function() end
	end
	local connections: { any } = {}
	local current = Navigation.detectPlatform(host)
	local disconnected = false

	local function resolvePlatform(inputType: any?): string?
		if inputType ~= nil then
			local fromType = platformFromInputType(inputType)
			if fromType ~= nil then
				return fromType
			end
		end
		local preferred = userInputService.PreferredInput
		if preferred ~= nil then
			local fromPreferred = platformFromPreferred(preferred)
			if fromPreferred ~= nil then
				return fromPreferred
			end
		end
		return Navigation.detectPlatform(host)
	end

	local function update(inputType: any?)
		if disconnected then
			return
		end
		local nextPlatform = resolvePlatform(inputType)
		if nextPlatform ~= nil and nextPlatform ~= current then
			current = nextPlatform
			callback(nextPlatform)
		end
	end

	local function add(connection: any)
		if connection ~= nil then
			table.insert(connections, connection)
		end
	end

	if type(userInputService.GetPropertyChangedSignal) == "function" then
		local ok, signal =
			pcall(userInputService.GetPropertyChangedSignal, userInputService, "PreferredInput")
		if ok and signal ~= nil then
			add(connect(signal, function()
				update(nil)
			end))
		end
	end
	local lastInputSignal = userInputService.LastInputTypeChanged
	if lastInputSignal ~= nil then
		add(connect(lastInputSignal, function(inputType)
			update(inputType)
		end))
	end

	return function()
		if disconnected then
			return
		end
		disconnected = true
		for _, connection in connections do
			disconnect(connection)
		end
		table.clear(connections)
	end
end

local function tableField(value: any, key: string): any
	if type(value) ~= "table" then
		return nil
	end
	return value[key]
end

local function resolveAccent(host: any, theme: any): any
	-- The focus ring follows P.focusColor: color.focus, else the text colour.
	local colorTable = tableField(theme, "color")
	local focus = tableField(colorTable, "focus") or tableField(colorTable, "text")
	if focus ~= nil then
		return focus
	end
	local colors = tableField(theme, "colors")
	local accent = tableField(colors, "accent")
	if accent ~= nil then
		return accent
	end
	accent = tableField(theme, "accent")
	if accent ~= nil then
		return accent
	end
	local color = tableField(theme, "color")
	accent = tableField(color, "accent")
	if accent ~= nil then
		return accent
	end
	local tone = tableField(theme, "tone")
	local primary = tableField(tone, "primary")
	local fill = tableField(primary, "fill")
	if fill ~= nil then
		return fill
	end
	return makeColor3(host, 37, 99, 235)
end

local function resolveRadius(theme: any): number
	local radius = tableField(theme, "radius")
	if type(radius) == "number" then
		return radius
	end
	local md = tableField(radius, "md")
	if type(md) == "number" then
		return md
	end
	local lg = tableField(radius, "lg")
	if type(lg) == "number" then
		return lg
	end
	local sm = tableField(radius, "sm")
	if type(sm) == "number" then
		return sm
	end
	return 12
end

local function resolveStrokeThickness(theme: any): number
	local stroke = tableField(theme, "stroke")
	local thick = tableField(stroke, "thick")
	if type(thick) == "number" then
		return thick
	end
	local thin = tableField(stroke, "thin")
	if type(thin) == "number" then
		return thin
	end
	return 3
end

local function buildSelectionImage(host: any, theme: any): any
	local Instance = hostValue(host, "Instance")
	if Instance == nil then
		return nil
	end
	local image = Instance.new("Frame")
	image.Name = "SelectionHighlight"
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	-- The ring sits just outside the control, on the panel behind it, so it reads on filled
	-- buttons whatever their colour (like a focus offset on the web).
	local thickness = resolveStrokeThickness(theme)
	local offset = thickness + 1
	image.Size = makeUDim2(host, 1, offset * 2, 1, offset * 2)
	image.Position = makeUDim2(host, 0, -offset, 0, -offset)
	image.Active = false

	local stroke = Instance.new("UIStroke")
	stroke.Color = resolveAccent(host, theme)
	stroke.Thickness = thickness
	stroke.ApplyStrokeMode = enumValue(host, "ApplyStrokeMode", "Border")
	stroke.Parent = image

	local corner = Instance.new("UICorner")
	corner.CornerRadius = makeUDim(host, 0, resolveRadius(theme) + offset)
	corner.Parent = image
	return image
end

local function findChildOfClass(inst: any, className: string): any
	if inst == nil then
		return nil
	end
	if type(inst.FindFirstChildOfClass) == "function" then
		local ok, child = pcall(inst.FindFirstChildOfClass, inst, className)
		if ok and child ~= nil then
			return child
		end
	end
	if type(inst.GetChildren) == "function" then
		local ok, children = pcall(inst.GetChildren, inst)
		if ok and type(children) == "table" then
			for _, child in children do
				if isA(child, className) then
					return child
				end
			end
		end
	end
	return nil
end

local function ensureTouchTarget(host: any, inst: any)
	if inst == nil then
		return
	end
	if not isA(inst, "GuiButton") and not isA(inst, "TextBox") then
		return
	end
	local absolute = inst.AbsoluteSize
	if absolute == nil then
		return
	end
	local x = absolute.X
	local y = absolute.Y
	if type(x) ~= "number" or type(y) ~= "number" then
		return
	end
	if x >= MIN_TOUCH_SIZE and y >= MIN_TOUCH_SIZE then
		return
	end
	local constraint = findChildOfClass(inst, "UISizeConstraint")
	if constraint == nil then
		local Instance = hostValue(host, "Instance")
		if Instance == nil then
			return
		end
		constraint = Instance.new("UISizeConstraint")
		constraint.MinSize = makeVector2(host, MIN_TOUCH_SIZE, MIN_TOUCH_SIZE)
		constraint.Parent = inst
		return
	end
	local minSize = constraint.MinSize
	local currentX = if minSize ~= nil and type(minSize.X) == "number" then minSize.X else 0
	local currentY = if minSize ~= nil and type(minSize.Y) == "number" then minSize.Y else 0
	local nextX = math.max(currentX, MIN_TOUCH_SIZE)
	local nextY = math.max(currentY, MIN_TOUCH_SIZE)
	if minSize == nil or nextX ~= currentX or nextY ~= currentY then
		constraint.MinSize = makeVector2(host, nextX, nextY)
	end
end

local function processTree(root: any, process: (any) -> ())
	if root == nil then
		return
	end
	process(root)
	if type(root.GetDescendants) == "function" then
		local ok, descendants = pcall(root.GetDescendants, root)
		if ok and type(descendants) == "table" then
			for _, descendant in descendants do
				process(descendant)
			end
		end
	end
end

-- Makes a rendered panel usable with gamepad navigation, touch targets, and back/escape.
function Navigation.attach(root: any, opts: any): Handle
	opts = opts or {}
	local host = opts.host or {}
	local theme = opts.theme
	local onBack = opts.onBack
	local guiService = host.GuiService
	local contextActionService = host.ContextActionService

	local platform = Navigation.detectPlatform(host)
	local selectionImage = buildSelectionImage(host, theme)
	local connections: { any } = {}
	local destroyed = false
	local selectedOnce = false
	local hasSelectable = false

	root.SelectionGroup = true
	local stop = enumValue(host, "SelectionBehavior", "Stop")
	root.SelectionBehaviorUp = stop
	root.SelectionBehaviorDown = stop
	root.SelectionBehaviorLeft = stop
	root.SelectionBehaviorRight = stop

	local function selectForGamepad()
		if destroyed or platform ~= "gamepad" or not hasSelectable or selectedOnce then
			return
		end
		if guiService == nil then
			return
		end
		selectedOnce = true
		local selected = guiService.SelectedObject
		if isDescendantOf(selected, root) then
			return
		end
		if type(guiService.Select) == "function" then
			guiService:Select(root)
		else
			guiService.SelectedObject = root
		end
	end

	local function processSelectable(inst: any)
		if destroyed or inst == nil then
			return
		end
		local selectable = (isA(inst, "GuiButton") or isA(inst, "TextBox")) and inst.Selectable ~= false
		if selectable then
			hasSelectable = true
			if selectionImage ~= nil and inst.SelectionImageObject ~= selectionImage then
				inst.SelectionImageObject = selectionImage
			end
			selectForGamepad()
		end
		if platform == "touch" then
			ensureTouchTarget(host, inst)
		end
	end

	local addedConnection = connect(root.DescendantAdded, function(descendant)
		if destroyed then
			return
		end
		processTree(descendant, processSelectable)
	end)
	if addedConnection ~= nil then
		table.insert(connections, addedConnection)
	end

	local disconnectPlatform = Navigation.watchPlatform(host, function(nextPlatform)
		if destroyed then
			return
		end
		platform = nextPlatform
		if platform == "gamepad" then
			selectForGamepad()
		elseif platform == "touch" then
			processTree(root, function(inst)
				if not destroyed then
					ensureTouchTarget(host, inst)
				end
			end)
		end
	end)

	processTree(root, processSelectable)

	local passResult = enumValue(host, "ContextActionResult", "Pass")
	local sinkResult = enumValue(host, "ContextActionResult", "Sink")
	local beginState = enumValue(host, "UserInputState", "Begin")
	local buttonB = enumValue(host, "KeyCode", "ButtonB")
	local escape = enumValue(host, "KeyCode", "Escape")

	local function isVisible(): boolean
		return root ~= nil and root.Visible ~= false
	end

	local function handleBack(_actionName: any, inputState: any, _inputObject: any): any
		if not isVisible() then
			return passResult
		end
		local isBegin = inputState == beginState or nameOf(inputState) == "begin"
		if isBegin and type(onBack) == "function" then
			onBack()
		end
		return sinkResult
	end

	actionCounter += 1
	local actionName = "OpenUI_Navigation_Back_" .. tostring(actionCounter)
	local boundAction = false
	if contextActionService ~= nil and type(contextActionService.BindActionAtPriority) == "function" then
		contextActionService:BindActionAtPriority(
			actionName,
			handleBack,
			false,
			BACK_PRIORITY,
			buttonB,
			escape
		)
		boundAction = true
	elseif contextActionService ~= nil and type(contextActionService.BindAction) == "function" then
		contextActionService:BindAction(actionName, handleBack, false, buttonB, escape)
		boundAction = true
	end

	local function destroy()
		if destroyed then
			return
		end
		destroyed = true
		for _, connection in connections do
			disconnect(connection)
		end
		table.clear(connections)
		if disconnectPlatform ~= nil then
			disconnectPlatform()
		end
		if
			boundAction
			and contextActionService ~= nil
			and type(contextActionService.UnbindAction) == "function"
		then
			pcall(contextActionService.UnbindAction, contextActionService, actionName)
		end
		if guiService ~= nil and isDescendantOf(guiService.SelectedObject, root) then
			guiService.SelectedObject = nil
		end
	end

	return { destroy = destroy }
end

return Navigation
