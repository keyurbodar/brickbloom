--!strict
-- AskBar unit tests: @lune/roblox-backed Instances (via the Roblox mock) + fake services.

local T = require("../t")
local R = require("../mock/roblox")

local AskBar = require("../../src/OpenUI/render/ask-bar")

local function newSignal(): any
	local handlers: { any } = {}
	local signal: any = {}

	function signal:Connect(handler: (...any) -> ()): any
		local entry = { handler = handler, connected = true }
		table.insert(handlers, entry)
		local connection: any
		connection = {
			Connected = true,
			Disconnect = function()
				if not entry.connected then
					return
				end
				entry.connected = false
				connection.Connected = false
				for index, existing in handlers do
					if existing == entry then
						table.remove(handlers, index)
						break
					end
				end
			end,
		}
		return connection
	end

	function signal:Fire(...: any)
		local snapshot = table.clone(handlers)
		for _, entry in snapshot do
			if entry.connected then
				entry.handler(...)
			end
		end
	end

	function signal:Count(): number
		local count = 0
		for _, entry in handlers do
			if entry.connected then
				count += 1
			end
		end
		return count
	end

	return signal
end

local function newCamera(viewport: any): any
	local camera: any = {
		ViewportSize = viewport,
		_signals = {},
	}
	function camera:GetPropertyChangedSignal(prop: string): any
		local signal = self._signals[prop]
		if signal == nil then
			signal = newSignal()
			self._signals[prop] = signal
		end
		return signal
	end
	function camera:SetViewport(nextViewport: any)
		self.ViewportSize = nextViewport
		local signal = self._signals.ViewportSize
		if signal ~= nil then
			signal:Fire()
		end
	end
	return camera
end

local function newWorkspace(camera: any): any
	local workspace: any = {
		CurrentCamera = camera,
		_signals = {},
	}
	function workspace:GetPropertyChangedSignal(prop: string): any
		local signal = self._signals[prop]
		if signal == nil then
			signal = newSignal()
			self._signals[prop] = signal
		end
		return signal
	end
	return workspace
end

local function newUserInputService(): any
	local uis: any = {
		TouchEnabled = false,
		GamepadEnabled = false,
		KeyboardEnabled = true,
		MouseEnabled = true,
		OnScreenKeyboardVisible = false,
		OnScreenKeyboardPosition = R.Vector2.new(0, 0),
		OnScreenKeyboardSize = R.Vector2.new(0, 0),
		_signals = {},
		_focused = nil,
	}
	uis.InputBegan = newSignal()
	uis.TextBoxFocused = newSignal()
	uis.LastInputTypeChanged = newSignal()
	function uis:GetPropertyChangedSignal(prop: string): any
		local signal = self._signals[prop]
		if signal == nil then
			signal = newSignal()
			self._signals[prop] = signal
		end
		return signal
	end
	function uis:GetFocusedTextBox(): any
		return self._focused
	end
	function uis:SetKeyboard(visible: boolean, position: any?, size: any?)
		self.OnScreenKeyboardVisible = visible
		if position ~= nil then
			self.OnScreenKeyboardPosition = position
		end
		if size ~= nil then
			self.OnScreenKeyboardSize = size
		end
		for _, prop in { "OnScreenKeyboardVisible", "OnScreenKeyboardPosition", "OnScreenKeyboardSize" } do
			local signal = self._signals[prop]
			if signal ~= nil then
				signal:Fire()
			end
		end
	end
	return uis
end

local function newGuiService(inset: any?): any
	local gui: any = {
		SelectedObject = nil,
		ReducedMotionEnabled = false,
		SelectCalls = {},
		_inset = inset or R.Vector2.new(0, 0),
		_signals = {},
	}
	function gui:GetGuiInset(): (any, any)
		return R.Vector2.new(0, 0), self._inset
	end
	function gui:Select(object: any)
		table.insert(self.SelectCalls, object)
		self.SelectedObject = object
	end
	function gui:GetPropertyChangedSignal(prop: string): any
		local signal = self._signals[prop]
		if signal == nil then
			signal = newSignal()
			self._signals[prop] = signal
		end
		return signal
	end
	return gui
end

