--!strict
-- Blacksmith demo client: prompt-driven ask box, themed OpenUI answer panel,
-- server-forwarded actions, live theme cycling, and mirroring to the world sign.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI") :: any) :: any
local Themes = OpenUI.Themes or {}

local remotes = ReplicatedStorage:WaitForChild("BlacksmithRemotes")
local AskRemote = remotes:WaitForChild("Ask") :: RemoteEvent
local OpenAskRemote = remotes:WaitForChild("OpenAsk") :: RemoteEvent
local ReplyRemote = remotes:WaitForChild("Reply") :: RemoteEvent
local SignPublishRemote = remotes:WaitForChild("SignPublish") :: RemoteEvent

-- ── Theme helpers ────────────────────────────────────────────────────────────

local THEME_ORDER = { "clean", "fantasy", "scifi", "cartoon" }
local themeIndex = 2 -- start on fantasy; cycling follows the list order

local function getTheme(name: string): any
	local theme = Themes[name]
	if theme ~= nil then
		return theme
	end
	return Themes.fantasy or Themes.clean or {}
end

local currentThemeName = THEME_ORDER[themeIndex]
local currentTheme = getTheme(currentThemeName)

local function themeColor(theme: any, key: string, fallback: Color3): Color3
	local colors = if type(theme) == "table" then theme.color else nil
	local value = if type(colors) == "table" then colors[key] else nil
	return if typeof(value) == "Color3" then value else fallback
end

local function themeNumber(theme: any, section: string, key: string, fallback: number): number
	local group = if type(theme) == "table" then theme[section] else nil
	local value = if type(group) == "table" then group[key] else nil
	return if type(value) == "number" then value else fallback
end

local function toneColor(theme: any, toneName: string, field: string, fallback: Color3): Color3
	local tones = if type(theme) == "table" then theme.tone else nil
	local tone = if type(tones) == "table" then tones[toneName] else nil
	local value = if type(tone) == "table" then tone[field] else nil
	return if typeof(value) == "Color3" then value else fallback
end

local function applyFont(inst: any, theme: any, role: string, fallback: Enum.Font)
	local fonts = if type(theme) == "table" then theme.font else nil
	local font = if type(fonts) == "table" then fonts[role] else nil
	if font ~= nil then
		local ok = pcall(function()
			inst.FontFace = font
		end)
		if ok then
			return
		end
	end
	inst.Font = fallback
end

local function getViewport(): Vector2
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		return camera.ViewportSize
	end
	return Vector2.new(1280, 720)
end

-- ── Screen UI ────────────────────────────────────────────────────────────────

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "BrickbloomBlacksmith"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 20
screenGui.Parent = playerGui

local backdrop = Instance.new("Frame")
backdrop.Name = "Backdrop"
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BorderSizePixel = 0
backdrop.BackgroundColor3 = Color3.fromRGB(10, 8, 6)
backdrop.BackgroundTransparency = 0.35
backdrop.Visible = false
backdrop.Active = true
backdrop.ZIndex = 1
backdrop.Parent = screenGui

local panelContainer = Instance.new("Frame")
panelContainer.Name = "PanelContainer"
panelContainer.AnchorPoint = Vector2.new(0.5, 0.5)
panelContainer.BackgroundTransparency = 1
panelContainer.BorderSizePixel = 0
panelContainer.ClipsDescendants = false
panelContainer.Visible = false
panelContainer.ZIndex = 10
panelContainer.Parent = screenGui

local chromeBar = Instance.new("Frame")
chromeBar.Name = "ChromeBar"
chromeBar.Size = UDim2.new(1, 0, 0, 44)
chromeBar.BackgroundTransparency = 1
chromeBar.BorderSizePixel = 0
chromeBar.ZIndex = 3
chromeBar.Parent = panelContainer

