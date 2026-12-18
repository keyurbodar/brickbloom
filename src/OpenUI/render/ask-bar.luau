--!strict
-- Reusable, theme-driven ask bar for Brickbloom games.
--
-- A rounded bottom-center input with a send button and up to four suggestion chips.
-- Open it from a ProximityPrompt or a hotkey:
--
--   local bar = AskBar.new({
--       host = services,
--       parent = screenGui,
--       theme = OpenUI.Themes.fantasy,
--       placeholder = "Ask Brom about swords…",
--       suggestions = { "What do you sell?", "Any quests?" },
--       onSubmit = function(text) client:ask(text) end,
--   })
--   local disconnectPrompt = AskBar.bindPrompt(npcPrompt, bar)
--   local disconnectHotkey = AskBar.bindHotkey(Enum.KeyCode.F, bar, services)
--
-- Services and constructors are read from `host` with global/service fallbacks.

local V = require("./vnode")
local Reconciler = require("./reconciler")
local Navigation = require("./navigation")
local TextUtil = require("../components/text-util")

local hasIcon, Icon = pcall(require, "../components/icon")

local AskBar = {}
AskBar.__index = AskBar

-- Inner controls are BAR_HEIGHT minus the bar's padding: 48px, a comfortable touch target.
local BAR_HEIGHT = 56
local MAX_WIDTH = 560
local WIDTH_SCALE = 0.92
local BOTTOM_MARGIN = 16
local SEND_SIZE = 48
local DOTS_WIDTH = 24
local CHIP_HEIGHT = 44
local CHIP_HEIGHT_TOUCH = 48
local MAX_SUGGESTIONS = 4
local ICON_SIZE = 22

export type Options = {
	host: { [string]: any }?,
	parent: Instance,
	theme: any,
	placeholder: string?,
	suggestions: { string }?,
	maxLength: number?,
	onSubmit: (string) -> (),
	cooldown: number?,
}

export type AskBar = typeof(setmetatable(
	{} :: {
		host: any,
		effectiveHost: { [string]: any },
		parent: any,
		theme: any,
		Instance: any,
		Enum: any,
		Color3: any,
		UDim: any,
		UDim2: any,
		Vector2: any,
		TweenService: any,
		userInputService: any,
		guiService: any,
		contextActionService: any,
		workspace: any,
		camera: any,
		clock: () -> number,
		task: any,
		defer: (() -> ()) -> (),
		reconciler: any,
		mounted: any,
		navigation: any,
		connections: { any },
		cameraConnection: any,
		watchedCamera: any,
		placeholder: string,
		suggestions: { string },
		maxLength: number,
		onSubmit: (string) -> (),
		cooldown: number,
		lastSubmitAt: number?,
		cooldownToken: number,
		busy: boolean,
		isOpen: boolean,
		destroyed: boolean,
		text: string,
		sendEnabled: boolean,
		sendLabel: string,
		sendIcon: any,
		iconPaths: { any },
		tokens: { [string]: any },
		root: any,
		input: any,
		sendButton: any,
	},
	AskBar
))

local function envValue(name: string): any
	local env: any = getfenv()
	return env[name]
end

local function hostOrGlobal(host: any, key: string): any
	if host ~= nil and host[key] ~= nil then
		return host[key]
	end
	return envValue(key)
end

local function getService(host: any, serviceName: string, keys: { string }): any
	if host ~= nil then
		for _, key in keys do
			if host[key] ~= nil then
				return host[key]
			end
		end
	end
	for _, key in keys do
		local value = envValue(key)
		if value ~= nil then
			return value
		end
	end
	local gameObject = if host ~= nil and host.game ~= nil then host.game else envValue("game")
	if gameObject ~= nil and type(gameObject.GetService) == "function" then
		local ok, service = pcall(gameObject.GetService, gameObject, serviceName)
		if ok then
			return service
		end
	end
	return nil
end

local function resolveClock(value: any): () -> number
	if type(value) == "function" then
		local fn: any = value
		return function(): number
			local ok, result = pcall(fn)
			if ok and type(result) == "number" then
				return result
			end
			return 0
		end
	end
	if value ~= nil and (type(value) == "table" or type(value) == "userdata") then
		local fn: any = nil
		local owner: any = nil
		if type(value.now) == "function" then
			fn = value.now
			owner = value
		elseif type(value.getTime) == "function" then
			fn = value.getTime
			owner = value
		elseif type(value.clock) == "function" then
			fn = value.clock
			owner = value
		end
		if type(fn) == "function" then
			return function(): number
				local ok, result = pcall(fn, owner)
				if ok and type(result) == "number" then
					return result
				end
				return 0
			end
		end
	end
	return function(): number
		local osLib = envValue("os")
		if type(osLib) == "table" then
			local clockFn = osLib.clock
			if type(clockFn) == "function" then
				return clockFn()
			end
		end
		return 0
	end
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