local function newContextActionService(): any
	local cas: any = {
		actions = {},
		unbound = {},
	}
	function cas:BindActionAtPriority(
		name: string,
		handler: any,
		createTouchButton: boolean,
		priority: number,
		...: any
	)
		local inputs = { ... }
		self.actions[name] = {
			name = name,
			handler = handler,
			createTouchButton = createTouchButton,
			priority = priority,
			inputs = inputs,
			atPriority = true,
		}
	end
	function cas:BindAction(name: string, handler: any, createTouchButton: boolean, ...: any)
		local inputs = { ... }
		self.actions[name] = {
			name = name,
			handler = handler,
			createTouchButton = createTouchButton,
			inputs = inputs,
			atPriority = false,
		}
	end
	function cas:UnbindAction(name: string)
		self.actions[name] = nil
		table.insert(self.unbound, name)
	end
	return cas
end

local function newTask(): any
	local taskLib: any = {
		delayed = {},
	}
	function taskLib.delay(seconds: number, callback: () -> ())
		table.insert(taskLib.delayed, { seconds = seconds, callback = callback })
	end
	function taskLib.defer(callback: () -> ())
		callback()
	end
	function taskLib.Flush()
		local pending = taskLib.delayed
		taskLib.delayed = {}
		for _, item in pending do
			item.callback()
		end
	end
	return taskLib
end

local function makeFactory(): (any, any)
	local focus: any = {
		focused = nil,
		captures = 0,
		releases = 0,
	}
	local factory: any = {}
	function factory.new(className: string, parent: any?): any
		local inst = R.Instance.new(className, parent)
		if className == "TextBox" then
			rawset(inst, "CaptureFocus", function(self: any)
				focus.captures += 1
				focus.focused = self
			end)
			rawset(inst, "ReleaseFocus", function(self: any)
				focus.releases += 1
				if focus.focused == self then
					focus.focused = nil
				end
			end)
			rawset(inst, "IsFocused", function(self: any): boolean
				return focus.focused == self
			end)
		end
		return inst
	end
	return factory, focus
end

local function makeTheme(): any
	local C = R.Color3
	local body = R.Font.fromEnum(R.Enum.Font.Gotham)
	return {
		name = "test",
		font = {
			display = body,
			heading = body,
			body = body,
			mono = body,
		},
		text = { xs = 14, sm = 16, md = 18, lg = 22, xl = 28, xxl = 36 },
		space = { xs = 4, sm = 8, md = 12, lg = 16, xl = 24 },
		radius = { sm = 8, md = 14, lg = 18, pill = 999 },
		stroke = { thin = 2, thick = 4 },
		color = {
			backdrop = C.fromRGB(0, 0, 0),
			surface = C.fromRGB(10, 20, 30),
			surfaceAlt = C.fromRGB(20, 30, 40),
			surfaceSunken = C.fromRGB(4, 8, 12),
			border = C.fromRGB(90, 100, 120),
			shadow = C.fromRGB(0, 0, 0),
			text = C.fromRGB(240, 240, 250),
			textMuted = C.fromRGB(160, 170, 190),
			textOnAccent = C.fromRGB(250, 250, 255),
		},
		tone = {
			primary = {
				fill = C.fromRGB(40, 100, 220),
				text = C.fromRGB(250, 250, 255),
				stroke = C.fromRGB(20, 50, 140),
			},
		},
	}
end

type Env = {
	bar: any,
	parent: any,
	host: any,
	factory: any,
	focus: any,
	uis: any,
	gui: any,
	cas: any,
	task: any,
	camera: any,
	workspace: any,
	submitted: { string },
	AdvanceClock: (number) -> (),
}

local function setup(opts: any?): Env
	local options: any = opts or {}
	local parent = options.parent or R.Instance.new("ScreenGui")
	parent.Name = "TestGui"
	local factory, focus = makeFactory()
	local camera = options.camera or newCamera(options.viewport or R.Vector2.new(1280, 720))
	local workspace = options.workspace or newWorkspace(camera)
	local uis = options.uis or newUserInputService()
	local gui = options.gui or newGuiService(options.inset)
	local cas = options.cas or newContextActionService()
	local taskLib = options.task or newTask()
	uis._focused = nil

	local now = options.now or 0
	local submitted: { string } = {}
	local host: any = {
		Instance = factory,
		Enum = R.Enum,
		Color3 = R.Color3,
		UDim = R.UDim,
		UDim2 = R.UDim2,
		Vector2 = R.Vector2,
		Font = R.Font,
		TweenInfo = R.TweenInfo,
		UserInputService = uis,
		GuiService = gui,
		ContextActionService = cas,
		Workspace = workspace,
		Camera = camera,
		clock = function(): number
			return now
		end,
		task = taskLib,
	}

	local function getFocused(): any
		return focus.focused
	end
	rawset(uis, "GetFocusedTextBox", getFocused)

	local bar = AskBar.new({
		host = host,
		parent = parent,
		theme = options.theme or makeTheme(),
		placeholder = options.placeholder,
		suggestions = options.suggestions,
		maxLength = options.maxLength,
		cooldown = options.cooldown,
		onSubmit = function(text: string)
			table.insert(submitted, text)
		end,
	})

	return {
		bar = bar,
		parent = parent,
		host = host,
		factory = factory,
		focus = focus,
		uis = uis,
		gui = gui,
		cas = cas,
		task = taskLib,
		camera = camera,
		workspace = workspace,
		submitted = submitted,
		AdvanceClock = function(delta: number)
			now += delta
		end,
	}