local closeButton = Instance.new("TextButton")
closeButton.Name = "CloseButton"
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, 0, 0, 0)
closeButton.Size = UDim2.fromOffset(44, 44)
closeButton.Text = "✕"
closeButton.TextSize = 22
closeButton.AutoButtonColor = false
closeButton.BorderSizePixel = 0
closeButton.ZIndex = 4
closeButton.Parent = chromeBar
local closeCorner = Instance.new("UICorner")
closeCorner.Parent = closeButton
local closeStroke = Instance.new("UIStroke")
closeStroke.Parent = closeButton

local themeButton = Instance.new("TextButton")
themeButton.Name = "ThemeButton"
themeButton.Position = UDim2.new(0, 0, 0, 0)
themeButton.Size = UDim2.fromOffset(138, 44)
themeButton.Text = "🎨 " .. currentThemeName
themeButton.TextSize = 15
themeButton.AutoButtonColor = false
themeButton.BorderSizePixel = 0
themeButton.ZIndex = 4
themeButton.Parent = chromeBar
local themeCorner = Instance.new("UICorner")
themeCorner.Parent = themeButton
local themeStroke = Instance.new("UIStroke")
themeStroke.Parent = themeButton

local panelContent = Instance.new("Frame")
panelContent.Name = "PanelContent"
panelContent.Position = UDim2.new(0, 0, 0, 48)
panelContent.Size = UDim2.new(1, 0, 1, -48)
panelContent.BackgroundTransparency = 1
panelContent.BorderSizePixel = 0
panelContent.ClipsDescendants = false
panelContent.ZIndex = 2
panelContent.Parent = panelContainer

local loadingFrame = Instance.new("Frame")
loadingFrame.Name = "Loading"
loadingFrame.AnchorPoint = Vector2.new(0.5, 0.5)
loadingFrame.Position = UDim2.new(0.5, 0, 0.5, 24)
loadingFrame.Size = UDim2.fromOffset(260, 64)
loadingFrame.BorderSizePixel = 0
loadingFrame.Visible = false
loadingFrame.ZIndex = 5
loadingFrame.Parent = panelContainer
local loadingCorner = Instance.new("UICorner")
loadingCorner.Parent = loadingFrame
local loadingStroke = Instance.new("UIStroke")
loadingStroke.Parent = loadingFrame

local loadingLabel = Instance.new("TextLabel")
loadingLabel.Name = "LoadingLabel"
loadingLabel.Size = UDim2.fromScale(1, 1)
loadingLabel.BackgroundTransparency = 1
loadingLabel.Text = "Brom is thinking…"
loadingLabel.TextSize = 18
loadingLabel.TextWrapped = true
loadingLabel.Parent = loadingFrame

local askBar = Instance.new("Frame")
askBar.Name = "AskBar"
askBar.AnchorPoint = Vector2.new(0.5, 1)
askBar.Position = UDim2.new(0.5, 0, 1, -16)
askBar.Size = UDim2.fromOffset(520, 64)
askBar.BorderSizePixel = 0
askBar.Visible = false
askBar.ZIndex = 12
askBar.Parent = screenGui

local askBarCorner = Instance.new("UICorner")
askBarCorner.Parent = askBar
local askBarStroke = Instance.new("UIStroke")
askBarStroke.Parent = askBar

local askPadding = Instance.new("UIPadding")
askPadding.PaddingTop = UDim.new(0, 8)
askPadding.PaddingBottom = UDim.new(0, 8)
askPadding.PaddingLeft = UDim.new(0, 8)
askPadding.PaddingRight = UDim.new(0, 8)
askPadding.Parent = askBar

local askLayout = Instance.new("UIListLayout")
askLayout.FillDirection = Enum.FillDirection.Horizontal
askLayout.SortOrder = Enum.SortOrder.LayoutOrder
askLayout.VerticalAlignment = Enum.VerticalAlignment.Center
askLayout.Padding = UDim.new(0, 8)
askLayout.Parent = askBar