local function connectProperty(inst: any, prop: string, callback: () -> (), list: { any })
	if inst == nil or type(inst.GetPropertyChangedSignal) ~= "function" then
		return
	end
	local ok, signal = pcall(inst.GetPropertyChangedSignal, inst, prop)
	if not ok or signal == nil then
		return
	end
	local connection = connect(signal, callback)
	if connection ~= nil then
		table.insert(list, connection)
	end
end

local function getPath(root: any, path: { string }): any
	if type(root) ~= "table" then
		return nil
	end
	local current: any = root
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

local function numToken(theme: any, path: { string }, fallback: number): number
	local value = getPath(theme, path)
	if type(value) == "number" then
		return value
	end
	return fallback
end

local function trim(value: string): string
	local trimmed = string.match(value, "^%s*(.-)%s*$")
	return if trimmed ~= nil then trimmed else ""
end

local function sanitizeSuggestions(list: any): { string }
	local out: { string } = {}
	if type(list) ~= "table" then
		return out
	end
	for _, item in list do
		if #out >= MAX_SUGGESTIONS then
			break
		end
		if type(item) == "string" then
			local value = trim(item)
			if value ~= "" then
				table.insert(out, value)
			end
		end
	end
	return out
end

function AskBar._color(self: any, r: number, g: number, b: number): any
	local C = self.Color3
	if C ~= nil then
		local fromRGB = C.fromRGB
		if type(fromRGB) == "function" then
			return fromRGB(r, g, b)
		end
		local new = C.new
		if type(new) == "function" then
			return new(r / 255, g / 255, b / 255)
		end
	end
	return { R = r / 255, G = g / 255, B = b / 255 }
end

function AskBar._udim(self: any, scale: number, offset: number): any
	local U = self.UDim
	if U ~= nil then
		local new = U.new
		if type(new) == "function" then
			return new(scale, offset)
		end
	end
	return { Scale = scale, Offset = offset }
end

function AskBar._udim2(self: any, xs: number, xo: number, ys: number, yo: number): any
	local U = self.UDim2
	if U ~= nil then
		local new = U.new
		if type(new) == "function" then
			return new(xs, xo, ys, yo)
		end
		local fromOffset = U.fromOffset
		if type(fromOffset) == "function" and xs == 0 and ys == 0 then
			return fromOffset(xo, yo)
		end
		local fromScale = U.fromScale
		if type(fromScale) == "function" and xo == 0 and yo == 0 then
			return fromScale(xs, ys)
		end
	end
	return { X = { Scale = xs, Offset = xo }, Y = { Scale = ys, Offset = yo } }
end

function AskBar._vector2(self: any, x: number, y: number): any
	local V2 = self.Vector2
	if V2 ~= nil then
		local new = V2.new
		if type(new) == "function" then
			return new(x, y)
		end
	end
	return { X = x, Y = y }
end