end

local function findDescendant(root: any, name: string): any
	if root == nil then
		return nil
	end
	local descendants = root:GetDescendants()
	for _, descendant in descendants do
		if descendant.Name == name then
			return descendant
		end
	end
	return nil
end

local function pressEnter(env: Env, text: string)
	env.focus.focused = nil
	env.bar.input.Text = text
	R.Mock.fire(env.bar.input, "FocusLost", true, {
		UserInputType = R.Enum.UserInputType.Keyboard,
	})
end

return function(it)
	it("submits trimmed text, clears the input, keeps desktop focus and ignores empty input", function()
		local env = setup({ cooldown = 0 })
		env.bar:open("prefill")
		T.eq(env.bar.input.Text, "prefill", "open prefill")
		T.ok(env.focus.focused == env.bar.input, "desktop open focuses input")

		pressEnter(env, "   hello world   ")
		T.eq(#env.submitted, 1, "submitted once")
		T.eq(env.submitted[1], "hello world", "trimmed text")
		T.eq(env.bar.input.Text, "", "input cleared")
		T.ok(env.focus.focused == env.bar.input, "desktop submit keeps focus")

		pressEnter(env, "     ")
		T.eq(#env.submitted, 1, "empty input ignored")
		T.eq(env.bar.input.Text, "     ", "empty text left alone")

		env.bar:close()
		T.eq(env.bar.root.Visible, false, "close hides bar")
		T.ok(env.focus.focused == nil, "close releases focus")
		env.bar:destroy()
	end)

	it("releases focus on touch after submitting", function()
		local uis = newUserInputService()
		uis.TouchEnabled = true
		local env = setup({ cooldown = 0, uis = uis })
		env.bar:open()
		env.bar.input.Text = "what is this?"
		env.focus.focused = env.bar.input
		local releasesBefore = env.focus.releases
		R.Mock.fire(env.bar.input, "FocusLost", true, {
			UserInputType = R.Enum.UserInputType.Touch,
		})
		T.eq(env.submitted[1], "what is this?", "touch submit works")
		T.ok(env.focus.focused == nil, "touch submit releases focus")
		T.ok(env.focus.releases > releasesBefore, "ReleaseFocus called on touch")
		env.bar:destroy()
	end)

	it("enforces cooldown, dims send, and ignores submits during it", function()
		local env = setup({ cooldown = 1.0, now = 10 })
		env.bar:open()

		pressEnter(env, "first")
		T.eq(#env.submitted, 1, "first accepted")
		T.eq(env.submitted[1], "first")
		T.eq(env.focus.focused, env.bar.input, "desktop focus kept")
		T.eq(env.bar.input.Text, "", "input cleared")

		local send = env.bar.sendButton
		T.eq(send.Active, false, "send disabled during cooldown")
		T.ok(send.BackgroundTransparency > 0, "send has subtle dim state")
		T.ok((send :: any).TextTransparency > 0, "send text dimmed")

		pressEnter(env, "second")
		T.eq(#env.submitted, 1, "submit ignored during cooldown")
		T.eq(env.bar.input.Text, "second", "ignored submit leaves text")

		env.AdvanceClock(0.5)
		pressEnter(env, "second")
		T.eq(#env.submitted, 1, "still cooling at half cooldown")
		env.bar.input.Text = "second"

		env.AdvanceClock(0.6)
		env.task:Flush()
		T.eq(send.Active, true, "send re-enabled after cooldown timer")
		T.ok(send.BackgroundTransparency == 0, "dim cleared after cooldown")

		env.bar.input.Text = "second"
		env.focus.focused = nil
		R.Mock.fire(env.bar.input, "FocusLost", true)
		T.eq(#env.submitted, 2, "accepted after cooldown")
		T.eq(env.submitted[2], "second")
		env.bar:destroy()
	end)

	it("truncates typed input longer than maxLength", function()
		local env = setup({ maxLength = 5, cooldown = 0 })
		env.bar:open()
		local input = env.bar.input
		T.eq(input.ClearTextOnFocus, false, "ClearTextOnFocus false")
		T.eq(input.TextEditable, true, "TextEditable true")

		input.Text = "abcdef"
		T.eq(input.Text, "abcde", "truncated to maxLength")
		input.Text = "123456789"
		T.eq(input.Text, "12345", "truncated again")
		env.bar:open("too long prefill")
		T.eq(input.Text, "too l", "prefill truncated")
		pressEnter(env, "123456")
		T.eq(env.submitted[1], "12345", "submitted text is truncated")
		env.bar:destroy()
	end)

	it("shows up to four suggestion chips that submit on click and updates them", function()
		local env = setup({
			cooldown = 0,
			suggestions = { "A", "B", "C", "D", "E" },
		})
		env.bar:open()
		local root = env.bar.root
		T.ok(findDescendant(root, "Suggestion1") ~= nil, "first chip")
		T.ok(findDescendant(root, "Suggestion4") ~= nil, "fourth chip")
		T.eq(findDescendant(root, "Suggestion5"), nil, "fifth chip omitted")

		local second = findDescendant(root, "Suggestion2")
		R.Mock.fire(second, "Activated")
		T.eq(#env.submitted, 1, "chip submitted")
		T.eq(env.submitted[1], "B", "chip text submitted")
		T.eq(env.bar.input.Text, "", "chip submit clears input")

		env.bar:setSuggestions({ "New one", "New two" })
		root = env.bar.root
		T.eq(findDescendant(root, "Suggestion3"), nil, "removed chips gone")
		local first = findDescendant(root, "Suggestion1")
		T.eq(first.Text, "New one", "chip label updated")
		R.Mock.fire(first, "Activated")
		T.eq(env.submitted[2], "New one", "updated chip submits")

		local chipsFrame = findDescendant(root, "Suggestions")
		T.ok(chipsFrame.Visible == true, "chips visible when non-empty")
		env.bar:setSuggestions({})
		T.eq(findDescendant(env.bar.root, "Suggestions").Visible, false, "chips hidden when empty")
		env.bar:destroy()
	end)

	it("setBusy shows thinking dots, disables send and ignores submits until cleared", function()
		local env = setup({ cooldown = 0 })
		env.bar:open()
		env.bar:setBusy(true)
		local root = env.bar.root
		local dots = findDescendant(root, "ThinkingDots")
		local send = env.bar.sendButton
		T.ok(dots ~= nil, "dots label exists")
		T.eq(dots.Visible, true, "dots visible while busy")
		T.eq(send.Active, false, "send disabled while busy")
		T.ok(send.BackgroundTransparency > 0, "send dimmed while busy")

		env.bar.input.Text = "hello"
		R.Mock.fire(send, "Activated")
		T.eq(#env.submitted, 0, "send click ignored while busy")
		env.focus.focused = nil
		R.Mock.fire(env.bar.input, "FocusLost", true)
		T.eq(#env.submitted, 0, "enter ignored while busy")
		T.eq(env.bar.input.Text, "hello", "text preserved while busy")

		env.bar:setBusy(false)
		T.eq(dots.Visible, false, "dots hidden when idle")
		T.eq(send.Active, true, "send re-enabled when idle")
		T.eq(env.bar.input.Text, "hello", "text preserved across busy toggle")
		R.Mock.fire(send, "Activated")
		T.eq(#env.submitted, 1, "send works when not busy")
		T.eq(env.submitted[1], "hello")
		env.bar:destroy()
	end)

	it("sizes the bar to min(560, 92%) and lifts it above the on-screen keyboard", function()
		local env = setup({ inset = R.Vector2.new(0, 0) })
		env.bar:open()
		local root = env.bar.root
		T.eq(root.Size.X.Offset, 560, "desktop width capped at 560")
		T.eq(root.Size.Y.Offset, 56, "bar height 56 (48px controls inside)")
		T.eq(root.AnchorPoint.X, 0.5, "horizontally centered")
		T.eq(root.AnchorPoint.Y, 1, "anchored at bottom")
		T.eq(root.Position.Y.Scale, 1, "position scale bottom")
		T.eq(root.Position.Y.Offset, -16, "default bottom margin 16")
		T.eq(root:FindFirstChildOfClass("UICorner").CornerRadius.Offset, 18, "radius from theme")

		env.camera:SetViewport(R.Vector2.new(390, 844))
		T.eq(root.Size.X.Offset, 358, "narrow width = 92% of screen")

		env.uis:SetKeyboard(true, R.Vector2.new(0, 544), R.Vector2.new(390, 300))
		T.eq(root.Position.Y.Offset, -300, "lifted above keyboard by keyboard height")

		env.uis:SetKeyboard(false)
		T.eq(root.Position.Y.Offset, -16, "returns to bottom margin when keyboard hides")

		env.bar:destroy()

		local insetEnv = setup({
			viewport = R.Vector2.new(1280, 720),
			inset = R.Vector2.new(0, 24),
		})
		insetEnv.bar:open()
		T.eq(insetEnv.bar.root.Position.Y.Offset, -(16 + 24), "bottom margin includes safe inset")
		insetEnv.bar:destroy()
	end)

	it("bindHotkey opens the bar and ignores gameProcessed/textbox-focused input", function()
		local env = setup({ cooldown = 0 })
		local disconnect = AskBar.bindHotkey(R.Enum.KeyCode.F, env.bar, env.host)
		T.eq(env.bar.root.Visible, false, "starts closed")

		env.uis.InputBegan:Fire({ KeyCode = R.Enum.KeyCode.G }, false)
		T.eq(env.bar.root.Visible, false, "wrong key ignored")

		env.uis.InputBegan:Fire({ KeyCode = R.Enum.KeyCode.F }, true)
		T.eq(env.bar.root.Visible, false, "gameProcessed input ignored")

		env.focus.focused = R.Instance.new("TextBox")
		env.uis.InputBegan:Fire({ KeyCode = R.Enum.KeyCode.F }, false)
		T.eq(env.bar.root.Visible, false, "focused textbox ignores hotkey")

		env.focus.focused = nil
		env.uis.InputBegan:Fire({ KeyCode = R.Enum.KeyCode.F }, false)
		T.eq(env.bar.root.Visible, true, "hotkey opens bar")

		env.bar:close()
		disconnect()
		env.focus.focused = nil
		env.uis.InputBegan:Fire({ KeyCode = R.Enum.KeyCode.F }, false)
		T.eq(env.bar.root.Visible, false, "disconnected hotkey ignored")
		env.bar:destroy()
	end)

	it("bindPrompt opens the bar on Triggered and disconnects", function()
		local env = setup({ cooldown = 0 })
		local prompt: any = { Triggered = newSignal() }
		local disconnect = AskBar.bindPrompt(prompt, env.bar)
		prompt.Triggered:Fire()
		T.eq(env.bar.root.Visible, true, "prompt opens bar")
		env.bar:close()
		T.eq(env.bar.root.Visible, false, "closed again")
		disconnect()
		prompt.Triggered:Fire()
		T.eq(env.bar.root.Visible, false, "disconnected prompt ignored")
		env.bar:destroy()
	end)

	it("attaches Navigation with back-to-close support", function()
		local uis = newUserInputService()
		uis.GamepadEnabled = true
		local env = setup({ uis = uis, cooldown = 0 })
		local root = env.bar.root
		T.eq(root.SelectionGroup, true, "selection group")
		T.ok(#env.gui.SelectCalls >= 1, "gamepad selects root")

		local action = nil
		for _, candidate in env.cas.actions do
			action = candidate
		end
		T.ok(action ~= nil, "back action bound")
		T.eq(action.inputs[1], R.Enum.KeyCode.ButtonB, "ButtonB bound")
		env.bar:open()
		T.eq(root.Visible, true, "open")
		local result = action.handler(action.name, R.Enum.UserInputState.Begin, nil)
		T.eq(result, R.Enum.ContextActionResult.Sink, "back is sunk")
		T.eq(root.Visible, false, "back closes bar")
		env.bar:destroy()
	end)

	it("destroy cleans up instances, connections and navigation action", function()
		local env = setup({ cooldown = 0 })
		env.bar:open()
		local root = env.bar.root
		local input = env.bar.input
		local send = env.bar.sendButton
		local actionName = nil
		for name in env.cas.actions do
			actionName = name
		end
		T.ok(actionName ~= nil, "navigation action exists before destroy")

		env.bar:destroy()
		T.eq(root.Parent, nil, "root removed from parent")
		T.eq(#env.parent:GetChildren(), 0, "parent has no leftover children")
		T.ok(env.cas.actions[actionName] == nil, "navigation action unbound")
		T.eq(env.cas.unbound[1], actionName, "UnbindAction called")

		R.Mock.fire(input, "FocusLost", true)
		R.Mock.fire(send, "Activated")
		T.eq(#env.submitted, 0, "destroyed bar ignores events")
		env.bar:destroy() -- idempotent
	end)
end
