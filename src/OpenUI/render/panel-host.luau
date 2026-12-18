--!strict
-- Places AI answers on screen without fighting the game's HUD.
--
-- On desktop/console the answer lives in a right side sheet; on phones (or any viewport
-- narrower than 700px) it becomes a bottom sheet with a drag handle. Safe areas are
-- handled by the ScreenGui (CoreUISafeInsets) and the sheet stays inside that area.
--
--   local host = OpenUI.PanelHost.new({ host = services, theme = OpenUI.Themes.fantasy })
--   local client = OpenUI.Client.new({
--       onAnswer = function(id)
--           local parent = host:open(id)
--           local session = OpenUI.Session.new({ parent = parent, library = OpenUI.library, theme = theme })
--           host:track(id, function() session:destroy() end)
--           return session
--       end,
--   })
--   host:setStreaming(id, true) -- false when the stream finishes
--
-- `host` may carry Instance, Players or PlayerGui, GuiService, Workspace, Camera,
-- TweenService, UserInputService, ContextActionService, Enum, UDim, UDim2, Vector2,
-- Color3 and TweenInfo. Missing entries fall back to globals / game:GetService.

local Navigation = require("./navigation")
local Icon = require("../components/icon")

local PanelHost = {}
PanelHost.__index = PanelHost

export type Options = {
	host: { [string]: any }?,
	theme: any,
	platform: (string | { [string]: any })?,
	maxHistory: number?,
	onClose: (() -> ())?,
	displayOrder: number?,
}

local SLIDE_TIME = 0.18
local HEADER_BUTTON = 48
local SIDE_MIN_WIDTH = 360
local SIDE_MAX_WIDTH = 440
local SIDE_MARGIN = 12
local BOTTOM_MARGIN = 6
local BOTTOM_WIDTH_MARGIN = 12
local BOTTOM_MAX_HEIGHT_SCALE = 0.62
local NARROW_WIDTH = 700

local function clamp(value: number, minValue: number, maxValue: number): number
	if value < minValue then
		return minValue
	elseif value > maxValue then
		return maxValue
	end
	return value
end

local function hostValue(host: any, key: string): any
	if host ~= nil and host[key] ~= nil then
		return host[key]
	end
	local env = getfenv() :: any
	return env[key]
end

local function getService(host: any, serviceName: string, hostKeys: { string }): any
	if host ~= nil then
		for _, key in hostKeys do
			if host[key] ~= nil then
				return host[key]
			end
		end
	end
	local env = getfenv() :: any
	for _, key in hostKeys do
		if env[key] ~= nil then
			return env[key]
		end
	end
	local gameObject = hostValue(host, "game")
	if gameObject == nil then
		gameObject = env.game
	end
	if gameObject ~= nil and type(gameObject.GetService) == "function" then
		local ok, service = pcall(gameObject.GetService, gameObject, serviceName)
		if ok then
			return service
		end
	end
	return nil
end

local function getPath(root: any, path: { string }): any
	local current = root
	for _, key in path do
		if type(current) ~= "table" then
			return nil
		end
		current = current[key]
		if current == nil then
			return nil
		end
	end
	return current
end

local function numberToken(theme: any, path: { string }, fallback: number): number
	local value = getPath(theme, path)
	if type(value) == "number" then
		return value
	end
	return fallback
end

local function resolveRadius(theme: any): number
	local direct = getPath(theme, { "radius" })
	if type(direct) == "number" then
		return direct
	end
	for _, key in { "lg", "md", "sm" } do
		local value = getPath(theme, { "radius", key })
		if type(value) == "number" then
			return value
		end
	end
	return 14
end

local function resolvePadding(theme: any): number
	local value = getPath(theme, { "space", "md" })
	if type(value) == "number" then
		return value
	end
	local lg = getPath(theme, { "space", "lg" })
	if type(lg) == "number" then
		return lg
	end
	return 12
end

local function resolveStrokeThickness(theme: any): number
	for _, key in { "thin", "thick" } do
		local value = getPath(theme, { "stroke", key })
		if type(value) == "number" then
			return value
		end
	end
	return 2
end

local function readProp(inst: any, prop: string, fallback: any?): any
	if inst == nil then
		return fallback
	end
	local ok, value = pcall(function()
		return inst[prop]
	end)
	if ok and value ~= nil then
		return value
	end
	return fallback
end

local function trySet(inst: any, prop: string, value: any): boolean
	if inst == nil then
		return false
	end
	local ok = pcall(function()
		inst[prop] = value
	end)
	return ok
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

local function getSignal(inst: any, eventName: string): any
	if inst == nil then
		return nil
	end
	local ok, signal = pcall(function()
		return inst[eventName]
	end)
	if ok then
		return signal
	end
	return nil
end

local function getPropertySignal(inst: any, prop: string): any
	if inst == nil then
		return nil
	end
	local ok, signal = pcall(function()
		return inst:GetPropertyChangedSignal(prop)
	end)
	if ok then
		return signal
	end
	return nil
end