local askInput = Instance.new("TextBox")
askInput.Name = "AskInput"
askInput.LayoutOrder = 1
askInput.Size = UDim2.new(1, -112, 0, 48)
askInput.ClearTextOnFocus = false
askInput.Text = ""
askInput.PlaceholderText = "Ask Brom about swords, shields, or quests…"
askInput.TextWrapped = false
askInput.MultiLine = false
askInput.TextXAlignment = Enum.TextXAlignment.Left
askInput.TextTruncate = Enum.TextTruncate.AtEnd
askInput.TextSize = 18
askInput.BorderSizePixel = 0
askInput.Parent = askBar

local askInputCorner = Instance.new("UICorner")
askInputCorner.Parent = askInput
local askInputStroke = Instance.new("UIStroke")
askInputStroke.Parent = askInput
local askInputPadding = Instance.new("UIPadding")
askInputPadding.PaddingLeft = UDim.new(0, 10)
askInputPadding.PaddingRight = UDim.new(0, 10)
askInputPadding.PaddingTop = UDim.new(0, 4)
askInputPadding.PaddingBottom = UDim.new(0, 4)
askInputPadding.Parent = askInput

local sendButton = Instance.new("TextButton")
sendButton.Name = "SendButton"
sendButton.LayoutOrder = 2
sendButton.Size = UDim2.fromOffset(88, 48)
sendButton.Text = "Ask"
sendButton.TextSize = 17
sendButton.AutoButtonColor = false
sendButton.BorderSizePixel = 0
sendButton.Parent = askBar
local sendCorner = Instance.new("UICorner")
sendCorner.Parent = sendButton
local sendStroke = Instance.new("UIStroke")
sendStroke.Parent = sendButton

local toast = Instance.new("Frame")
toast.Name = "Toast"
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0, 18)
toast.Size = UDim2.fromOffset(420, 52)
toast.BorderSizePixel = 0
toast.Visible = false
toast.ZIndex = 30
toast.Parent = screenGui
local toastCorner = Instance.new("UICorner")
toastCorner.CornerRadius = UDim.new(0, 12)
toastCorner.Parent = toast
local toastStroke = Instance.new("UIStroke")
toastStroke.Thickness = 2
toastStroke.Parent = toast
local toastPadding = Instance.new("UIPadding")
toastPadding.PaddingLeft = UDim.new(0, 12)
toastPadding.PaddingRight = UDim.new(0, 12)
toastPadding.PaddingTop = UDim.new(0, 6)
toastPadding.PaddingBottom = UDim.new(0, 6)
toastPadding.Parent = toast

local toastLabel = Instance.new("TextLabel")
toastLabel.Name = "ToastLabel"
toastLabel.Size = UDim2.fromScale(1, 1)
toastLabel.BackgroundTransparency = 1
toastLabel.Text = ""
toastLabel.TextSize = 16
toastLabel.TextWrapped = true
toastLabel.Parent = toast