function AskBar._enum(self: any, enumType: string, itemName: string): any
	local en = self.Enum
	if en ~= nil then
		local okGroup, group = pcall(function()
			return en[enumType]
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

function AskBar._resolveTokens(self: any)
	local theme = self.theme
	local function color(path: { string }, fallback: { number }): any
		local value = getPath(theme, path)
		if value ~= nil then
			return value
		end
		return self:_color(fallback[1], fallback[2], fallback[3])
	end
	local textOnAccent = color({ "color", "textOnAccent" }, { 255, 255, 255 })
	local primaryText = getPath(theme, { "tone", "primary", "text" })
	if primaryText == nil then
		primaryText = textOnAccent
	end
	self.tokens = {
		surface = color({ "color", "surface" }, { 27, 31, 42 }),
		surfaceAlt = color({ "color", "surfaceAlt" }, { 37, 43, 58 }),
		surfaceSunken = color({ "color", "surfaceSunken" }, { 18, 22, 32 }),
		border = color({ "color", "border" }, { 15, 18, 27 }),
		text = color({ "color", "text" }, { 255, 255, 255 }),
		textMuted = color({ "color", "textMuted" }, { 184, 192, 212 }),
		textOnAccent = textOnAccent,
		primaryFill = color({ "tone", "primary", "fill" }, { 37, 99, 235 }),
		primaryText = primaryText,
		primaryStroke = color({ "tone", "primary", "stroke" }, { 30, 64, 175 }),
		textMd = math.max(1, numToken(theme, { "text", "md" }, 18)),
		textSm = math.max(1, numToken(theme, { "text", "sm" }, 16)),
		textLg = math.max(1, numToken(theme, { "text", "lg" }, 22)),
		radiusLg = math.max(0, numToken(theme, { "radius", "lg" }, numToken(theme, { "radius", "md" }, 18))),
		radiusMd = math.max(0, numToken(theme, { "radius", "md" }, numToken(theme, { "radius", "sm" }, 12))),
		radiusPill = math.max(0, numToken(theme, { "radius", "pill" }, 999)),
		strokeThin = math.max(1, numToken(theme, { "stroke", "thin" }, 2)),
		spaceXs = math.max(0, numToken(theme, { "space", "xs" }, 4)),
		spaceSm = math.max(0, numToken(theme, { "space", "sm" }, 8)),
		fontBody = getPath(theme, { "font", "body" }),
		fontHeading = getPath(theme, { "font", "heading" }),
	}
end

function AskBar._fontProps(self: any, role: string): { [string]: any }
	local font = if role == "heading" then self.tokens.fontHeading else self.tokens.fontBody
	if font ~= nil then
		return { FontFace = font }
	end
	return {}
end

function AskBar._viewport(self: any): (number, number)
	local camera = self.camera
	if camera == nil then
		local workspace = self.workspace
		if workspace ~= nil then
			local ok, current = pcall(function()
				return workspace.CurrentCamera
			end)
			if ok and current ~= nil then
				camera = current
				self.camera = current
			end
		end
	end
	if camera ~= nil then
		local ok, viewport = pcall(function()
			return camera.ViewportSize
		end)
		if ok and viewport ~= nil then
			local x = tonumber(viewport.X)
			local y = tonumber(viewport.Y)
			if x ~= nil and y ~= nil and x > 0 and y > 0 then
				return x, y
			end
		end
	end
	local host = self.host
	if host ~= nil then
		local viewport = host.viewport or host.ViewportSize
		if viewport ~= nil then
			local x = tonumber(viewport.X)
			local y = tonumber(viewport.Y)
			if x ~= nil and y ~= nil and x > 0 and y > 0 then
				return x, y
			end
		end
	end
	local parent = self.parent
	if parent ~= nil then
		local ok, abs = pcall(function()
			return parent.AbsoluteSize
		end)
		if ok and abs ~= nil then
			local x = tonumber(abs.X)
			local y = tonumber(abs.Y)
			if x ~= nil and y ~= nil and x > 0 and y > 0 then
				return x, y
			end
		end
	end
	return 1280, 720
end

function AskBar._safeBottom(self: any): number
	local gui = self.guiService
	if gui == nil or type(gui.GetGuiInset) ~= "function" then
		return 0
	end
	local ok, topLeft, bottomRight = pcall(gui.GetGuiInset, gui)
	if not ok then
		return 0
	end
	local bottom = 0
	if bottomRight ~= nil and type(bottomRight.Y) == "number" then
		bottom = bottomRight.Y
	elseif topLeft ~= nil and type(topLeft.Y) == "number" then
		bottom = topLeft.Y
	end
	if bottom ~= bottom or bottom < 0 then
		bottom = 0
	end
	return bottom
end

function AskBar._keyboardLift(self: any, viewportY: number): number?
	local uis = self.userInputService
	if uis == nil then
		return nil
	end
	local visible = false
	pcall(function()
		visible = uis.OnScreenKeyboardVisible == true
	end)
	if not visible then
		return nil
	end
	local position: any = nil
	local size: any = nil
	pcall(function()
		position = uis.OnScreenKeyboardPosition
	end)
	pcall(function()
		size = uis.OnScreenKeyboardSize
	end)
	local lift = 0
	if position ~= nil and type(position.Y) == "number" and position.Y > 0 then
		lift = math.max(0, viewportY - position.Y)
	end
	if lift <= 0 and size ~= nil and type(size.Y) == "number" then
		lift = math.max(0, size.Y)
	end
	return lift
end

function AskBar._computeLayout(self: any): (number, number)
	local viewportX, viewportY = self:_viewport()
	local width = math.floor(math.min(MAX_WIDTH, viewportX * WIDTH_SCALE) + 0.0001)
	local lift = self:_keyboardLift(viewportY)
	local bottom = if lift ~= nil then lift else BOTTOM_MARGIN + self:_safeBottom()
	return width, bottom
end

function AskBar._applyLayout(self: any)
	local root = self.root
	if root == nil or self.destroyed then
		return
	end
	local width, bottom = self:_computeLayout()
	root.Size = self:_udim2(0, width, 0, BAR_HEIGHT)
	root.Position = self:_udim2(0.5, 0, 1, -bottom)
	root.AnchorPoint = self:_vector2(0.5, 1)
end

function AskBar._isTouch(self: any): boolean
	local uis = self.userInputService
	if uis == nil then
		return false
	end
	local ok, enabled = pcall(function()
		return uis.TouchEnabled == true
	end)
	return ok and enabled == true
end

function AskBar._captureFocus(self: any)
	local input = self.input
	if input == nil then
		return
	end
	if type(input.CaptureFocus) == "function" then
		pcall(input.CaptureFocus, input)
	end
end

function AskBar._releaseFocus(self: any)
	local input = self.input
	if input == nil then
		return
	end
	if type(input.ReleaseFocus) == "function" then
		pcall(input.ReleaseFocus, input)
	end
end

function AskBar._now(self: any): number
	return self.clock()
end

function AskBar._isCoolingDown(self: any): boolean
	if self.cooldown <= 0 then
		return false
	end
	local last = self.lastSubmitAt
	if last == nil then
		return false
	end
	local elapsed = self:_now() - last
	return elapsed >= 0 and elapsed < self.cooldown
end

function AskBar._truncate(self: any, value: string): string
	if self.maxLength >= 1 and #value > self.maxLength then
		return TextUtil.truncate(value, self.maxLength, "")
	end
	return value
end

function AskBar._onTextChanged(self: any, value: any)
	if self.destroyed then
		return
	end
	local nextText = if type(value) == "string" then value else if value ~= nil then tostring(value) else ""
	if #nextText > self.maxLength then
		nextText = TextUtil.truncate(nextText, self.maxLength, "")
		self.text = nextText
		local input = self.input
		if input ~= nil and input.Text ~= nextText then
			pcall(function()
				input.Text = nextText
			end)
		end
	else
		self.text = nextText
	end
end

function AskBar._clearInput(self: any)
	self.text = ""
	local input = self.input
	if input ~= nil then
		pcall(function()
			input.Text = ""
		end)
	end
end

function AskBar._scheduleCooldown(self: any)
	local taskLib = self.task
	if taskLib == nil or type(taskLib.delay) ~= "function" or self.cooldown <= 0 then
		return
	end
	local token = self.cooldownToken + 1
	self.cooldownToken = token
	pcall(taskLib.delay, self.cooldown, function()
		if self.destroyed or self.cooldownToken ~= token then
			return
		end
		self:_render()
	end)
end

function AskBar._submitText(self: any, rawText: any): boolean
	local raw = if type(rawText) == "string"
		then rawText
		else if rawText ~= nil then tostring(rawText) else ""
	local text = trim(raw)
	if text == "" then
		return false
	end
	if self.destroyed or self.busy then
		return false
	end
	if self:_isCoolingDown() then
		self:_render()
		return false
	end

	self.lastSubmitAt = self:_now()
	self:_clearInput()
	if self:_isTouch() then
		self:_releaseFocus()
	else
		self:_captureFocus()
	end
	self:_render()
	self:_scheduleCooldown()

	local ok, err = pcall(self.onSubmit, text)
	if not ok then
		local warnFn = envValue("warn")
		if type(warnFn) == "function" then
			pcall(warnFn, "[AskBar] onSubmit failed: " .. tostring(err))
		end
	end
	return true
end

function AskBar._submitFromInput(self: any)
	local input = self.input
	local text = if input ~= nil and type(input.Text) == "string" then input.Text else self.text
	self:_submitText(text)
end

function AskBar._buildSendIcon(self: any, button: any)
	if button == nil then
		return
	end
	local label = "➤"
	local frame: any = nil
	if hasIcon and type(Icon) == "table" and type(Icon.build) == "function" then
		local factory = function(className: string): any
			return self.Instance.new(className)
		end
		local ok, built = pcall(Icon.build, "chevron_right", ICON_SIZE, self.tokens.primaryText, nil, factory)
		if ok and built ~= nil then
			frame = built
		end
	end
	local paths: { any } = {}
	if frame ~= nil then
		local okSetup = pcall(function()
			frame.Name = "SendIcon"
			frame.AnchorPoint = self:_vector2(0.5, 0.5)
			frame.Position = self:_udim2(0.5, 0, 0.5, 0)
			frame.Parent = button
		end)
		if okSetup then
			label = ""
			self.sendIcon = frame
			local okChildren, children = pcall(function()
				return frame:GetChildren()
			end)
			if okChildren and type(children) == "table" then
				for _, child in children do
					table.insert(paths, child)
				end
			end
		else
			pcall(function()
				frame:Destroy()
			end)
			frame = nil
		end
	end
	self.iconPaths = paths
	self.sendLabel = label
	if button.Text ~= label then
		pcall(function()
			button.Text = label
		end)
	end
	self:_refreshSendIcon(self.sendEnabled == true)
end

function AskBar._refreshSendIcon(self: any, enabled: boolean)
	local transparency = if enabled then 0 else 0.45
	for _, path in self.iconPaths do
		pcall(function()
			path.Transparency = transparency
		end)
	end
end

function AskBar._buildTree(self: any): V.VNode
	local t = self.tokens
	local width, bottom = self:_computeLayout()
	local cooling = self:_isCoolingDown()
	local interactive = not self.busy and not cooling
	self.sendEnabled = interactive

	local gap = t.spaceXs
	local inputOffset = -(SEND_SIZE + DOTS_WIDTH + gap * 2)

	local chipNodes: { any } = {}
	for index, suggestion in self.suggestions do
		local chipProps: { [string]: any } = {
			Name = "Suggestion" .. tostring(index),
			Key = "suggestion:" .. tostring(index),
			LayoutOrder = index,
			Size = self:_udim2(0, 0, 1, 0),
			AutomaticSize = self:_enum("AutomaticSize", "X"),
			BackgroundColor3 = t.surfaceAlt,
			BackgroundTransparency = if interactive then 0 else 0.35,
			TextColor3 = t.text,
			Text = suggestion,
			TextSize = t.textSm,
			TextTransparency = if interactive then 0 else 0.45,
			AutoButtonColor = false,
			BorderSizePixel = 0,
			Active = interactive,
			Selectable = interactive,
			TextWrapped = false,
			TextTruncate = self:_enum("TextTruncate", "AtEnd"),
			["@Activated"] = function()
				self:_submitText(suggestion)
			end,
		}
		for key, value in self:_fontProps("body") do
			chipProps[key] = value
		end
		table.insert(
			chipNodes,
			V.h("TextButton", chipProps, {
				V.h("UICorner", { CornerRadius = self:_udim(0, t.radiusPill) }),
				V.h("UIStroke", { Color = t.border, Thickness = t.strokeThin }),
				V.h("UIPadding", {
					PaddingLeft = self:_udim(0, t.spaceSm),
					PaddingRight = self:_udim(0, t.spaceSm),
					PaddingTop = self:_udim(0, 0),
					PaddingBottom = self:_udim(0, 0),
				}),
			})
		)
	end

	local suggestionsNode = V.h("Frame", {
		Name = "Suggestions",
		Key = "suggestions",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = false,
		AnchorPoint = self:_vector2(0, 1),
		Position = self:_udim2(0, 0, 0, -t.spaceSm),
		Size = self:_udim2(1, 0, 0, if self:_isTouch() then CHIP_HEIGHT_TOUCH else CHIP_HEIGHT),
		Visible = #self.suggestions > 0,
	}, {
		V.h("UIListLayout", {
			FillDirection = self:_enum("FillDirection", "Horizontal"),
			HorizontalAlignment = self:_enum("HorizontalAlignment", "Center"),
			VerticalAlignment = self:_enum("VerticalAlignment", "Center"),
			Padding = self:_udim(0, gap),
			SortOrder = self:_enum("SortOrder", "LayoutOrder"),
		}),
		chipNodes,
	})

	local inputProps: { [string]: any } = {
		Name = "AskInput",
		Key = "input",
		LayoutOrder = 1,
		Size = self:_udim2(1, inputOffset, 1, 0),
		BackgroundColor3 = t.surfaceSunken,
		TextColor3 = t.text,
		PlaceholderColor3 = t.textMuted,
		PlaceholderText = self.placeholder,
		Text = self.text,
		TextSize = t.textMd,
		ClearTextOnFocus = false,
		TextEditable = true,
		MultiLine = false,
		TextWrapped = false,
		TextXAlignment = self:_enum("TextXAlignment", "Left"),
		TextTruncate = self:_enum("TextTruncate", "AtEnd"),
		BorderSizePixel = 0,
		Selectable = true,
		["Changed:Text"] = function(newValue: any)
			self:_onTextChanged(newValue)
		end,
		["@FocusLost"] = function(enterPressed: boolean)
			if enterPressed then
				self:_submitFromInput()
			end
		end,
		Ref = function(inst: any)
			self.input = inst
		end,
	}
	for key, value in self:_fontProps("body") do
		inputProps[key] = value
	end

	local dotsProps: { [string]: any } = {
		Name = "ThinkingDots",
		Key = "dots",
		LayoutOrder = 2,
		Size = self:_udim2(0, DOTS_WIDTH, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "•••",
		TextColor3 = t.textMuted,
		TextSize = t.textSm,
		TextTransparency = if self.busy then 0 else 1,
		TextXAlignment = self:_enum("TextXAlignment", "Center"),
		TextYAlignment = self:_enum("TextYAlignment", "Center"),
		Visible = self.busy,
	}
	for key, value in self:_fontProps("body") do
		dotsProps[key] = value
	end

	local sendProps: { [string]: any } = {
		Name = "SendButton",
		Key = "send",
		LayoutOrder = 3,
		Size = self:_udim2(0, SEND_SIZE, 1, 0),
		BackgroundColor3 = t.primaryFill,
		BackgroundTransparency = if interactive then 0 else 0.35,
		TextColor3 = t.primaryText,
		Text = self.sendLabel,
		TextSize = t.textLg,
		TextTransparency = if interactive then 0 else 0.45,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Active = interactive,
		Selectable = interactive,
		["@Activated"] = function()
			self:_submitFromInput()
		end,
		Ref = function(inst: any)
			self.sendButton = inst
			self:_buildSendIcon(inst)
		end,
	}
	for key, value in self:_fontProps("heading") do
		sendProps[key] = value
	end

	local contentNode = V.h("Frame", {
		Name = "Content",
		Key = "content",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = self:_udim2(1, 0, 1, 0),
	}, {
		V.h("UIPadding", {
			PaddingLeft = self:_udim(0, gap),
			PaddingRight = self:_udim(0, gap),
			PaddingTop = self:_udim(0, gap),
			PaddingBottom = self:_udim(0, gap),
		}),
		V.h("UIListLayout", {
			FillDirection = self:_enum("FillDirection", "Horizontal"),
			HorizontalAlignment = self:_enum("HorizontalAlignment", "Left"),
			VerticalAlignment = self:_enum("VerticalAlignment", "Center"),
			Padding = self:_udim(0, gap),
			SortOrder = self:_enum("SortOrder", "LayoutOrder"),
		}),
		V.h("TextBox", inputProps, {
			V.h("UICorner", { CornerRadius = self:_udim(0, t.radiusMd) }),
			V.h("UIStroke", { Color = t.border, Thickness = t.strokeThin }),
			V.h("UIPadding", {
				PaddingLeft = self:_udim(0, t.spaceSm),
				PaddingRight = self:_udim(0, t.spaceSm),
				PaddingTop = self:_udim(0, 0),
				PaddingBottom = self:_udim(0, 0),
			}),
		}),
		V.h("TextLabel", dotsProps),
		V.h("TextButton", sendProps, {
			V.h("UICorner", { CornerRadius = self:_udim(0, t.radiusMd) }),
			V.h("UIStroke", { Color = t.primaryStroke, Thickness = t.strokeThin }),
		}),
	})

	return V.h("Frame", {
		Name = "AskBar",
		Key = "askbar",
		Size = self:_udim2(0, width, 0, BAR_HEIGHT),
		AnchorPoint = self:_vector2(0.5, 1),
		Position = self:_udim2(0.5, 0, 1, -bottom),
		BackgroundColor3 = t.surface,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ClipsDescendants = false,
		Visible = self.isOpen,
		Active = false,
		Ref = function(inst: any)
			self.root = inst
			self:_applyLayout()
		end,
	}, {
		V.h("UICorner", { CornerRadius = self:_udim(0, t.radiusLg) }),
		V.h("UIStroke", {
			Color = t.border,
			Thickness = t.strokeThin,
			ApplyStrokeMode = self:_enum("ApplyStrokeMode", "Border"),
		}),
		contentNode,
		suggestionsNode,
	})
end

function AskBar._render(self: any)
	if self.destroyed then
		return
	end
	local tree = self:_buildTree()
	self.mounted = Reconciler.reconcile(self.reconciler, self.mounted, tree, self.parent)
	self:_applyLayout()
	self:_refreshSendIcon(self.sendEnabled)
end

function AskBar._watchCamera(self: any)
	local camera = self.camera
	if camera ~= nil and camera == self.watchedCamera then
		return
	end
	if self.cameraConnection ~= nil then
		disconnect(self.cameraConnection)
		self.cameraConnection = nil
	end
	self.watchedCamera = camera
	if camera == nil then
		return
	end
	if type(camera.GetPropertyChangedSignal) ~= "function" then
		return
	end
	local ok, signal = pcall(camera.GetPropertyChangedSignal, camera, "ViewportSize")
	if not ok or signal == nil then
		return
	end
	self.cameraConnection = connect(signal, function()
		self:_applyLayout()
	end)
end

function AskBar._watchLayoutSignals(self: any)
	self:_watchCamera()

	local workspace = self.workspace
	if workspace ~= nil then
		connectProperty(workspace, "CurrentCamera", function()
			self.camera = nil
			self:_viewport()
			self:_watchCamera()
			self:_applyLayout()
		end, self.connections)
	end

	local uis = self.userInputService
	if uis ~= nil then
		for _, prop in { "OnScreenKeyboardVisible", "OnScreenKeyboardPosition", "OnScreenKeyboardSize" } do
			connectProperty(uis, prop, function()
				self:_applyLayout()
			end, self.connections)
		end
		for _, eventName in { "TextBoxFocused", "TextBoxFocusReleased" } do
			local ok, signal = pcall(function()
				return uis[eventName]
			end)
			if ok and signal ~= nil then
				local connection = connect(signal, function()
					self:_applyLayout()
				end)
				if connection ~= nil then
					table.insert(self.connections, connection)
				end
			end
		end
	end
end

-- Options:
--   host        service/constructor injection (falls back to globals / game:GetService)
--   parent      Instance to parent the bar frame to
--   theme       Brickbloom Theme
--   placeholder optional input placeholder
--   suggestions optional list of up to 4 chip labels
--   maxLength   max input length (default 200)
--   onSubmit    called with trimmed, non-empty text
--   cooldown    seconds send stays disabled after a submit (default 1.0)
function AskBar.new(options: Options): AskBar
	assert(type(options) == "table", "AskBar.new requires an options table")
	local host: any = options.host
	if host == nil then
		host = {}
	end
	if options.parent == nil then
		error("[AskBar] parent is required")
	end

	local self: any = setmetatable({}, AskBar)
	self.host = host
	self.effectiveHost = {}
	for key, value in host do
		self.effectiveHost[key] = value
	end
	self.parent = options.parent
	self.theme = options.theme or {}

	self.Instance = hostOrGlobal(host, "Instance")
	if self.Instance == nil then
		error("[AskBar] Instance constructor not found")
	end
	self.Enum = hostOrGlobal(host, "Enum")
	self.Color3 = hostOrGlobal(host, "Color3")
	self.UDim = hostOrGlobal(host, "UDim")
	self.UDim2 = hostOrGlobal(host, "UDim2")
	self.Vector2 = hostOrGlobal(host, "Vector2")
	self.TweenService = hostOrGlobal(host, "TweenService")
		or getService(host, "TweenService", { "TweenService" })
	self.userInputService = getService(host, "UserInputService", { "UserInputService" })
	self.guiService = getService(host, "GuiService", { "GuiService" })
	self.contextActionService = getService(host, "ContextActionService", { "ContextActionService" })
	self.workspace = getService(host, "Workspace", { "Workspace", "workspace" })
	self.camera = host.Camera or host.camera
	if self.camera == nil and self.workspace ~= nil then
		local ok, current = pcall(function()
			return self.workspace.CurrentCamera
		end)
		if ok then
			self.camera = current
		end
	end
	self.clock = resolveClock(host.clock)
	self.task = if host.task ~= nil then host.task else envValue("task")
	local deferFn: any = host.defer
	if type(deferFn) ~= "function" then
		local taskDefer = if self.task ~= nil then self.task.defer else nil
		if type(taskDefer) == "function" then
			deferFn = function(fn: () -> ())
				taskDefer(fn)
			end
		else
			deferFn = function(fn: () -> ())
				fn()
			end
		end
	end
	self.defer = deferFn

	self.effectiveHost.Instance = self.Instance
	self.effectiveHost.Enum = self.Enum
	self.effectiveHost.Color3 = self.Color3
	self.effectiveHost.UDim = self.UDim
	self.effectiveHost.UDim2 = self.UDim2
	self.effectiveHost.Vector2 = self.Vector2
	self.effectiveHost.TweenService = self.TweenService
	self.effectiveHost.UserInputService = self.userInputService
	self.effectiveHost.GuiService = self.guiService
	self.effectiveHost.ContextActionService = self.contextActionService
	self.effectiveHost.Workspace = self.workspace

	self.connections = {}
	self.cameraConnection = nil
	self.watchedCamera = nil
	self.navigation = nil
	self.mounted = nil
	self.root = nil
	self.input = nil
	self.sendButton = nil
	self.sendIcon = nil
	self.iconPaths = {}
	self.sendLabel = ""
	self.sendEnabled = true
	self.lastSubmitAt = nil
	self.cooldownToken = 0
	self.busy = false
	self.isOpen = false
	self.destroyed = false
	self.text = ""
	self.placeholder = if type(options.placeholder) == "string"
		then options.placeholder
		else "Ask a question…"
	self.suggestions = sanitizeSuggestions(options.suggestions)
	self.maxLength = math.max(1, math.floor(tonumber(options.maxLength) or 200))
	self.cooldown = math.max(0, tonumber(options.cooldown) or 1.0)
	self.onSubmit = if type(options.onSubmit) == "function" then options.onSubmit else function() end

	self:_resolveTokens()
	self.reconciler = Reconciler.new({
		Instance = self.Instance,
		TweenService = self.TweenService,
		defer = self.defer,
	}, {
		renderElement = function(_el: any, _state: any, _scope: any): V.VNode?
			return nil
		end,
	})

	self:_render()

	if self.root ~= nil then
		local ok, handle = pcall(Navigation.attach, self.root, {
			host = self.effectiveHost,
			theme = self.theme,
			onBack = function()
				self:close()
			end,
		})
		if ok and handle ~= nil then
			self.navigation = handle
		end
	end

	self:_watchLayoutSignals()
	return self
end

function AskBar.open(self: any, prefill: string?)
	if self.destroyed then
		return
	end
	if prefill ~= nil then
		local value = self:_truncate(tostring(prefill))
		self.text = value
		if self.input ~= nil then
			pcall(function()
				self.input.Text = value
			end)
		end
	end
	self.isOpen = true
	self:_render()
	if not self:_isTouch() then
		self:_captureFocus()
	end
end

function AskBar.close(self: any)
	if self.destroyed then
		return
	end
	if not self.isOpen then
		return
	end
	self.isOpen = false
	self:_releaseFocus()
	self:_render()
end

function AskBar.setSuggestions(self: any, list: { string }?)
	if self.destroyed then
		return
	end
	self.suggestions = sanitizeSuggestions(list)
	self:_render()
end

function AskBar.setBusy(self: any, value: boolean)
	if self.destroyed then
		return
	end
	self.busy = value == true
	self:_render()
end

function AskBar.destroy(self: any)
	if self.destroyed then
		return
	end
	self.destroyed = true
	self.isOpen = false
	self.cooldownToken += 1

	self:_releaseFocus()

	for _, connection in self.connections do
		disconnect(connection)
	end
	table.clear(self.connections)
	if self.cameraConnection ~= nil then
		disconnect(self.cameraConnection)
		self.cameraConnection = nil
	end
	if self.navigation ~= nil then
		local handle = self.navigation
		self.navigation = nil
		local ok, destroyFn = pcall(function()
			return handle.destroy
		end)
		if ok and type(destroyFn) == "function" then
			pcall(destroyFn)
		end
	end

	local root = self.root
	if self.mounted ~= nil then
		local ok, mounted = pcall(Reconciler.unmount, self.reconciler, self.mounted)
		if not ok then
			local _ = mounted
		end
		self.mounted = nil
	end
	if root ~= nil then
		pcall(function()
			if root.Parent ~= nil then
				root.Parent = nil
			end
		end)
		pcall(function()
			if type(root.Destroy) == "function" then
				root:Destroy()
			end
		end)
	end

	self.root = nil
	self.input = nil
	self.sendButton = nil
	self.sendIcon = nil
	self.iconPaths = {}
end

-- Opens `askBar` whenever the ProximityPrompt triggers. Returns a disconnect function.
function AskBar.bindPrompt(prompt: any, askBar: any): () -> ()
	if prompt == nil or askBar == nil then
		return function() end
	end
	local signal: any = nil
	local ok = pcall(function()
		signal = prompt.Triggered
	end)
	if not ok or signal == nil then
		return function() end
	end
	local disconnected = false
	local connection = connect(signal, function()
		if disconnected or type(askBar.open) ~= "function" then
			return
		end
		pcall(askBar.open, askBar)
	end)
	if connection == nil then
		return function() end
	end
	return function()
		if disconnected then
			return
		end
		disconnected = true
		disconnect(connection)
	end
end

-- Opens `askBar` when `keyCode` is pressed, ignoring input while a TextBox has focus
-- (gameProcessedEvent) or the key does not match. Returns a disconnect function.
function AskBar.bindHotkey(keyCode: any, askBar: any, host: any?): () -> ()
	if keyCode == nil or askBar == nil then
		return function() end
	end
	local uis = getService(host, "UserInputService", { "UserInputService" })
	if uis == nil then
		return function() end
	end
	local signal: any = nil
	local okSig = pcall(function()
		signal = uis.InputBegan
	end)
	if not okSig or signal == nil then
		return function() end
	end
	local disconnected = false
	local connection = connect(signal, function(input: any, gameProcessed: boolean?)
		if disconnected or gameProcessed == true then
			return
		end
		if type(uis.GetFocusedTextBox) == "function" then
			local okFocus, focused = pcall(uis.GetFocusedTextBox, uis)
			if okFocus and focused ~= nil then
				return
			end
		end
		local inputKey: any = nil
		if input ~= nil then
			pcall(function()
				inputKey = input.KeyCode
			end)
		end
		if inputKey ~= keyCode then
			return
		end
		if type(askBar.open) == "function" then
			pcall(askBar.open, askBar)
		end
	end)
	if connection == nil then
		return function() end
	end
	return function()
		if disconnected then
			return
		end
		disconnected = true
		disconnect(connection)
	end
end

return AskBar
