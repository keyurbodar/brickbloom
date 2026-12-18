--!strict
local requireModule: any = require
local roblox: any = requireModule("@lune/roblox")
local T = require("../t")
local PanelHost = require("../../src/OpenUI/render/panel-host")

local Instance = roblox.Instance
local Enum = roblox.Enum
local Color3 = roblox.Color3
local UDim = roblox.UDim
local UDim2 = roblox.UDim2
local Vector2 = roblox.Vector2

local function approx(actual: number, expected: number, label: string?)
	if math.abs(actual - expected) > 0.001 then
		error(
			string.format("%sexpected %.4f, got %.4f", if label then label .. ": " else "", expected, actual),
			2
		)
	end
end

local function approxColor(actual: any, expected: any, label: string?)
	T.ok(actual ~= nil, (label or "color") .. " is nil")
	approx(actual.R, expected.R, (label or "color") .. ".R")
	approx(actual.G, expected.G, (label or "color") .. ".G")
	approx(actual.B, expected.B, (label or "color") .. ".B")
end

local function makeSignal(): any
	local signal: any = { handlers = {}, disconnected = 0 }
	function signal:Connect(fn: any)
		local connection = { Connected = true }
		function connection:Disconnect()
			if not self.Connected then
				return
			end
			self.Connected = false
			signal.disconnected += 1
			for i, entry in signal.handlers do
				if entry.connection == self then
					table.remove(signal.handlers, i)
					break
				end
			end
		end
		table.insert(signal.handlers, { connection = connection, fn = fn })
		return connection
	end
	function signal:Fire(...: any)
		local snapshot = table.clone(signal.handlers)
		for _, entry in snapshot do
			if entry.connection.Connected then
				entry.fn(...)
			end
		end
	end
	function signal:activeCount(): number
		local count = 0
		for _, entry in signal.handlers do
			if entry.connection.Connected then
				count += 1
			end
		end
		return count
	end
	return signal
end

local function makeCamera(width: number, height: number): any
	local camera: any = {
		ViewportSize = Vector2.new(width, height),
		_viewportSignal = makeSignal(),
	}
	function camera:GetPropertyChangedSignal(prop: string): any
		if prop == "ViewportSize" then
			return self._viewportSignal
		end
		return makeSignal()
	end
	function camera:setViewport(w: number, h: number)
		self.ViewportSize = Vector2.new(w, h)
		self._viewportSignal:Fire()
	end
	return camera
end

local function makeWorkspace(camera: any): any
	local workspace: any = { CurrentCamera = camera, _cameraSignal = makeSignal() }
	function workspace:GetPropertyChangedSignal(prop: string): any
		if prop == "CurrentCamera" then
			return self._cameraSignal
		end
		return makeSignal()
	end
	function workspace:setCamera(nextCamera: any)
		self.CurrentCamera = nextCamera
		self._cameraSignal:Fire()
	end
	return workspace
end

local function makeUserInputService(fields: { [string]: any }?): any
	local uis: any = {
		PreferredInput = nil,
		GamepadEnabled = false,
		TouchEnabled = false,
		MouseEnabled = true,
		_propSignals = {},
		LastInputTypeChanged = makeSignal(),
	}
	if fields ~= nil then
		for key, value in fields do
			uis[key] = value
		end
	end
	function uis:GetPropertyChangedSignal(prop: string): any
		local signal = self._propSignals[prop]
		if signal == nil then
			signal = makeSignal()
			self._propSignals[prop] = signal
		end
		return signal
	end
	function uis:setPreferredInput(value: any)
		self.PreferredInput = value
		local signal = self._propSignals.PreferredInput
		if signal ~= nil then
			signal:Fire()
		end
	end
	function uis:sendLastInput(inputType: any, preferred: any?)
		if preferred ~= nil then
			self.PreferredInput = preferred
		end
		self.LastInputTypeChanged:Fire(inputType)
	end
	return uis
end

local function makeGuiService(options: { reducedMotion: boolean? }?): any
	local opts: any = options or {}
	local guiService: any = {
		ReducedMotionEnabled = opts.reducedMotion == true,
		SelectedObject = nil,
		selectCalls = {},
	}
	function guiService:GetGuiInset(): any
		return Vector2.new(0, 0), Vector2.new(0, 0)
	end
	function guiService:Select(parent: any)
		table.insert(self.selectCalls, parent)
		self.SelectedObject = parent
	end
	function guiService:GetPropertyChangedSignal(_prop: string): any
		return makeSignal()
	end
	return guiService