local function applyChromeTheme(theme: any)
	local radiusMd = themeNumber(theme, "radius", "md", 14)
	local radiusSm = themeNumber(theme, "radius", "sm", 10)
	local strokeThick = themeNumber(theme, "stroke", "thick", 2)
	local surface = themeColor(theme, "surface", Color3.fromRGB(36, 28, 20))
	local surfaceAlt = themeColor(theme, "surfaceAlt", Color3.fromRGB(52, 41, 30))
	local surfaceSunken = themeColor(theme, "surfaceSunken", Color3.fromRGB(24, 19, 14))
	local border = themeColor(theme, "border", Color3.fromRGB(150, 118, 70))
	local text = themeColor(theme, "text", Color3.fromRGB(245, 236, 220))
	local textMuted = themeColor(theme, "textMuted", Color3.fromRGB(186, 170, 148))
	local textOnAccent = themeColor(theme, "textOnAccent", Color3.fromRGB(255, 255, 255))
	local primaryFill = toneColor(theme, "primary", "fill", Color3.fromRGB(190, 132, 48))
	local primaryStroke = toneColor(theme, "primary", "stroke", Color3.fromRGB(110, 70, 22))
	local primaryText = toneColor(theme, "primary", "text", textOnAccent)

	backdrop.BackgroundColor3 = themeColor(theme, "backdrop", Color3.fromRGB(10, 8, 6))

	closeButton.BackgroundColor3 = surfaceAlt
	closeButton.TextColor3 = text
	closeCorner.CornerRadius = UDim.new(0, radiusSm)
	closeStroke.Color = border
	closeStroke.Thickness = strokeThick
	applyFont(closeButton, theme, "heading", Enum.Font.GothamBold)

	themeButton.BackgroundColor3 = surfaceAlt
	themeButton.TextColor3 = text
	themeCorner.CornerRadius = UDim.new(0, radiusSm)
	themeStroke.Color = border
	themeStroke.Thickness = strokeThick
	applyFont(themeButton, theme, "heading", Enum.Font.GothamBold)

	loadingFrame.BackgroundColor3 = surfaceAlt
	loadingCorner.CornerRadius = UDim.new(0, radiusMd)
	loadingStroke.Color = border
	loadingStroke.Thickness = strokeThick
	loadingLabel.TextColor3 = text
	applyFont(loadingLabel, theme, "body", Enum.Font.GothamMedium)

	askBar.BackgroundColor3 = surface
	askBarCorner.CornerRadius = UDim.new(0, radiusMd)
	askBarStroke.Color = border
	askBarStroke.Thickness = strokeThick

	askInput.BackgroundColor3 = surfaceSunken
	askInput.TextColor3 = text
	askInput.PlaceholderColor3 = textMuted
	askInput.TextSize = math.clamp(themeNumber(theme, "text", "md", 18), 14, 20)
	askInputCorner.CornerRadius = UDim.new(0, radiusSm)
	askInputStroke.Color = border
	askInputStroke.Thickness = strokeThick
	applyFont(askInput, theme, "body", Enum.Font.Gotham)

	sendButton.BackgroundColor3 = primaryFill
	sendButton.TextColor3 = primaryText
	sendCorner.CornerRadius = UDim.new(0, radiusSm)
	sendStroke.Color = primaryStroke
	sendStroke.Thickness = strokeThick
	applyFont(sendButton, theme, "heading", Enum.Font.GothamBold)
end

-- ── Layout ───────────────────────────────────────────────────────────────────

local function updateLayout()
	local viewport = getViewport()
	local vw = math.max(viewport.X, 240)
	local vh = math.max(viewport.Y, 240)

	local askWidth = math.clamp(vw - 24, 260, 560)
	askBar.Size = UDim2.fromOffset(math.floor(askWidth), 64)
	toast.Size = UDim2.fromOffset(math.floor(math.clamp(vw - 32, 200, 420)), 52)

	-- Leave room for the ask bar so the panel never hides behind it on phones.
	local usableHeight = math.max(180, vh - 96)
	local width = math.min(420, math.max(260, vw - 24))
	local height = math.min(640, math.max(200, usableHeight - 24))
	panelContainer.Size = UDim2.fromOffset(math.floor(width), math.floor(height))
	panelContainer.Position = UDim2.fromOffset(math.floor(vw / 2), math.floor(12 + height / 2))
end

updateLayout()
applyChromeTheme(currentTheme)
themeButton.Text = "🎨 " .. currentThemeName

local watchedCamera: Camera? = nil
local function watchCamera()
	local camera = Workspace.CurrentCamera
	if camera ~= nil and camera ~= watchedCamera then
		watchedCamera = camera
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateLayout)
		updateLayout()
	end
end
watchCamera()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)

-- ── Toast ────────────────────────────────────────────────────────────────────

local toastSerial = 0