local function normalizePlatform(value: any): string?
	if value == nil then
		return nil
	end
	if type(value) == "string" then
		local lower = string.lower(value)
		if string.find(lower, "touch", 1, true) ~= nil then
			return "touch"
		elseif string.find(lower, "gamepad", 1, true) ~= nil then
			return "gamepad"
		elseif
			string.find(lower, "mouse", 1, true) ~= nil or string.find(lower, "keyboard", 1, true) ~= nil
		then
			return "mouse"
		end
		return lower
	end
	if type(value) == "table" then
		if value.touch == true then
			return "touch"
		elseif value.gamepad == true then
			return "gamepad"
		elseif value.mouse == true then
			return "mouse"
		end
		local fromName = normalizePlatform(value.name)
		if fromName ~= nil then
			return fromName
		end
	end
	return nil
end

local function readNumber(value: any, key: string): number?
	if value == nil then
		return nil
	end
	local ok, raw = pcall(function()
		return value[key]
	end)
	if ok and type(raw) == "number" then
		return raw
	end
	return nil
end

-- Navigation attaches a DescendantAdded listener to its root. Lune's real Instance
-- host does not expose signals, so fall back to a forwarding proxy in that environment.
local function navigationRoot(target: any): any
	local ok = pcall(function()
		return target.DescendantAdded
	end)
	if ok then
		return target
	end
	local descendantAdded: any = {}
	function descendantAdded:Connect(_fn: any)
		local connection = { Connected = true }
		function connection:Disconnect()
			self.Connected = false
		end
		return connection
	end
	local proxy: any = {}
	setmetatable(proxy, {
		__index = function(_, key: string): any
			if key == "DescendantAdded" then
				return descendantAdded
			end
			local okRead, value = pcall(function()
				return target[key]
			end)
			if not okRead then
				return nil
			end
			if type(value) == "function" then
				local fn: any = value
				return function(_self: any, ...: any): any
					return fn(target, ...)
				end
			end
			return value
		end,
		__newindex = function(_, key: string, value: any)
			target[key] = value
		end,
	})
	return proxy
end

function PanelHost.new(options: Options): any
	assert(type(options) == "table", "PanelHost.new requires an options table")
	local self = setmetatable({}, PanelHost) :: any
	local host: any = options.host or {}
	self.host = host
	self.theme = options.theme or {}
	self.maxHistory = math.max(1, math.floor(tonumber(options.maxHistory) or 5))
	self.displayOrder = tonumber(options.displayOrder)
		or tonumber(host.displayOrder)
		or tonumber(host.DisplayOrder)
		or 10
	self.onClose = options.onClose
	self.destroyed = false
	self.isOpen = false
	self.entries = {} :: { any }
	self.index = 0
	self.cleanupById = {} :: { [string]: () -> () }
	self.streamingById = {} :: { [string]: boolean }
	self.connections = {} :: { any }
	self.tweens = {} :: { any }
	self.watchedCamera = nil :: any
	self.cameraConnection = nil :: any

	self.Instance = hostValue(host, "Instance")
	self.Enum = hostValue(host, "Enum")
	self.Color3 = hostValue(host, "Color3")
	self.UDim = hostValue(host, "UDim")
	self.UDim2 = hostValue(host, "UDim2")
	self.Vector2 = hostValue(host, "Vector2")
	self.TweenInfo = hostValue(host, "TweenInfo")
	self.guiService = getService(host, "GuiService", { "GuiService" })
	self.tweenService = getService(host, "TweenService", { "TweenService" })
	self.userInputService = getService(host, "UserInputService", { "UserInputService" })
	self.contextActionService = getService(host, "ContextActionService", { "ContextActionService" })
	self.players = getService(host, "Players", { "Players" })
	self.workspace = getService(host, "Workspace", { "Workspace", "workspace" })
	self.camera = host.Camera or host.CurrentCamera or readProp(self.workspace, "CurrentCamera")

	self.effectiveHost = {}
	for key, value in host do
		self.effectiveHost[key] = value
	end
	self.effectiveHost.Instance = self.Instance
	self.effectiveHost.Enum = self.Enum
	self.effectiveHost.Color3 = self.Color3
	self.effectiveHost.UDim = self.UDim
	self.effectiveHost.UDim2 = self.UDim2
	self.effectiveHost.Vector2 = self.Vector2
	self.effectiveHost.TweenInfo = self.TweenInfo
	self.effectiveHost.GuiService = self.guiService
	self.effectiveHost.TweenService = self.tweenService
	self.effectiveHost.UserInputService = self.userInputService
	self.effectiveHost.ContextActionService = self.contextActionService
	self.effectiveHost.Players = self.players
	self.effectiveHost.Workspace = self.workspace

	local playerGui = host.PlayerGui or host.ParentGui or host.playerGui
	if playerGui == nil and self.players ~= nil then
		if readProp(self.players, "ClassName") == "PlayerGui" then
			playerGui = self.players
		end
	end
	if playerGui == nil and self.players ~= nil then
		local localPlayer = readProp(self.players, "LocalPlayer")
		if localPlayer ~= nil then
			playerGui = readProp(localPlayer, "PlayerGui")
			if playerGui == nil and type(localPlayer.FindFirstChild) == "function" then
				local ok, child = pcall(localPlayer.FindFirstChild, localPlayer, "PlayerGui")
				if ok then
					playerGui = child
				end
			end
			if playerGui == nil and type(localPlayer.WaitForChild) == "function" then
				local ok, child = pcall(localPlayer.WaitForChild, localPlayer, "PlayerGui", 0)
				if ok then
					playerGui = child
				end
			end
		end
	end
	if playerGui == nil then
		error("[PanelHost] PlayerGui not found; pass host.PlayerGui or host.Players")
	end
	self.playerGui = playerGui
	self.platform = normalizePlatform(options.platform) or Navigation.detectPlatform(self.effectiveHost)

	self:_resolveTheme()
	self:_build()
	self:_watchViewport()
	self:_watchPlatform()
	self:_layout()

	-- Navigation handles gamepad focus, touch targets and the back action.
	local navRoot = navigationRoot(self.container)
	local ok, handle = pcall(Navigation.attach, navRoot, {
		host = self.effectiveHost,
		theme = self.theme,
		onBack = function()
			self:close()
		end,
	})
	if ok and handle ~= nil then
		self.navigation = handle
	end

	return self