end

local function makeContextActionService(): any
	local cas: any = { actions = {}, unbound = {} }
	function cas:BindActionAtPriority(
		name: string,
		handler: any,
		_createTouch: boolean,
		priority: number,
		...: any
	)
		self.actions[name] = {
			name = name,
			handler = handler,
			priority = priority,
			inputs = { ... },
		}
	end
	function cas:BindAction(name: string, handler: any, _createTouch: boolean, ...: any)
		self.actions[name] = {
			name = name,
			handler = handler,
			priority = 1,
			inputs = { ... },
		}
	end
	function cas:UnbindAction(name: string)
		self.actions[name] = nil
		table.insert(self.unbound, name)
	end
	return cas
end

local TweenInfoFake = {
	new = function(duration: number, style: any, direction: any)
		return { Time = duration, Duration = duration, EasingStyle = style, EasingDirection = direction }
	end,
}

local function makeTweenService(): any
	local tweenService: any = { created = {} }
	function tweenService:Create(instance: any, info: any, goals: any): any
		local completed = makeSignal()
		local tween: any = {
			instance = instance,
			info = info,
			goals = goals,
			completed = completed,
			Completed = completed,
			played = false,
			cancelled = false,
		}
		function tween:Play()
			self.played = true
		end
		function tween:Cancel()
			self.cancelled = true
		end
		function tween:finish()
			self.instance.Position = self.goals.Position
			self.completed:Fire()
		end
		table.insert(tweenService.created, tween)
		return tween
	end
	return tweenService
end

local function makeTheme(options: { shadow: boolean? }?): any
	local opts: any = options or {}
	local theme: any = {
		name = "test",
		font = {
			heading = nil,
			body = nil,
		},
		text = { xs = 14, sm = 16, md = 18, lg = 22, xl = 28, xxl = 36 },
		space = { xs = 4, sm = 8, md = 12, lg = 16, xl = 24 },
		radius = { sm = 8, md = 14, lg = 18, pill = 999 },
		stroke = { thin = 2, thick = 4 },
		color = {
			surface = Color3.fromRGB(27, 31, 42),
			surfaceAlt = Color3.fromRGB(37, 43, 58),
			border = Color3.fromRGB(15, 18, 27),
			text = Color3.fromRGB(255, 255, 255),
			textMuted = Color3.fromRGB(184, 192, 212),
			shadow = if opts.shadow == false then nil else Color3.fromRGB(0, 0, 0),
		},
		tone = {
			primary = { fill = Color3.fromRGB(37, 99, 235) },
		},
	}
	return theme
end

local function makeHost(options: { [string]: any }?)
	local opts: { [string]: any } = if options ~= nil then options else {}
	local playerGui = opts.PlayerGui or Instance.new("PlayerGui")
	local camera = opts.Camera or makeCamera(opts.width or 1280, opts.height or 720)
	local workspace = opts.Workspace or makeWorkspace(camera)
	local userInputService = opts.UserInputService
		or makeUserInputService({ PreferredInput = Enum.PreferredInput.KeyboardAndMouse })
	local guiService = opts.GuiService or makeGuiService()
	local contextActionService = opts.ContextActionService or makeContextActionService()
	local tweenService = opts.TweenService or makeTweenService()
	local host: any = {
		Instance = Instance,
		Enum = Enum,
		Color3 = Color3,
		UDim = UDim,
		UDim2 = UDim2,
		Vector2 = Vector2,
		TweenInfo = TweenInfoFake,
		PlayerGui = playerGui,
		GuiService = guiService,
		Workspace = workspace,
		Camera = camera,
		TweenService = tweenService,
		UserInputService = userInputService,
		ContextActionService = contextActionService,
	}
	return host
end

local function expectButtonGlyph(button: any, glyph: string, label: string)
	if button.Text == "" then
		local icon = button:FindFirstChild("Icon")
		T.ok(icon ~= nil, label .. " should have an Icon child when its text is empty")
		T.ok(icon:FindFirstChildWhichIsA("Path2D") ~= nil, label .. " should contain a vector Path2D icon")
	else
		T.eq(button.Text, glyph, label)
	end