local function showToast(message: string, ok: boolean)
	toastSerial += 1
	local serial = toastSerial
	local theme = currentTheme
	local fill = if ok
		then toneColor(theme, "success", "fill", Color3.fromRGB(46, 125, 78))
		else toneColor(theme, "danger", "fill", Color3.fromRGB(160, 52, 48))
	local textColor = if ok
		then toneColor(theme, "success", "text", Color3.fromRGB(255, 255, 255))
		else toneColor(theme, "danger", "text", Color3.fromRGB(255, 255, 255))
	local strokeColor = if ok
		then toneColor(theme, "success", "stroke", Color3.fromRGB(24, 72, 42))
		else toneColor(theme, "danger", "stroke", Color3.fromRGB(90, 26, 24))

	toast.BackgroundColor3 = fill
	toastStroke.Color = strokeColor
	toastLabel.TextColor3 = textColor
	toastLabel.Text = message
	applyFont(toastLabel, theme, "body", Enum.Font.GothamMedium)
	toast.Visible = true

	task.delay(3.2, function()
		if toastSerial == serial then
			toast.Visible = false
		end
	end)
end

-- ── OpenUI client and sessions ──────────────────────────────────────────────

local activeSession: any = nil
local currentAnswerId: any = nil
local awaitingAnswer = false
local pendingThemeRefresh = false
local lastPublishedText = ""
local lastPublishedStreaming = true
local lastPublishAt = 0

local function platformInfo()
	return {
		viewport = getViewport(),
		touch = UserInputService.TouchEnabled,
		gamepad = UserInputService.GamepadEnabled,
	}
end

local client: any = nil

local function newSessionForAnswer(id: any)
	local sessionTheme = currentTheme
	local session = OpenUI.Session.new({
		parent = panelContent,
		library = OpenUI.library,
		theme = sessionTheme,
		platform = platformInfo(),
		callbacks = {
			onAction = function(event: any)
				if client ~= nil and id ~= nil then
					pcall(function()
						client:sendAction(id, event)
					end)
				end
			end,
			onError = function(errors: any)
				warn("[Blacksmith] OpenUI render error: " .. tostring(errors))
			end,
		},
	})
	return session
end

client = OpenUI.Client.new({
	onAnswer = function(id: any)
		if activeSession ~= nil then
			pcall(function()
				activeSession:destroy()
			end)
			activeSession = nil
		end
		currentAnswerId = id
		awaitingAnswer = false
		loadingFrame.Visible = false
		panelContainer.Visible = true
		backdrop.Visible = true

		local session = newSessionForAnswer(id)
		activeSession = session
		lastPublishedText = ""
		lastPublishedStreaming = true
		lastPublishAt = os.clock()
		return session
	end,
})

local function refreshSessionTheme()
	if activeSession == nil or activeSession.destroyed then
		return
	end
	local text = if type(activeSession.text) == "string" then activeSession.text else ""
	local streaming = activeSession.streaming ~= false
	if streaming then
		pendingThemeRefresh = true
		return
	end
	if text == "" then
		return
	end

	pendingThemeRefresh = false
	local id = currentAnswerId
	pcall(function()
		activeSession:destroy()
	end)
	activeSession = nil
	activeSession = newSessionForAnswer(id)
	activeSession:setResponse(text, false)
	lastPublishedText = text
	lastPublishedStreaming = false
	lastPublishAt = os.clock()
	SignPublishRemote:FireServer(text, false, currentThemeName)
end