end

function PanelHost._instance(self: any, className: string): any
	local InstanceCtor = self.Instance
	if InstanceCtor == nil then
		error("[PanelHost] Instance constructor not found")
	end
	return InstanceCtor.new(className)
end

function PanelHost._udim(self: any, scale: number, offset: number): any
	local UDimCtor = self.UDim
	if UDimCtor ~= nil then
		local ok, result = pcall(function()
			return UDimCtor.new(scale, offset)
		end)
		if ok then
			return result
		end
	end
	return { Scale = scale, Offset = offset }
end

function PanelHost._udim2(self: any, xs: number, xo: number, ys: number, yo: number): any
	local UDim2Ctor = self.UDim2
	if UDim2Ctor ~= nil then
		local ok, result = pcall(function()
			return UDim2Ctor.new(xs, xo, ys, yo)
		end)
		if ok then
			return result
		end
		if xo == 0 and yo == 0 then
			local okScale, scaled = pcall(function()
				return UDim2Ctor.fromScale(xs, ys)
			end)
			if okScale then
				return scaled
			end
		end
	end
	return { X = { Scale = xs, Offset = xo }, Y = { Scale = ys, Offset = yo } }
end

function PanelHost._udim2Offset(self: any, x: number, y: number): any
	local UDim2Ctor = self.UDim2
	if UDim2Ctor ~= nil then
		local ok, result = pcall(function()
			return UDim2Ctor.fromOffset(x, y)
		end)
		if ok then
			return result
		end
	end
	return self:_udim2(0, x, 0, y)
end

function PanelHost._vector2(self: any, x: number, y: number): any
	local Vector2Ctor = self.Vector2
	if Vector2Ctor ~= nil then
		local ok, result = pcall(function()
			return Vector2Ctor.new(x, y)
		end)
		if ok then
			return result
		end
	end
	return { X = x, Y = y }
end

function PanelHost._color3(self: any, r: number, g: number, b: number): any
	local Color3Ctor = self.Color3
	if Color3Ctor ~= nil then
		local okRGB, rgb = pcall(function()
			return Color3Ctor.fromRGB(r, g, b)
		end)
		if okRGB then
			return rgb
		end
		local okNew, color = pcall(function()
			return Color3Ctor.new(r / 255, g / 255, b / 255)
		end)
		if okNew then
			return color
		end
	end
	return { R = r / 255, G = g / 255, B = b / 255 }
end

