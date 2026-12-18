--!strict
local T = require("../t")
local Navigation = require("../../src/OpenUI/render/navigation")

local function createSignal()
	local signal = { _handlers = {} :: { (...any) -> () } }
	function signal:Connect(handler: (...any) -> ())
		table.insert(self._handlers, handler)
		local connection = { Connected = true }
		function connection:Disconnect()
			if not self.Connected then
				return
			end
			self.Connected = false
			for i, candidate in signal._handlers do
				if candidate == handler then
					table.remove(signal._handlers, i)
					break
				end
			end
		end
		return connection
	end
	function signal:Fire(...: any)
		local handlers = table.clone(self._handlers)
		for _, handler in handlers do
			handler(...)
		end
	end
	return signal
end

local CLASS_PARENTS: { [string]: string? } = {
	TextButton = "GuiButton",
	ImageButton = "GuiButton",
	GuiButton = "GuiObject",
	TextBox = "GuiObject",
	Frame = "GuiObject",
	GuiObject = "Instance",
	UIStroke = "Instance",
	UICorner = "Instance",
	UISizeConstraint = "Instance",
}

local function raw(inst: any, key: string): any
	return rawget(inst, key) :: any
end

local instanceMethods = {}
function instanceMethods:IsA(className: string): boolean
	local current: string? = raw(self, "_class")
	while current ~= nil do
		if current == className then
			return true
		end
		current = CLASS_PARENTS[current]
	end
	return false
end
function instanceMethods:GetChildren(): { any }
	local children: { any } = raw(self, "_children")
	return table.clone(children)
end
function instanceMethods:GetDescendants(): { any }
	local out: { any } = {}
	local function collect(inst: any)
		local children: { any } = raw(inst, "_children")
		for _, child in children do
			table.insert(out, child)
			collect(child)
		end
	end
	collect(self)
	return out
end
function instanceMethods:FindFirstChildOfClass(className: string): any
	local children: { any } = raw(self, "_children")
	for _, child in children do
		if child:IsA(className) then
			return child
		end
	end
	return nil
end
function instanceMethods:IsDescendantOf(ancestor: any): boolean
	local current = raw(self, "_parent")
	while current ~= nil do
		if current == ancestor then
			return true
		end
		current = raw(current, "_parent")
	end
	return false
end

local FakeInstanceMt = {}

FakeInstanceMt.__index = function(self: any, key: string): any
	if key == "ClassName" then
		return raw(self, "_class")
	end
	if key == "Parent" then
		return raw(self, "_parent")
	end
	if key == "DescendantAdded" then
		local signals: any = raw(self, "_signals")
		local signal = signals.DescendantAdded
		if signal == nil then
			signal = createSignal()
			signals.DescendantAdded = signal
		end
		return signal
	end
	local method = instanceMethods[key]
	if method ~= nil then
		return method
	end
	local props: any = raw(self, "_props")
	return props[key]
end

FakeInstanceMt.__newindex = function(self: any, key: string, value: any)
	if key == "Parent" then
		local old = raw(self, "_parent")
		if old == value then
			return
		end
		if old ~= nil then
			local siblings: { any } = raw(old, "_children")
			for i, sibling in siblings do
				if sibling == self then
					table.remove(siblings, i)
					break
				end
			end
		end
		rawset(self, "_parent", value)
		if value == nil then
			return
		end
		local children: { any } = raw(value, "_children")
		table.insert(children, self)
		local added: { any } = { self }
		local function collect(inst: any)
			local nested: { any } = raw(inst, "_children")
			for _, child in nested do
				table.insert(added, child)
				collect(child)
			end
		end
		collect(self)
		local ancestor = value
		while ancestor ~= nil do
			local signals: any = raw(ancestor, "_signals")
			local signal = signals.DescendantAdded
			if signal ~= nil then
				for _, item in added do
					signal:Fire(item)
				end
			end
			ancestor = raw(ancestor, "_parent")
		end
		return
	end
	local props: any = raw(self, "_props")
	props[key] = value
end