local function cycleTheme()
	themeIndex = (themeIndex % #THEME_ORDER) + 1
	currentThemeName = THEME_ORDER[themeIndex]
	currentTheme = getTheme(currentThemeName)
	applyChromeTheme(currentTheme)
	themeButton.Text = "🎨 " .. currentThemeName
	refreshSessionTheme()
end

-- Keep the world sign in sync with the panel as the answer streams in.
RunService.Heartbeat:Connect(function()
	if activeSession == nil or activeSession.destroyed then
		return
	end
	local text = if type(activeSession.text) == "string" then activeSession.text else ""
	local streaming = activeSession.streaming ~= false

	if pendingThemeRefresh and not streaming and text ~= "" then
		pendingThemeRefresh = false
		local id = currentAnswerId
		pcall(function()
			activeSession:destroy()
		end)
		activeSession = newSessionForAnswer(id)
		activeSession:setResponse(text, false)
		lastPublishedText = text
		lastPublishedStreaming = false
		lastPublishAt = os.clock()
		SignPublishRemote:FireServer(text, false, currentThemeName)
		return
	end

	if text ~= "" and (text ~= lastPublishedText or streaming ~= lastPublishedStreaming) then
		local now = os.clock()
		if not streaming or now - lastPublishAt >= 0.12 then
			lastPublishedText = text
			lastPublishedStreaming = streaming
			lastPublishAt = now
			SignPublishRemote:FireServer(text, streaming, currentThemeName)
		end
	end
end)

-- ── Asking, closing, prompts ─────────────────────────────────────────────────

local function submitAsk()
	local text = string.gsub(askInput.Text, "^%s+", "")
	text = string.gsub(text, "%s+$", "")
	if text == "" then
		showToast("Ask Brom a question first.", false)
		return
	end
	if #text > 500 then
		showToast("Keep it under 500 characters.", false)
		return
	end

	askInput.Text = ""
	if askInput:IsFocused() then
		askInput:ReleaseFocus()
	end

	if activeSession ~= nil then
		pcall(function()
			activeSession:destroy()
		end)
		activeSession = nil
	end
	currentAnswerId = nil
	pendingThemeRefresh = false
	awaitingAnswer = true
	lastPublishedText = ""
	lastPublishedStreaming = true
	loadingFrame.Visible = true
	panelContainer.Visible = true
	backdrop.Visible = true

	AskRemote:FireServer(text)
end

local function closeDialog()
	askBar.Visible = false
	panelContainer.Visible = false
	backdrop.Visible = false
	if askInput:IsFocused() then
		askInput:ReleaseFocus()
	end
end

sendButton.Activated:Connect(submitAsk)
askInput.FocusLost:Connect(function(enterPressed: boolean)
	if enterPressed then
		submitAsk()
	end
end)
closeButton.Activated:Connect(closeDialog)
themeButton.Activated:Connect(cycleTheme)

OpenAskRemote.OnClientEvent:Connect(function()
	askBar.Visible = true
	applyChromeTheme(currentTheme)
	if activeSession ~= nil and type(activeSession.text) == "string" and activeSession.text ~= "" then
		panelContainer.Visible = true
		backdrop.Visible = true
	end
	if not UserInputService.TouchEnabled then
		task.defer(function()
			if askInput.Parent ~= nil then
				askInput:CaptureFocus()
			end
		end)
	end
end)

ReplyRemote.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local ok = payload.ok == true
	local message = if type(payload.message) == "string"
		then payload.message
		elseif ok then "Done!"
		else "Something went wrong."
	showToast(message, ok)

	if not ok and payload.source == "ask" and awaitingAnswer then
		awaitingAnswer = false
		loadingFrame.Visible = false
		if activeSession == nil then
			panelContainer.Visible = false
			backdrop.Visible = false
			askBar.Visible = true
		end
	end
end)

-- Esc / ButtonB close the dialog, T cycles the theme.
local function onCloseAction(
	_actionName: string,
	inputState: Enum.UserInputState,
	_inputObject: InputObject
): Enum.ContextActionResult
	if inputState == Enum.UserInputState.Begin then
		closeDialog()
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function onThemeAction(
	_actionName: string,
	inputState: Enum.UserInputState,
	_inputObject: InputObject
): Enum.ContextActionResult
	if inputState == Enum.UserInputState.Begin then
		if UserInputService:GetFocusedTextBox() ~= nil then
			return Enum.ContextActionResult.Pass
		end
		cycleTheme()
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

ContextActionService:BindActionAtPriority(
	"BlacksmithClose",
	onCloseAction,
	false,
	3000,
	Enum.KeyCode.Escape,
	Enum.KeyCode.ButtonB
)
ContextActionService:BindAction("BlacksmithTheme", onThemeAction, false, Enum.KeyCode.T)