end

return function(it)
	it("creates a safe-area ScreenGui with desktop right side sheet and themed chrome", function()
		local host = makeHost()
		local theme = makeTheme()
		local panel = PanelHost.new({ host = host, theme = theme, displayOrder = 42 })

		T.ok(panel.screenGui ~= nil)
		T.ok(host.PlayerGui:FindFirstChildOfClass("ScreenGui") == panel.screenGui)
		T.eq(panel.screenGui.ResetOnSpawn, false)
		T.eq(panel.screenGui.DisplayOrder, 42)
		T.eq(panel.screenGui.ScreenInsets, Enum.ScreenInsets.CoreUISafeInsets)
		T.eq(panel.screenGui.SafeAreaCompatibility, Enum.SafeAreaCompatibility.None)
		T.eq(panel.screenGui.IgnoreGuiInset, false)
		T.eq(panel.screenGui.ZIndexBehavior, Enum.ZIndexBehavior.Sibling)

		T.eq(panel.mode, "side")
		T.eq(panel:contentWidth(), panel.layoutInfo.width - panel.padding * 2)
		T.ok(panel:contentWidth() > 0 and panel:contentWidth() < panel.layoutInfo.width)
		local container = panel.container
		T.eq(container.Visible, false)
		T.eq(container.BackgroundColor3, theme.color.surface)
		approx(container.AnchorPoint.X, 1)
		approx(container.AnchorPoint.Y, 0)
		-- 1280 * 0.28 = 358.4, clamped to 360.
		T.eq(container.Size.X.Scale, 0)
		T.eq(container.Size.X.Offset, 360)
		T.eq(container.Size.Y.Scale, 1)
		T.eq(container.Size.Y.Offset, -24)
		T.eq(container.Position.X.Scale, 1)
		T.eq(container.Position.X.Offset, -12)
		T.eq(container.Position.Y.Scale, 0)
		T.eq(container.Position.Y.Offset, 12)

		local corner = container:FindFirstChildOfClass("UICorner")
		T.ok(corner ~= nil)
		T.eq(corner.CornerRadius.Offset, theme.radius.lg)
		local stroke = container:FindFirstChildOfClass("UIStroke")
		T.ok(stroke ~= nil)
		approxColor(stroke.Color, theme.color.border, "stroke")
		T.eq(stroke.Thickness, theme.stroke.thin)

		T.ok(panel.shadow ~= nil)
		approxColor(panel.shadow.BackgroundColor3, theme.color.shadow, "shadow")
		T.eq(panel.shadow.Parent, panel.screenGui)

		expectButtonGlyph(panel.closeButton, "✕", "CloseButton")
		T.eq(panel.closeButton.Parent, panel.header)
		expectButtonGlyph(panel.backButton, "‹", "BackButton")
		expectButtonGlyph(panel.forwardButton, "›", "ForwardButton")
		T.eq(panel.backButton.Visible, false)
		T.eq(panel.forwardButton.Visible, false)
		T.eq(panel.streamingDot.Visible, false)
		T.eq(panel.dragHandle.Visible, false)
		T.eq(panel.scroll.AutomaticCanvasSize, Enum.AutomaticSize.Y)
		T.eq(panel.scroll.ScrollingDirection, Enum.ScrollingDirection.Y)

		panel:destroy()
		T.eq(panel.screenGui, nil)
		T.eq(host.PlayerGui:FindFirstChildOfClass("ScreenGui"), nil)
	end)

	it("omits the shadow when the theme has no shadow token", function()
		local host = makeHost()
		local panel = PanelHost.new({ host = host, theme = makeTheme({ shadow = false }) })
		T.eq(panel.shadow, nil)
		T.eq(panel.screenGui.DisplayOrder, 10)
		panel:destroy()
	end)

	it("uses a bottom sheet with drag handle on touch or narrow viewports", function()
		local touchHost = makeHost({ width = 390, height = 844 })
		local touchPanel = PanelHost.new({
			host = touchHost,
			theme = makeTheme(),
			platform = "touch",
		})
		T.eq(touchPanel.mode, "bottom")
		local container = touchPanel.container
		approx(container.AnchorPoint.X, 0)
		approx(container.AnchorPoint.Y, 1)
		T.eq(container.Size.X.Scale, 1)
		T.eq(container.Size.X.Offset, -12)
		T.eq(container.Size.Y.Scale, 0)
		T.eq(container.Size.Y.Offset, math.floor(844 * 0.62 + 0.5))
		T.eq(container.Position.X.Scale, 0)
		T.eq(container.Position.X.Offset, 6)
		T.eq(container.Position.Y.Scale, 1)
		T.eq(container.Position.Y.Offset, -6)
		T.eq(touchPanel.dragHandle.Visible, true)
		touchPanel:destroy()

		local narrowHost = makeHost({ width = 600, height = 800 })
		local narrowPanel = PanelHost.new({ host = narrowHost, theme = makeTheme() })
		T.eq(narrowPanel.mode, "bottom")
		T.eq(narrowPanel.dragHandle.Visible, true)
		narrowPanel:destroy()

		local wideHost = makeHost({ width = 701, height = 800 })
		local widePanel = PanelHost.new({ host = wideHost, theme = makeTheme() })
		T.eq(widePanel.mode, "side")
		T.eq(widePanel.dragHandle.Visible, false)
		widePanel:destroy()
	end)

	it("opens one answer at a time, tracks streaming, closes with a slide and reopens", function()
		local host = makeHost()
		local closeCount = 0
		local panel = PanelHost.new({
			host = host,
			theme = makeTheme(),
			onClose = function()
				closeCount += 1
			end,
		})

		local frame1 = panel:open("a1")
		panel:track("a1", function() end)
		T.eq(frame1.Parent, panel.scroll)
		T.eq(frame1.Visible, true)
		T.eq(panel.container.Visible, true)
		T.eq(panel.backButton.Visible, false)

		panel:setStreaming("a1", true)
		T.eq(panel.streamingDot.Visible, true)
		panel:setStreaming("a1", false)
		T.eq(panel.streamingDot.Visible, false)

		local frame2 = panel:open("a2")
		T.eq(frame1.Visible, false)
		T.eq(frame1.Parent, panel.historyStore)
		T.eq(frame2.Visible, true)
		T.eq(frame2.Parent, panel.scroll)
		T.eq(panel.backButton.Visible, true)
		T.eq(panel.forwardButton.Visible, true)

		-- Streaming state is stored per answer and reflected when it becomes current again.
		panel:setStreaming("a1", true)
		T.eq(panel.streamingDot.Visible, false)
		panel:setStreaming("a2", true)
		T.eq(panel.streamingDot.Visible, true)

		local tweenService = host.TweenService
		panel:close()
		T.eq(closeCount, 1)
		T.eq(panel.container.Visible, true)
		-- One tween for the sheet and one for its shadow.
		T.eq(#tweenService.created, 2)
		local slide = tweenService.created[1]
		T.ok(slide.played)
		approx(slide.info.Duration, 0.18, "slide duration")
		-- The sheet slides to the right, off screen.
		T.eq(slide.goals.Position.X.Scale, 1)
		T.ok(slide.goals.Position.X.Offset > panel.container.Size.X.Offset)

		slide:finish()
		T.eq(panel.container.Visible, false)
		T.eq(panel.shadow.Visible, false)

		-- Closing again does not double-fire onClose.
		panel:close()
		T.eq(closeCount, 1)

		-- Reopening shows the latest answer and restores the on-screen position.
		local frame3 = panel:open("a3")
		T.eq(panel.container.Visible, true)
		T.eq(panel.container.Position.X.Offset, -12)
		T.eq(frame3.Visible, true)
		T.eq(frame2.Visible, false)
		T.eq(frame1.Visible, false)
		panel:destroy()
	end)

	it("evicts history beyond maxHistory, runs cleanup callbacks and supports back/forward", function()
		local host = makeHost()
		local cleanups: { string } = {}
		local panel = PanelHost.new({ host = host, theme = makeTheme(), maxHistory = 2 })

		local frame1 = panel:open("a1")
		panel:track("a1", function()
			table.insert(cleanups, "a1")
		end)
		local frame2 = panel:open("a2")
		panel:track("a2", function()
			table.insert(cleanups, "a2")
		end)
		T.eq(#cleanups, 0)

		local frame3 = panel:open("a3")
		panel:track("a3", function()
			table.insert(cleanups, "a3")
		end)
		T.eq(table.concat(cleanups, ","), "a1")
		T.eq(frame1.Parent, nil)
		T.eq(frame2.Parent, panel.historyStore)
		T.eq(frame3.Parent, panel.scroll)

		panel:back()
		T.eq(frame2.Parent, panel.scroll)
		T.eq(frame2.Visible, true)
		T.eq(frame3.Visible, false)
		T.eq(frame3.Parent, panel.historyStore)
		T.eq(panel.forwardButton.Visible, true)

		panel:forward()
		T.eq(frame3.Parent, panel.scroll)
		T.eq(frame3.Visible, true)
		T.eq(frame2.Visible, false)

		local frame4 = panel:open("a4")
		panel:track("a4", function()
			table.insert(cleanups, "a4")
		end)
		T.eq(table.concat(cleanups, ","), "a1,a2")
		T.eq(frame2.Parent, nil)
		T.eq(frame4.Visible, true)
		T.eq(frame3.Visible, false)

		panel:destroy()
		T.eq(table.concat(cleanups, ","), "a1,a2,a3,a4")
		T.eq(frame3.Parent, nil)
		T.eq(frame4.Parent, nil)
	end)

	it("re-layouts on viewport changes and platform changes", function()
		local host = makeHost({ width = 1280, height = 720 })
		local panel = PanelHost.new({ host = host, theme = makeTheme() })
		T.eq(panel.mode, "side")
		T.eq(panel.container.Size.X.Offset, 360)

		host.Camera:setViewport(1500, 800)
		T.eq(panel.container.Size.X.Offset, 420)
		T.eq(panel.container.Size.Y.Offset, -24)

		host.Camera:setViewport(1600, 800)
		T.eq(panel.container.Size.X.Offset, 440)

		host.Camera:setViewport(640, 800)
		T.eq(panel.mode, "bottom")
		T.eq(panel.container.AnchorPoint.Y, 1)
		T.eq(panel.container.Size.X.Offset, -12)
		T.eq(panel.container.Size.Y.Offset, math.floor(800 * 0.62 + 0.5))
		T.eq(panel.dragHandle.Visible, true)
		panel:destroy()

		-- A platform change also re-lays out the sheet.
		local platformHost = makeHost({ width = 1000, height = 800 })
		local platformPanel = PanelHost.new({
			host = platformHost,
			theme = makeTheme(),
			platform = "touch",
		})
		T.eq(platformPanel.mode, "bottom")
		T.eq(platformPanel.dragHandle.Visible, true)
		platformHost.UserInputService:sendLastInput(Enum.UserInputType.Gamepad1, Enum.PreferredInput.Gamepad)
		T.eq(platformPanel.mode, "side")
		T.eq(platformPanel.dragHandle.Visible, false)
		T.eq(platformPanel.container.Size.X.Offset, 360)
		platformPanel:destroy()
	end)

	it("closes instantly when reduced motion is on and closes on Navigation back", function()
		local guiService = makeGuiService({ reducedMotion = true })
		local host = makeHost({ GuiService = guiService })
		local closeCount = 0
		local panel = PanelHost.new({
			host = host,
			theme = makeTheme(),
			onClose = function()
				closeCount += 1
			end,
		})

		panel:open("a1")
		panel:close()
		T.eq(#host.TweenService.created, 0)
		T.eq(panel.container.Visible, false)
		T.eq(closeCount, 1)

		panel:open("a2")
		T.eq(panel.container.Visible, true)
		local action: any = nil
		for _, bound in host.ContextActionService.actions do
			action = bound
		end
		T.ok(action ~= nil, "navigation bound a back action")
		action.handler(action.name, Enum.UserInputState.Begin, nil)
		T.eq(closeCount, 2)
		T.eq(panel.container.Visible, false)

		T.ok(host.UserInputService._propSignals.PreferredInput:activeCount() > 0)
		panel:destroy()
		T.eq(#host.ContextActionService.actions, 0)
		T.eq(#host.ContextActionService.unbound, 1)
		T.eq(host.UserInputService._propSignals.PreferredInput:activeCount(), 0)
	end)
end