local FakeInstance = {}
function FakeInstance.new(className: string): any
	return setmetatable({
		_class = className,
		_props = {},
		_children = {},
		_parent = nil,
		_signals = {},
	}, FakeInstanceMt)
end

local function node(className: string, props: { [string]: any }?): any
	local inst = FakeInstance.new(className)
	if props ~= nil then
		for key, value in props do
			inst[key] = value
		end
	end
	return inst
end

local Enum = {
	PreferredInput = {
		Gamepad = "Gamepad",
		Touch = "Touch",
		KeyboardAndMouse = "KeyboardAndMouse",
	},
	UserInputType = {
		Gamepad1 = "Gamepad1",
		Touch = "Touch",
		Keyboard = "Keyboard",
		MouseMovement = "MouseMovement",
		MouseButton1 = "MouseButton1",
	},
	KeyCode = {
		ButtonB = "ButtonB",
		Escape = "Escape",
	},
	UserInputState = {
		Begin = "Begin",
		End = "End",
	},
	ContextActionResult = {
		Sink = "Sink",
		Pass = "Pass",
	},
	SelectionBehavior = {
		Stop = "Stop",
		Pass = "Pass",
	},
	ApplyStrokeMode = {
		Border = "Border",
	},
}

local Color3 = {
	fromRGB = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
}
local UDim = {
	new = function(scale: number, offset: number): any
		return { Scale = scale, Offset = offset }
	end,
}
local UDim2 = {
	fromScale = function(x: number, y: number): any
		return { X = { Scale = x, Offset = 0 }, Y = { Scale = y, Offset = 0 } }
	end,
}
local Vector2 = {
	new = function(x: number, y: number): any
		return { X = x, Y = y }
	end,
}

local function newUserInputService(fields: { [string]: any }?): any
	local uis: any = {
		PreferredInput = nil,
		GamepadEnabled = false,
		TouchEnabled = false,
		MouseEnabled = true,
		_propSignals = {},
	}
	if fields ~= nil then
		for key, value in fields do
			uis[key] = value
		end
	end
	uis.LastInputTypeChanged = createSignal()
	function uis:GetPropertyChangedSignal(name: string): any
		local signal = self._propSignals[name]
		if signal == nil then
			signal = createSignal()
			self._propSignals[name] = signal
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

local function newGuiService(): any
	local guiService: any = { SelectedObject = nil, SelectCalls = {} }
	function guiService:Select(parent: any)
		table.insert(self.SelectCalls, parent)
		self.SelectedObject = parent
	end
	return guiService
end