function PanelHost._enum(self: any, enumType: string, item: string): any
	local EnumCtor = self.Enum
	if EnumCtor ~= nil then
		local okType, enum = pcall(function()
			return EnumCtor[enumType]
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

function PanelHost._colorToken(self: any, path: { string }, fallback: { number }): any
	local value = getPath(self.theme, path)
	if value ~= nil then
		return value
	end
	return self:_color3(fallback[1], fallback[2], fallback[3])
end

function PanelHost._resolveTheme(self: any)
	local theme = self.theme
	self.colors = {
		surface = self:_colorToken({ "color", "surface" }, { 27, 31, 42 }),
		surfaceAlt = self:_colorToken({ "color", "surfaceAlt" }, { 37, 43, 58 }),
		border = self:_colorToken({ "color", "border" }, { 15, 18, 27 }),
		text = self:_colorToken({ "color", "text" }, { 255, 255, 255 }),
		textMuted = self:_colorToken({ "color", "textMuted" }, { 184, 192, 212 }),
		shadow = getPath(theme, { "color", "shadow" }) or getPath(theme, { "shadow", "color" }),
		dot = getPath(theme, { "tone", "primary", "fill" })
			or self:_colorToken({ "color", "textMuted" }, { 37, 99, 235 }),
		handle = getPath(theme, { "color", "textMuted" })
			or self:_colorToken({ "color", "border" }, { 184, 192, 212 }),
	}
	self.radius = resolveRadius(theme)
	self.radiusSmall = numberToken(theme, { "radius", "md" }, math.max(8, self.radius - 4))
	self.radiusPill = numberToken(theme, { "radius", "pill" }, 999)
	self.strokeThickness = resolveStrokeThickness(theme)
	self.padding = resolvePadding(theme)
	self.gap = numberToken(theme, { "space", "xs" }, 4)
	self.handleSpace = numberToken(theme, { "space", "sm" }, 8)
	self.textButton = numberToken(theme, { "text", "lg" }, 22)
	self.textClose = numberToken(theme, { "text", "xl" }, 28)
	self.headingFont = getPath(theme, { "font", "heading" })
	self.bodyFont = getPath(theme, { "font", "body" })
	self.gradient = getPath(theme, { "gradient", "surface" })
end

function PanelHost._build(self: any)
	local screenGui = self:_instance("ScreenGui")
	screenGui.Name = "BrickbloomPanelHost"
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = self.displayOrder
	trySet(screenGui, "ScreenInsets", self:_enum("ScreenInsets", "CoreUISafeInsets"))
	trySet(screenGui, "SafeAreaCompatibility", self:_enum("SafeAreaCompatibility", "None"))
	trySet(screenGui, "IgnoreGuiInset", false)
	trySet(screenGui, "ClipToDeviceSafeArea", true)
	screenGui.ZIndexBehavior = self:_enum("ZIndexBehavior", "Sibling")
	screenGui.Parent = self.playerGui
	self.screenGui = screenGui

	if self.colors.shadow ~= nil then
		local shadow = self:_instance("Frame")
		shadow.Name = "Shadow"
		shadow.BackgroundColor3 = self.colors.shadow
		shadow.BackgroundTransparency = 0.5
		shadow.BorderSizePixel = 0
		shadow.Active = false
		shadow.Visible = false
		shadow.ZIndex = 0
		local shadowCorner = self:_instance("UICorner")
		shadowCorner.CornerRadius = self:_udim(0, self.radius)
		shadowCorner.Parent = shadow
		shadow.Parent = screenGui
		self.shadow = shadow
	end

	local container = self:_instance("Frame")
	container.Name = "Sheet"
	container.BackgroundColor3 = self.colors.surface
	container.BackgroundTransparency = 0
	container.BorderSizePixel = 0
	container.ClipsDescendants = true
	container.Visible = false
	container.Active = true
	container.ZIndex = 1
	if self.gradient ~= nil then
		local gradient = self:_instance("UIGradient")
		trySet(gradient, "Color", self.gradient)
		trySet(gradient, "Rotation", 90)
		gradient.Parent = container
	end
	local corner = self:_instance("UICorner")
	corner.CornerRadius = self:_udim(0, self.radius)
	corner.Parent = container
	local stroke = self:_instance("UIStroke")
	stroke.Color = self.colors.border
	stroke.Thickness = self.strokeThickness
	stroke.ApplyStrokeMode = self:_enum("ApplyStrokeMode", "Border")
	stroke.Parent = container
	container.Parent = screenGui
	self.container = container

	local dragHandle = self:_instance("Frame")
	dragHandle.Name = "DragHandle"
	dragHandle.BackgroundColor3 = self.colors.handle
	dragHandle.BackgroundTransparency = 0.35
	dragHandle.BorderSizePixel = 0
	dragHandle.Active = false
	dragHandle.Visible = false
	dragHandle.AnchorPoint = self:_vector2(0.5, 0)
	dragHandle.Position = self:_udim2(0.5, 0, 0, math.max(4, math.floor(self.padding * 0.5)))
	dragHandle.Size = self:_udim2Offset(44, math.max(4, self.gap))
	local handleCorner = self:_instance("UICorner")
	handleCorner.CornerRadius = self:_udim(0, self.radiusPill)
	handleCorner.Parent = dragHandle
	dragHandle.Parent = container
	self.dragHandle = dragHandle

	local header = self:_instance("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.AnchorPoint = self:_vector2(0, 0)
	header.Parent = container
	self.header = header

	local function styleButton(button: any, text: string, textSize: number)
		button.Text = text
		button.TextColor3 = self.colors.text
		button.TextSize = textSize
		button.BackgroundColor3 = self.colors.surfaceAlt
		button.BackgroundTransparency = 0
		button.BorderSizePixel = 0
		button.AutoButtonColor = false
		button.Active = true
		button.Selectable = true
		button.Size = self:_udim2Offset(HEADER_BUTTON, HEADER_BUTTON)
		if self.headingFont ~= nil then
			trySet(button, "FontFace", self.headingFont)
		end
		local buttonCorner = self:_instance("UICorner")
		buttonCorner.CornerRadius = self:_udim(0, self.radiusSmall)
		buttonCorner.Parent = button
		local buttonStroke = self:_instance("UIStroke")
		buttonStroke.Color = self.colors.border
		buttonStroke.Thickness = self.strokeThickness
		buttonStroke.ApplyStrokeMode = self:_enum("ApplyStrokeMode", "Border")
		buttonStroke.Parent = button
	end

	-- Swap the text glyph for the vector icon when the engine supports Path2D; the glyph stays
	-- as the fallback (and in Lune tests, where Path2DControlPoint does not exist).
	local function iconize(button: any, iconName: string)
		local ok, icon = pcall(function()
			return Icon.build(
				iconName,
				math.floor(HEADER_BUTTON * 0.5),
				self.colors.text,
				nil,
				function(className)
					return self:_instance(className)
				end
			)
		end)
		if not ok or icon == nil then
			return
		end
		icon.AnchorPoint = self:_vector2(0.5, 0.5)
		icon.Position = self:_udim2(0.5, 0, 0.5, 0)
		icon.Parent = button
		button.Text = ""
	end

	local backButton = self:_instance("TextButton")
	backButton.Name = "BackButton"
	styleButton(backButton, "‹", self.textButton)
	iconize(backButton, "chevron_left")
	backButton.AnchorPoint = self:_vector2(0, 0.5)
	backButton.Position = self:_udim2(0, 0, 0.5, 0)
	backButton.Visible = false
	backButton.Parent = header
	self.backButton = backButton

	local forwardButton = self:_instance("TextButton")
	forwardButton.Name = "ForwardButton"
	styleButton(forwardButton, "›", self.textButton)
	iconize(forwardButton, "chevron_right")
	forwardButton.AnchorPoint = self:_vector2(0, 0.5)
	forwardButton.Position = self:_udim2(0, HEADER_BUTTON + self.gap, 0.5, 0)
	forwardButton.Visible = false
	forwardButton.Parent = header
	self.forwardButton = forwardButton

	local streamingDot = self:_instance("Frame")
	streamingDot.Name = "StreamingDot"
	streamingDot.BackgroundColor3 = self.colors.dot
	streamingDot.BackgroundTransparency = 0
	streamingDot.BorderSizePixel = 0
	streamingDot.Active = false
	streamingDot.Visible = false
	streamingDot.AnchorPoint = self:_vector2(1, 0.5)
	streamingDot.Position = self:_udim2(1, -(HEADER_BUTTON + self.gap), 0.5, 0)
	streamingDot.Size = self:_udim2Offset(10, 10)
	local dotCorner = self:_instance("UICorner")
	dotCorner.CornerRadius = self:_udim(0, self.radiusPill)
	dotCorner.Parent = streamingDot
	streamingDot.Parent = header
	self.streamingDot = streamingDot

	local closeButton = self:_instance("TextButton")
	closeButton.Name = "CloseButton"
	styleButton(closeButton, "✕", self.textClose)
	iconize(closeButton, "close")
	closeButton.AnchorPoint = self:_vector2(1, 0.5)
	closeButton.Position = self:_udim2(1, 0, 0.5, 0)
	closeButton.Parent = header
	self.closeButton = closeButton

	local clickConnections = {
		{
			closeButton,
			function()
				self:close()
			end,
		},
		{
			backButton,
			function()
				self:back()
			end,
		},
		{
			forwardButton,
			function()
				self:forward()
			end,
		},
	}
	for _, item in clickConnections do
		local connection = connect(getSignal(item[1], "Activated"), item[2])
		if connection == nil then
			connection = connect(getSignal(item[1], "MouseButton1Click"), item[2])
		end
		if connection ~= nil then
			table.insert(self.connections, connection)
		end
	end

	local scroll = self:_instance("ScrollingFrame")
	scroll.Name = "ContentScroll"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.ClipsDescendants = true
	scroll.CanvasSize = self:_udim2Offset(0, 0)
	scroll.AutomaticCanvasSize = self:_enum("AutomaticSize", "Y")
	scroll.ScrollingDirection = self:_enum("ScrollingDirection", "Y")
	scroll.ScrollBarThickness = 6
	scroll.Parent = container
	self.scroll = scroll

	local historyStore = self:_instance("Frame")
	historyStore.Name = "HistoryStore"
	historyStore.BackgroundTransparency = 1
	historyStore.BorderSizePixel = 0
	historyStore.Size = self:_udim2Offset(0, 0)
	historyStore.Visible = false
	historyStore.Active = false
	historyStore.Parent = screenGui
	self.historyStore = historyStore
end

function PanelHost._getViewport(self: any): (number, number)
	local camera = self.camera
	if camera == nil then
		local current = readProp(self.workspace, "CurrentCamera")
		if current ~= nil then
			camera = current
			self.camera = current
		end
	end
	local viewport = readProp(camera, "ViewportSize")
	local vx = readNumber(viewport, "X") or 0
	local vy = readNumber(viewport, "Y") or 0
	if vx <= 0 or vy <= 0 then
		return 1280, 720
	end
	return vx, vy
end

function PanelHost._getGuiInset(self: any): (number, number)
	local guiService = self.guiService
	if guiService == nil or type(guiService.GetGuiInset) ~= "function" then
		return 0, 0
	end
	local ok, topLeft, bottomRight = pcall(guiService.GetGuiInset, guiService)
	if not ok then
		return 0, 0
	end
	local insetX = (readNumber(topLeft, "X") or 0) + (readNumber(bottomRight, "X") or 0)
	local insetY = (readNumber(topLeft, "Y") or 0) + (readNumber(bottomRight, "Y") or 0)
	return insetX, insetY
end

function PanelHost._layout(self: any)
	if self.destroyed then
		return
	end
	local viewportX, viewportY = self:_getViewport()
	local platform = self.platform
	local bottom = platform == "touch" or viewportX < NARROW_WIDTH
	local mode = if bottom then "bottom" else "side"
	local padding = self.padding
	local headerHeight = HEADER_BUTTON + math.max(0, self.gap)
	local handleSpace = if bottom then self.handleSpace else 0
	local headerY = padding + handleSpace
	local scrollY = headerY + headerHeight + self.gap
	local scrollBottomPadding = padding
	local width: number
	local height: number?
	local finalPosition: any
	local offscreenPosition: any
	local shadowOffset = math.max(2, self.gap)
	local shadowFinalPosition: any
	local shadowOffscreenPosition: any
	local containerSize: any

	if bottom then
		local maxHeight = math.floor(viewportY * BOTTOM_MAX_HEIGHT_SCALE + 0.5)
		local _, insetY = self:_getGuiInset()
		local safeHeight = math.max(1, math.floor(viewportY - insetY + 0.5))
		maxHeight = math.max(1, math.min(maxHeight, safeHeight))
		width = math.floor(viewportX - BOTTOM_WIDTH_MARGIN + 0.5)
		height = maxHeight
		containerSize = self:_udim2(1, -BOTTOM_WIDTH_MARGIN, 0, maxHeight)
		finalPosition = self:_udim2(0, BOTTOM_MARGIN, 1, -BOTTOM_MARGIN)
		offscreenPosition = self:_udim2(0, BOTTOM_MARGIN, 1, maxHeight + 24)
		shadowFinalPosition = self:_udim2(0, BOTTOM_MARGIN, 1, -BOTTOM_MARGIN + shadowOffset)
		shadowOffscreenPosition = self:_udim2(0, BOTTOM_MARGIN, 1, maxHeight + 24 + shadowOffset)
		self.container.AnchorPoint = self:_vector2(0, 1)
	else
		width = math.floor(clamp(viewportX * 0.28, SIDE_MIN_WIDTH, SIDE_MAX_WIDTH) + 0.5)
		height = nil
		containerSize = self:_udim2(0, width, 1, -(SIDE_MARGIN * 2))
		finalPosition = self:_udim2(1, -SIDE_MARGIN, 0, SIDE_MARGIN)
		offscreenPosition = self:_udim2(1, width + SIDE_MARGIN + 24, 0, SIDE_MARGIN)
		shadowFinalPosition = self:_udim2(1, -SIDE_MARGIN, 0, SIDE_MARGIN + shadowOffset)
		shadowOffscreenPosition = self:_udim2(1, width + SIDE_MARGIN + 24, 0, SIDE_MARGIN + shadowOffset)
		self.container.AnchorPoint = self:_vector2(1, 0)
	end

	self.layoutInfo = {
		mode = mode,
		viewportX = viewportX,
		viewportY = viewportY,
		width = width,
		height = height,
		containerSize = containerSize,
		finalPosition = finalPosition,
		offscreenPosition = offscreenPosition,
		shadowFinalPosition = shadowFinalPosition,
		shadowOffscreenPosition = shadowOffscreenPosition,
	}
	self.mode = mode

	self.container.Size = containerSize
	self.container.Position = finalPosition
	if self.shadow ~= nil then
		self.shadow.AnchorPoint = self.container.AnchorPoint
		self.shadow.Size = containerSize
		self.shadow.Position = shadowFinalPosition
	end
	self.dragHandle.Visible = bottom

	self.header.Position = self:_udim2(0, padding, 0, headerY)
	self.header.Size = self:_udim2(1, -(padding * 2), 0, headerHeight)
	self.scroll.Position = self:_udim2(0, padding, 0, scrollY)
	self.scroll.Size = self:_udim2(1, -(padding * 2), 1, -(scrollY + scrollBottomPadding))
end

-- Width of the area answers render into, for Session's platform.contentWidth so components
-- size themselves to the sheet rather than the screen.
function PanelHost.contentWidth(self: any): number
	local info = self.layoutInfo
	local width = if info ~= nil then info.width else 0
	return math.max(0, width - self.padding * 2)
end

function PanelHost._watchCameraSignals(self: any)
	if self.cameraConnection ~= nil then
		disconnect(self.cameraConnection)
		self.cameraConnection = nil
	end
	local camera = self.camera
	if camera == nil then
		return
	end
	local viewportSignal = getPropertySignal(camera, "ViewportSize")
	if viewportSignal == nil then
		viewportSignal = getSignal(camera, "Changed")
		if viewportSignal ~= nil then
			self.cameraConnection = connect(viewportSignal, function(prop: any)
				if prop == nil or prop == "ViewportSize" then
					self:_layout()
				end
			end)
			return
		end
	end
	if viewportSignal ~= nil then
		self.cameraConnection = connect(viewportSignal, function()
			self:_layout()
		end)
	end
end

function PanelHost._watchViewport(self: any)
	self:_watchCameraSignals()
	local workspace = self.workspace
	if workspace ~= nil then
		local currentSignal = getPropertySignal(workspace, "CurrentCamera")
		if currentSignal == nil then
			currentSignal = getSignal(workspace, "Changed")
		end
		if currentSignal ~= nil then
			local connection = connect(currentSignal, function(prop: any)
				if prop ~= nil and prop ~= "CurrentCamera" then
					return
				end
				local nextCamera = readProp(workspace, "CurrentCamera")
				if nextCamera ~= nil and nextCamera ~= self.camera then
					self.camera = nextCamera
					self:_watchCameraSignals()
					self:_layout()
				end
			end)
			if connection ~= nil then
				table.insert(self.connections, connection)
			end
		end
	end
end

function PanelHost._watchPlatform(self: any)
	if self.userInputService ~= nil then
		self.disconnectPlatform = Navigation.watchPlatform(self.effectiveHost, function(nextPlatform)
			if self.destroyed then
				return
			end
			if nextPlatform ~= self.platform then
				self.platform = nextPlatform
				self:_layout()
			end
		end)
	end
end

function PanelHost._frameForAnswer(self: any, answerId: string): any
	local frame = self:_instance("Frame")
	frame.Name = "Answer_" .. tostring(answerId)
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = false
	frame.Size = self:_udim2(1, 0, 0, 0)
	frame.AutomaticSize = self:_enum("AutomaticSize", "Y")
	frame.Visible = false
	frame.Parent = self.historyStore
	return frame
end

function PanelHost._updateHeader(self: any)
	local count = #self.entries
	local multi = count > 1
	local canBack = multi and self.index > 1
	local canForward = multi and self.index < count
	self.backButton.Visible = multi
	self.forwardButton.Visible = multi
	self.backButton.Active = canBack
	self.backButton.Selectable = canBack
	self.forwardButton.Active = canForward
	self.forwardButton.Selectable = canForward
	trySet(self.backButton, "TextTransparency", if canBack then 0 else 0.45)
	trySet(self.forwardButton, "TextTransparency", if canForward then 0 else 0.45)
	local current = self.entries[self.index]
	self.streamingDot.Visible = current ~= nil and current.streaming == true
end

function PanelHost._showEntry(self: any, index: number)
	local previous = self.entries[self.index]
	if previous ~= nil and previous.frame ~= nil and previous.frame.Parent ~= self.historyStore then
		previous.frame.Visible = false
		previous.frame.Parent = self.historyStore
	end
	self.index = index
	local entry = self.entries[index]
	if entry ~= nil and entry.frame ~= nil then
		if entry.frame.Parent ~= self.scroll then
			entry.frame.Parent = self.scroll
		end
		entry.frame.Visible = true
	end
	if self.scroll ~= nil then
		trySet(self.scroll, "CanvasPosition", self:_vector2(0, 0))
	end
	self:_updateHeader()
end

function PanelHost._cancelTweens(self: any)
	for _, record in self.tweens do
		local tween = record.tween
		if tween ~= nil then
			local ok, cancel = pcall(function()
				return tween.Cancel
			end)
			if ok and type(cancel) == "function" then
				pcall(cancel, tween)
			end
		end
		if record.connection ~= nil then
			disconnect(record.connection)
			record.connection = nil
		end
	end
	table.clear(self.tweens)
end

function PanelHost._showSheet(self: any)
	if self.destroyed then
		return
	end
	self:_cancelTweens()
	self.isOpen = true
	self.container.Visible = true
	self.container.Position = self.layoutInfo.finalPosition
	if self.shadow ~= nil then
		self.shadow.Visible = true
		self.shadow.Position = self.layoutInfo.shadowFinalPosition
	end
end

function PanelHost._hideSheetInstant(self: any)
	self.container.Visible = false
	if self.shadow ~= nil then
		self.shadow.Visible = false
	end
end

function PanelHost._destroyEntry(self: any, entry: any)
	if entry == nil then
		return
	end
	if entry.frame ~= nil then
		local ok, destroy = pcall(function()
			return entry.frame.Destroy
		end)
		if ok and type(destroy) == "function" then
			pcall(destroy, entry.frame)
		else
			trySet(entry.frame, "Parent", nil)
		end
		entry.frame = nil
	end
	if not entry.cleaned then
		entry.cleaned = true
		local cleanup = entry.cleanup
		if type(cleanup) == "function" then
			pcall(cleanup)
		end
	end
end

function PanelHost.open(self: any, answerId: string): any
	assert(not self.destroyed, "[PanelHost] cannot open an answer after destroy")
	answerId = tostring(answerId)

	-- Reopening an answer that is already in history just navigates back to it.
	for i, entry in self.entries do
		if entry.id == answerId then
			self:_showEntry(i)
			self:_showSheet()
			return entry.frame
		end
	end

	-- A new answer replaces anything ahead of the current history position.
	if self.index > 0 and self.index < #self.entries then
		for i = #self.entries, self.index + 1, -1 do
			local removed = table.remove(self.entries, i)
			self:_destroyEntry(removed)
		end
	end

	if self.index > 0 and self.entries[self.index] ~= nil then
		local current = self.entries[self.index]
		if current.frame ~= nil then
			current.frame.Visible = false
			current.frame.Parent = self.historyStore
		end
	end

	local frame = self:_frameForAnswer(answerId)
	local entry = {
		id = answerId,
		frame = frame,
		cleanup = self.cleanupById[answerId],
		streaming = self.streamingById[answerId] == true,
		cleaned = false,
	}
	self.cleanupById[answerId] = nil
	table.insert(self.entries, entry)
	if #self.entries > self.maxHistory then
		while #self.entries > self.maxHistory do
			local removed = table.remove(self.entries, 1)
			self:_destroyEntry(removed)
		end
	end
	self.index = 0
	self:_showEntry(#self.entries)
	self:_showSheet()
	return frame
end

function PanelHost.track(self: any, answerId: string, destroyFn: () -> ())
	answerId = tostring(answerId)
	for _, entry in self.entries do
		if entry.id == answerId then
			entry.cleanup = destroyFn
			return
		end
	end
	self.cleanupById[answerId] = destroyFn
end

function PanelHost.setStreaming(self: any, answerId: string, streaming: boolean)
	answerId = tostring(answerId)
	self.streamingById[answerId] = streaming == true
	for _, entry in self.entries do
		if entry.id == answerId then
			entry.streaming = streaming == true
			break
		end
	end
	if not self.destroyed then
		self:_updateHeader()
	end
end

function PanelHost.back(self: any)
	if self.destroyed or self.index <= 1 then
		return
	end
	self:_showEntry(self.index - 1)
end

function PanelHost.forward(self: any)
	if self.destroyed or self.index >= #self.entries then
		return
	end
	self:_showEntry(self.index + 1)
end

function PanelHost.close(self: any)
	if self.destroyed or not self.isOpen then
		return
	end
	self.isOpen = false
	if type(self.onClose) == "function" then
		pcall(self.onClose)
	end
	if self.destroyed or self.isOpen then
		return
	end

	local reducedMotion = readProp(self.guiService, "ReducedMotionEnabled", false) == true
	local tweenService = self.tweenService
	local layoutInfo = self.layoutInfo
	if
		reducedMotion
		or tweenService == nil
		or type(tweenService.Create) ~= "function"
		or layoutInfo == nil
	then
		self:_hideSheetInstant()
		return
	end

	local tweenInfo: any = nil
	local TweenInfoCtor = self.TweenInfo
	if TweenInfoCtor ~= nil and type(TweenInfoCtor.new) == "function" then
		local ok, info = pcall(
			TweenInfoCtor.new,
			SLIDE_TIME,
			self:_enum("EasingStyle", "Quad"),
			self:_enum("EasingDirection", "Out")
		)
		if ok then
			tweenInfo = info
		end
	end
	if tweenInfo == nil then
		tweenInfo = { Time = SLIDE_TIME, Duration = SLIDE_TIME }
	end

	local created: { any } = {}
	local failed = false

	local function createTween(instance: any, goal: any)
		if instance == nil then
			return
		end
		local okCreate, tween =
			pcall(tweenService.Create, tweenService, instance, tweenInfo, { Position = goal })
		if not okCreate or tween == nil then
			failed = true
			return
		end
		local record = { tween = tween, connection = nil }
		table.insert(created, record)
		table.insert(self.tweens, record)
		local okPlay = pcall(function()
			tween:Play()
		end)
		if not okPlay then
			failed = true
		end
		local completed = getSignal(tween, "Completed")
		if completed ~= nil then
			local connection = connect(completed, function()
				if self.destroyed or self.isOpen then
					return
				end
				self:_hideSheetInstant()
			end)
			if connection ~= nil then
				-- Owned by the tween record: _cancelTweens disconnects and drops it.
				record.connection = connection
			end
		end
	end

	createTween(self.container, layoutInfo.offscreenPosition)
	if self.shadow ~= nil then
		createTween(self.shadow, layoutInfo.shadowOffscreenPosition)
	end

	if failed or #created == 0 then
		self:_hideSheetInstant()
		return
	end

	-- If no completion signal exists (e.g. a limited host), hide once the slide time passes.
	local anyCompletion = false
	for _, record in created do
		if record.connection ~= nil then
			anyCompletion = true
			break
		end
	end
	if not anyCompletion then
		local taskLib: any = hostValue(self.host, "task") or (getfenv() :: any).task
		if taskLib ~= nil and type(taskLib.delay) == "function" then
			local okDelay = pcall(taskLib.delay, taskLib, SLIDE_TIME, function()
				if not self.destroyed and not self.isOpen then
					self:_hideSheetInstant()
				end
			end)
			if not okDelay then
				self:_hideSheetInstant()
			end
		else
			self:_hideSheetInstant()
		end
	end
end

function PanelHost.destroy(self: any)
	if self.destroyed then
		return
	end
	self.destroyed = true
	self.isOpen = false

	self:_cancelTweens()
	for _, connection in self.connections do
		disconnect(connection)
	end
	table.clear(self.connections)
	if self.cameraConnection ~= nil then
		disconnect(self.cameraConnection)
		self.cameraConnection = nil
	end
	if type(self.disconnectPlatform) == "function" then
		pcall(self.disconnectPlatform)
		self.disconnectPlatform = nil
	end
	if self.navigation ~= nil then
		local ok, navDestroy = pcall(function()
			return self.navigation.destroy
		end)
		if ok and type(navDestroy) == "function" then
			pcall(navDestroy)
		end
		self.navigation = nil
	end

	for _, entry in self.entries do
		self:_destroyEntry(entry)
	end
	table.clear(self.entries)
	self.index = 0

	for _, cleanup in self.cleanupById do
		if type(cleanup) == "function" then
			pcall(cleanup)
		end
	end
	table.clear(self.cleanupById)
	table.clear(self.streamingById)

	if self.screenGui ~= nil then
		local ok, destroy = pcall(function()
			return self.screenGui.Destroy
		end)
		if ok and type(destroy) == "function" then
			pcall(destroy, self.screenGui)
		else
			trySet(self.screenGui, "Parent", nil)
		end
		self.screenGui = nil
	end
end

return PanelHost