local function newContextActionService(): any
	local contextActionService: any = { actions = {}, unbound = {} }
	function contextActionService:BindActionAtPriority(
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
	function contextActionService:BindAction(name: string, handler: any, createTouchButton: boolean, ...: any)
		local inputs = { ... }
		self.actions[name] = {
			name = name,
			handler = handler,
			createTouchButton = createTouchButton,
			priority = 1,
			inputs = inputs,
			atPriority = false,
		}
	end
	function contextActionService:UnbindAction(name: string)
		self.actions[name] = nil
		table.insert(self.unbound, name)
	end
	return contextActionService
end

local function makeHost(opts: { [string]: any }?): any
	local options: { [string]: any } = if opts ~= nil then opts else {}
	local host: any = {
		Instance = FakeInstance,
		Enum = Enum,
		Color3 = Color3,
		UDim = UDim,
		UDim2 = UDim2,
		Vector2 = Vector2,
		GuiService = options.GuiService or newGuiService(),
		UserInputService = options.UserInputService or newUserInputService(),
		ContextActionService = options.ContextActionService or newContextActionService(),
	}
	return host
end

local theme = {
	name = "test",
	colors = { accent = { R = 10, G = 20, B = 30 } },
	radius = 16,
	stroke = { thin = 2, thick = 4 },
}

local function attach(root: any, host: any, onBack: (() -> ())?): any
	return Navigation.attach(root, {
		host = host,
		theme = theme,
		onBack = onBack,
	})
end

local function findSingleAction(cas: any): any
	local found = nil
	for _, action in cas.actions do
		found = action
	end
	return found
end

return function(it)
	it("detects platform from PreferredInput first, then legacy flags", function()
		local uis = newUserInputService({
			PreferredInput = Enum.PreferredInput.Gamepad,
			TouchEnabled = true,
		})
		T.eq(Navigation.detectPlatform({ UserInputService = uis }), "gamepad")

		uis.PreferredInput = Enum.PreferredInput.Touch
		T.eq(Navigation.detectPlatform({ UserInputService = uis }), "touch")

		uis.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
		T.eq(Navigation.detectPlatform({ UserInputService = uis }), "mouse")

		local flags = newUserInputService({ GamepadEnabled = true })
		T.eq(Navigation.detectPlatform({ UserInputService = flags }), "gamepad")

		flags = newUserInputService({ TouchEnabled = true, MouseEnabled = true })
		T.eq(Navigation.detectPlatform({ UserInputService = flags }), "touch")

		flags = newUserInputService({ MouseEnabled = true })
		T.eq(Navigation.detectPlatform({ UserInputService = flags }), "mouse")

		T.eq(Navigation.detectPlatform({}), "mouse")
	end)

	it("watches platform changes and disconnects", function()
		local uis = newUserInputService({ PreferredInput = Enum.PreferredInput.KeyboardAndMouse })
		local host = { UserInputService = uis }
		local seen = {}
		local disconnect = Navigation.watchPlatform(host, function(platform)
			table.insert(seen, platform)
		end)

		uis:sendLastInput(Enum.UserInputType.Gamepad1, Enum.PreferredInput.Gamepad)
		uis:sendLastInput(Enum.UserInputType.Touch, Enum.PreferredInput.Touch)
		uis:sendLastInput(Enum.UserInputType.Gamepad1, Enum.PreferredInput.Gamepad)
		uis:setPreferredInput(Enum.PreferredInput.KeyboardAndMouse)
		T.eq(seen, { "gamepad", "touch", "gamepad", "mouse" })

		disconnect()
		uis:sendLastInput(Enum.UserInputType.Touch, Enum.PreferredInput.Touch)
		T.eq(#seen, 4)
	end)

	it("sets root selection group and stops focus on every edge", function()
		local host = makeHost()
		local root = node("Frame")
		attach(root, host)

		T.eq(root.SelectionGroup, true)
		T.eq(root.SelectionBehaviorUp, Enum.SelectionBehavior.Stop)
		T.eq(root.SelectionBehaviorDown, Enum.SelectionBehavior.Stop)
		T.eq(root.SelectionBehaviorLeft, Enum.SelectionBehavior.Stop)
		T.eq(root.SelectionBehaviorRight, Enum.SelectionBehavior.Stop)
	end)

	it("applies one themed selection image to existing and late-added selectables", function()
		local host = makeHost({ UserInputService = newUserInputService({ TouchEnabled = true }) })
		local root = node("Frame")
		local existing = node("TextButton", { Selectable = true })
		existing.Parent = root
		local disabled = node("TextButton", { Selectable = false })
		disabled.Parent = root
		local label = node("TextLabel", { Selectable = true })
		label.Parent = root

		attach(root, host)

		T.ok(existing.SelectionImageObject ~= nil, "existing button gets selection image")
		T.ok(disabled.SelectionImageObject == nil, "non-selectable button does not get image")
		T.ok(label.SelectionImageObject == nil, "label does not get image")

		local image = existing.SelectionImageObject
		T.eq(image.Name, "SelectionHighlight")
		T.eq(image.BackgroundTransparency, 1)
		local stroke = image:FindFirstChildOfClass("UIStroke")
		local corner = image:FindFirstChildOfClass("UICorner")
		T.eq(stroke.Color, theme.colors.accent)
		T.eq(stroke.Thickness, theme.stroke.thick)
		-- The ring sits just outside the control: offset by its thickness + 1 on every side.
		local offset = theme.stroke.thick + 1
		T.eq(image.Size.X.Scale, 1)
		T.eq(image.Size.X.Offset, offset * 2)
		T.eq(image.Size.Y.Offset, offset * 2)
		T.eq(image.Position.X.Offset, -offset)
		T.eq(image.Position.Y.Offset, -offset)
		T.eq(corner.CornerRadius, UDim.new(0, theme.radius + offset))

		local late = node("TextBox", { Selectable = true })
		late.Parent = root
		T.ok(late.SelectionImageObject == image, "late-added control shares the single image")

		local lateContainer = node("Frame")
		local lateChild = node("TextButton", { Selectable = true })
		lateChild.Parent = lateContainer
		lateContainer.Parent = root
		T.ok(lateChild.SelectionImageObject == image, "streamed subtree gets the image")
		T.ok(image.Parent == nil, "selection image stays standalone")
	end)

	it("selects root exactly once on gamepad when the first selectable appears", function()
		local guiService = newGuiService()
		local uis = newUserInputService({ PreferredInput = Enum.PreferredInput.Gamepad })
		local host = makeHost({ GuiService = guiService, UserInputService = uis })
		local root = node("Frame")
		local first = node("TextButton", { Selectable = true })
		first.Parent = root

		attach(root, host)
		T.eq(#guiService.SelectCalls, 1)
		T.ok(guiService.SelectCalls[1] == root)

		local second = node("TextButton", { Selectable = true })
		second.Parent = root
		local third = node("TextButton", { Selectable = true })
		local holder = node("Frame")
		third.Parent = holder
		holder.Parent = root
		T.eq(#guiService.SelectCalls, 1, "later descendants never reselect")

		local hostWithNone = makeHost({ GuiService = guiService, UserInputService = uis })
		local emptyRoot = node("Frame")
		local handle = attach(emptyRoot, hostWithNone)
		T.eq(#guiService.SelectCalls, 1, "no selection before a selectable exists")
		local appeared = node("TextButton", { Selectable = true })
		appeared.Parent = emptyRoot
		T.eq(#guiService.SelectCalls, 2)
		T.ok(guiService.SelectCalls[2] == emptyRoot)
		handle.destroy()
	end)

	it("never steals focus already inside root, but selects when focus is outside", function()
		local guiService = newGuiService()
		local uis = newUserInputService({ PreferredInput = Enum.PreferredInput.Gamepad })
		local host = makeHost({ GuiService = guiService, UserInputService = uis })

		local root = node("Frame")
		local button = node("TextButton", { Selectable = true })
		button.Parent = root
		local focused = node("TextButton", { Selectable = true })
		focused.Parent = root
		guiService.SelectedObject = focused

		local handle = attach(root, host)
		T.eq(#guiService.SelectCalls, 0, "existing focus inside root is not stolen")
		T.ok(guiService.SelectedObject == focused)
		handle.destroy()

		local outside = node("TextButton")
		guiService.SelectedObject = outside
		local root2 = node("Frame")
		local button2 = node("TextButton", { Selectable = true })
		button2.Parent = root2
		local handle2 = attach(root2, host)
		T.eq(#guiService.SelectCalls, 1, "focus outside root is moved into the panel")
		T.ok(guiService.SelectedObject == root2)
		handle2.destroy()
	end)

	it("binds back at high priority and returns Sink only while visible", function()
		local cas = newContextActionService()
		local host = makeHost({ ContextActionService = cas })
		local root = node("Frame")
		local backCount = 0
		local handle = attach(root, host, function()
			backCount += 1
		end)

		local action = findSingleAction(cas)
		T.ok(action ~= nil, "back action is bound")
		T.ok(action.atPriority == true, "bound with BindActionAtPriority")
		T.ok(action.priority > 1, "high priority")
		T.eq(action.createTouchButton, false)
		T.eq(action.inputs[1], Enum.KeyCode.ButtonB)
		T.eq(action.inputs[2], Enum.KeyCode.Escape)

		local result = action.handler(action.name, Enum.UserInputState.Begin, nil)
		T.eq(result, Enum.ContextActionResult.Sink)
		T.eq(backCount, 1)

		local endResult = action.handler(action.name, Enum.UserInputState.End, nil)
		T.eq(endResult, Enum.ContextActionResult.Sink)
		T.eq(backCount, 1, "onBack fires on Begin only")

		root.Visible = false
		local hiddenResult = action.handler(action.name, Enum.UserInputState.Begin, nil)
		T.eq(hiddenResult, Enum.ContextActionResult.Pass)
		T.eq(backCount, 1)
		handle.destroy()
	end)

	it("adds 44x44 minimum size on touch only for small controls", function()
		local uis = newUserInputService({ PreferredInput = Enum.PreferredInput.Touch })
		local host = makeHost({ UserInputService = uis })
		local root = node("Frame")
		local small = node("TextButton", {
			Selectable = true,
			AbsoluteSize = Vector2.new(30, 30),
			Size = UDim2.fromScale(0.2, 0.2),
		})
		small.Parent = root
		local large = node("TextButton", {
			Selectable = true,
			AbsoluteSize = Vector2.new(120, 48),
		})
		large.Parent = root
		local label = node("TextLabel", { AbsoluteSize = Vector2.new(10, 10) })
		label.Parent = root

		local handle = attach(root, host)
		local smallConstraint = small:FindFirstChildOfClass("UISizeConstraint")
		T.ok(smallConstraint ~= nil, "small touch target gets constraint")
		T.eq(smallConstraint.MinSize, Vector2.new(44, 44))
		T.eq(small.Size, UDim2.fromScale(0.2, 0.2), "layout size untouched")
		T.ok(large:FindFirstChildOfClass("UISizeConstraint") == nil, "large button unchanged")
		T.ok(label:FindFirstChildOfClass("UISizeConstraint") == nil, "labels untouched")

		local lateSmall = node("TextButton", {
			Selectable = true,
			AbsoluteSize = Vector2.new(20, 60),
		})
		lateSmall.Parent = root
		T.eq(lateSmall:FindFirstChildOfClass("UISizeConstraint").MinSize, Vector2.new(44, 44))
		handle.destroy()

		local mouseHost = makeHost({
			UserInputService = newUserInputService({ PreferredInput = Enum.PreferredInput.KeyboardAndMouse }),
		})
		local mouseRoot = node("Frame")
		local mouseSmall = node("TextButton", {
			Selectable = true,
			AbsoluteSize = Vector2.new(20, 20),
		})
		mouseSmall.Parent = mouseRoot
		local mouseHandle = attach(mouseRoot, mouseHost)
		T.ok(mouseSmall:FindFirstChildOfClass("UISizeConstraint") == nil, "no constraint on mouse")
		mouseHandle.destroy()
	end)

	it("destroy disconnects, unbinds, and clears focus inside root", function()
		local guiService = newGuiService()
		local cas = newContextActionService()
		local uis = newUserInputService({ PreferredInput = Enum.PreferredInput.Gamepad })
		local host = makeHost({
			GuiService = guiService,
			ContextActionService = cas,
			UserInputService = uis,
		})
		local root = node("Frame")
		local button = node("TextButton", { Selectable = true })
		button.Parent = root
		local handle = attach(root, host)

		local action = findSingleAction(cas)
		T.ok(action ~= nil)
		T.ok(guiService.SelectedObject == root)

		handle.destroy()
		T.eq(guiService.SelectedObject, nil, "focus inside root is cleared")
		T.ok(cas.actions[action.name] == nil, "back action unbound")
		T.eq(cas.unbound[1], action.name)

		local afterDestroy = node("TextButton", { Selectable = true })
		afterDestroy.Parent = root
		T.ok(afterDestroy.SelectionImageObject == nil, "descendant listener disconnected")

		local seen = 0
		local disconnectOther = Navigation.watchPlatform(host, function()
			seen += 1
		end)
		uis:sendLastInput(Enum.UserInputType.Touch, Enum.PreferredInput.Touch)
		T.eq(seen, 1)
		disconnectOther()
		handle.destroy() -- idempotent
	end)

	it("destroy leaves focus alone when selected object is outside root", function()
		local guiService = newGuiService()
		local host = makeHost({ GuiService = guiService })
		local root = node("Frame")
		local outside = node("TextButton")
		guiService.SelectedObject = outside
		local handle = attach(root, host)
		handle.destroy()
		T.ok(guiService.SelectedObject == outside)
	end)
end
