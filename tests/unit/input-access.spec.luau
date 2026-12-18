--!nonstrict
-- Input accessibility contract for every interactive component and host widget.
--
-- Rules checked per pressable instance:
--   * gamepad: Selectable == true when enabled; focus feedback via
--     @SelectionGained + @SelectionLost or a SelectionImageObject.
--   * touch: hit target at least 44px tall on desktop and 48px tall when the
--     platform is touch.
--   * streaming: while ctx.isStreaming is true, pressables are not Active
--     (and not Selectable).
--   * decorative instances never opt into Selectable.
--
-- Failing cases are registered with a "GAP:" prefix so the runner surfaces the
-- visual/interaction work still owned by the component designers.

local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local V = require("../../src/OpenUI/render/vnode")

-- Minimal Roblox datatype shim so Lune can load themes/primitives/components.
local rb = require("@lune/roblox")
local env = getfenv(0)
local function install(name: string, value: any)
	if rawget(env, name) == nil then
		rawset(env, name, value)
	end
end
install("Color3", rb.Color3)
install("Font", rb.Font)
install("Enum", rb.Enum)
install("UDim2", rb.UDim2)
install("UDim", rb.UDim)
install("Vector2", rb.Vector2)
install("ColorSequence", rb.ColorSequence)
install("ColorSequenceKeypoint", rb.ColorSequenceKeypoint)
install("Rect", rb.Rect)
install("TweenInfo", {
	new = function(time: number, easingStyle: any, easingDirection: any)
		return { Time = time, EasingStyle = easingStyle, EasingDirection = easingDirection }
	end,
})

local R = require("../mock/roblox")
local Themes = require("../../src/OpenUI/themes")
local Button = require("../../src/OpenUI/components/Button")
local Choice = require("../../src/OpenUI/components/Choice")
local Confirm = require("../../src/OpenUI/components/Confirm")
local Form = require("../../src/OpenUI/components/Form")
local Input = require("../../src/OpenUI/components/Input")
local ItemTile = require("../../src/OpenUI/components/ItemTile")
local Quest = require("../../src/OpenUI/components/Quest")
local Select = require("../../src/OpenUI/components/Select")
local Slider = require("../../src/OpenUI/components/Slider")
local Stepper = require("../../src/OpenUI/components/Stepper")
local Tabs = require("../../src/OpenUI/components/Tabs")
local Toggle = require("../../src/OpenUI/components/Toggle")
local AskBar = require("../../src/OpenUI/render/ask-bar")
local PanelHost = require("../../src/OpenUI/render/panel-host")

local DESKTOP_MIN = 44
local TOUCH_MIN = 48

local function element(typeName: string, props: any): any
	return { type = "element", typeName = typeName, props = props or {} }
end

local function makeCtx(overrides: any?): any
	local theme = Themes.clean
	local ctx: any = {
		theme = theme,
		platform = { viewport = Vector2.new(390, 844), touch = false, gamepad = false },
		isStreaming = false,
		formName = nil,
	}
	local calls = {
		fields = {},
		metadata = {},
		sets = {},
		triggers = {},
		renders = {},
	}
	local fieldStore: { [string]: { value: any } } = {}
	local stateStore: { [string]: any } = {}

	ctx._calls = calls
	ctx._state = stateStore
	ctx._fields = fieldStore

	function ctx.field(name: string, binding: any): any
		if fieldStore[name] == nil then
			fieldStore[name] = { value = binding }
		end
		local entry = fieldStore[name]
		local record: any = { name = name, binding = binding, setCalls = {} }
		local field: any = {
			name = name,
			value = entry.value,
			isReactive = false,
		}
		field.setValue = function(value: any)
			entry.value = value
			field.value = value
			table.insert(record.setCalls, value)
			table.insert(calls.sets, { name = name, value = value })
		end
		record.field = field
		table.insert(calls.fields, record)
		return field
	end

	function ctx.trigger(label: string, action: any?)
		table.insert(calls.triggers, { label = label, action = action })
	end

	function ctx.state(name: string, initial: any): (any, (any) -> ())
		if stateStore[name] == nil then
			stateStore[name] = if initial == nil then Js.null else initial
		end
		local value = stateStore[name]
		return (if value == Js.null then nil else value),
			function(nextValue: any)
				stateStore[name] = if nextValue == nil then Js.null else nextValue
			end
	end

	function ctx.render(child: any, childScope: any?): any
		if type(child) == "table" and child.type == "element" then
			table.insert(calls.renders, { child = child, scope = childScope })
			return V.element(child, childScope)
		end
		return nil
	end

	function ctx.renderList(list: any, childScope: any?): { any }
		local out = {}
		if type(list) == "table" then
			for _, child in list do
				local rendered = ctx.render(child, childScope)
				if rendered ~= nil then
					table.insert(out, rendered)
				end
			end
		else
			local rendered = ctx.render(list, childScope)
			if rendered ~= nil then
				table.insert(out, rendered)
			end
		end
		return out
	end

	if overrides ~= nil then
		for key, value in overrides do
			ctx[key] = value
		end
	end
	return ctx
end

local function hostPath(node: any): string
	local p = node.props or {}
	local name = if type(p.Name) == "string" and p.Name ~= "" then p.Name else node.class
	return name
end

local function listHosts(node: any): { any }
	local out = {}
	local function visit(item: any, parentPath: any?)
		if type(item) ~= "table" then
			return
		end
		if item.kind == "host" then
			local path = if parentPath ~= nil then parentPath .. "/" .. hostPath(item) else hostPath(item)
			table.insert(out, { node = item, path = path })
			for _, child in item.children or {} do
				visit(child, path)
			end
			return
		end
		for _, child in item.children or {} do
			visit(child, parentPath)
		end
	end
	visit(node, nil)
	return out
end

local function isPressableHost(item: any): boolean
	if item == nil or item.kind ~= "host" then
		return false
	end
	local p = item.props or {}
	local cls = item.class
	if cls == "TextButton" or cls == "ImageButton" or cls == "TextBox" then
		return true
	end
	return p["@Activated"] ~= nil
		or p["@InputBegan"] ~= nil
		or p["@InputChanged"] ~= nil
		or p["@InputEnded"] ~= nil
		or p["@FocusLost"] ~= nil
		or p["@FocusGained"] ~= nil
		or p["Changed:Text"] ~= nil
		or p.Selectable == true
		or p.TextEditable == true
end

local function hasVNodeFocusFeedback(props: any): boolean
	return props["@SelectionGained"] ~= nil and props["@SelectionLost"] ~= nil
		or props.SelectionImageObject ~= nil
end

local function readProp(obj: any, key: string): any
	if obj == nil then
		return nil
	end
	local ok, value = pcall(function()
		return obj[key]
	end)
	if ok then
		return value
	end
	return nil
end

local function vnodeHeight(props: any): (number?, string)
	local size = props.Size
	if size == nil then
		return nil, "Size=nil"
	end
	local y = readProp(size, "Y")
	if y == nil then
		return nil, "Size.Y=nil"
	end
	local scale = tonumber(readProp(y, "Scale")) or 0
	local offset = tonumber(readProp(y, "Offset")) or 0
	if scale ~= 0 then
		return nil, string.format("Size.Y=(%s,%s)", tostring(scale), tostring(offset))
	end
	return offset, string.format("%spx", tostring(offset))
end

local function checkVNodeTree(component: string, node: any, touch: boolean): { string }
	local violations = {}
	local minHeight = if touch then TOUCH_MIN else DESKTOP_MIN
	local touchLabel = if touch then "touch" else "desktop"
	local hosts = listHosts(node)
	for _, entry in hosts do
		local item = entry.node
		local p = item.props or {}
		if isPressableHost(item) then
			if p.Selectable ~= true then
				table.insert(
					violations,
					string.format(
						"%s.%s [%s] gamepad: expected Selectable=true, measured Selectable=%s",
						component,
						entry.path,
						touchLabel,
						tostring(p.Selectable)
					)
				)
			end
			if not hasVNodeFocusFeedback(p) then
				table.insert(
					violations,
					string.format(
						"%s.%s [%s] focus: expected @SelectionGained+@SelectionLost or SelectionImageObject, measured none",
						component,
						entry.path,
						touchLabel
					)
				)
			end
			local height, measured = vnodeHeight(p)
			if height == nil or height < minHeight then
				table.insert(
					violations,
					string.format(
						"%s.%s [%s] touch target: expected >= %dpx tall, measured %s",
						component,
						entry.path,
						touchLabel,
						minHeight,
						measured
					)
				)
			end
		elseif p.Selectable == true then
			table.insert(
				violations,
				string.format(
					"%s.%s [%s] decorative: expected Selectable not set/true, measured Selectable=true",
					component,
					entry.path,
					touchLabel
				)
			)
		end
	end
	return violations
end

local COMPONENT_CASES = {
	{
		name = "Button",
		component = Button,
		props = function()
			return { label = "Buy", action = { actions = {} }, variant = "primary" }
		end,
		expected = { "Button" },
	},
	{
		name = "Choice",
		component = Choice,
		props = function()
			return { text = "Yes", action = { actions = {} } }
		end,
		expected = { "ChoiceButton" },
	},
	{
		name = "Confirm",
		component = Confirm,
		props = function()
			return {
				title = "Delete save",
				text = "This cannot be undone.",
				confirm = { actions = {} },
			}
		end,
		expected = { "ConfirmButton", "CancelButton" },
	},
	{
		name = "Form",
		component = Form,
		props = function()
			return {
				name = "contact",
				children = { element("Input", { name = "email" }) },
				submit = { actions = {} },
			}
		end,
		expected = { "FormSubmit" },
	},
	{
		name = "Input",
		component = Input,
		props = function()
			return { name = "search", placeholder = "Search", value = "", rules = { required = true } }
		end,
		expected = { "InputBox" },
	},
	{
		name = "ItemTile",
		component = ItemTile,
		props = function()
			return { name = "Sword", price = 100, rarity = "rare", action = { actions = {} } }
		end,
		expected = { "BuyButton" },
	},
	{
		name = "Quest",
		component = Quest,
		props = function()
			return {
				title = "Find the forge",
				description = "Bring back the ember.",
				objectives = {},
				rewards = {},
				action = { actions = {} },
			}
		end,
		expected = { "AcceptButton" },
	},
	{
		name = "Select(open)",
		component = Select,
		prep = function(ctx: any)
			ctx._state.open = true
		end,
		props = function()
			return {
				name = "severity",
				items = {
					element("SelectItem", { value = "low", label = "Low" }),
					element("SelectItem", { value = "high", label = "High" }),
				},
				value = "",
			}
		end,
		expected = { "SelectTrigger", "SelectOption:low", "SelectOption:high" },
	},
	{
		name = "Stepper",
		component = Stepper,
		props = function()
			return { name = "count", min = 0, max = 5, value = 2 }
		end,
		expected = { "StepperMinus", "StepperPlus" },
	},
	{
		name = "Tabs",
		component = Tabs,
		props = function()
			return {
				tabs = {
					element("Tab", { label = "Gear", children = {} }),
					element("Tab", { label = "Quests", children = {} }),
				},
			}
		end,
		expected = { "TabButton1", "TabButton2" },
	},
	{
		name = "Toggle",
		component = Toggle,
		props = function()
			return { name = "music", label = "Music", value = false }
		end,
		expected = { "Toggle" },
	},
	{
		name = "Slider",
		component = Slider,
		props = function()
			return { name = "volume", min = 0, max = 10, value = 5 }
		end,
		expected = { "Track", "Knob" },
	},
}

local function renderComponent(case: any, touch: boolean, streaming: boolean): (any, any)
	local ctx = makeCtx({
		platform = { viewport = Vector2.new(390, 844), touch = touch, gamepad = false },
		isStreaming = streaming,
	})
	if case.prep ~= nil then
		case.prep(ctx)
	end
	local node = case.component.component(case.props(), ctx)
	return node, ctx
end

local function assertVNodeCase(case: any, touch: boolean)
	local node = renderComponent(case, touch, false)
	local violations = checkVNodeTree(case.name, node, touch)
	-- Inventory check: every expected pressable must be present.
	local found = {}
	for _, entry in listHosts(node) do
		if isPressableHost(entry.node) then
			found[hostPath(entry.node)] = true
		end
	end
	for _, expectedName in case.expected do
		if not found[expectedName] then
			table.insert(
				violations,
				string.format(
					"%s.%s [%s] inventory: expected pressable instance missing",
					case.name,
					expectedName,
					if touch then "touch" else "desktop"
				)
			)
		end
	end
	T.ok(#violations == 0, table.concat(violations, "\n  "))
end

local function assertStreamingCase(case: any)
	local node = renderComponent(case, false, true)
	local violations = {}
	for _, entry in listHosts(node) do
		local item = entry.node
		if isPressableHost(item) then
			local p = item.props or {}
			if p.Active == true then
				table.insert(
					violations,
					string.format(
						"%s.%s [streaming] expected Active=false, measured Active=true",
						case.name,
						entry.path
					)
				)
			end
			if p.Selectable == true then
				table.insert(
					violations,
					string.format(
						"%s.%s [streaming] expected Selectable not true, measured Selectable=true",
						case.name,
						entry.path
					)
				)
			end
		end
	end
	T.ok(#violations == 0, table.concat(violations, "\n  "))
end

--------------------------------------------------------------------------------
-- Host widget helpers (AskBar / PanelHost use real mock Instances + layout)
--------------------------------------------------------------------------------

local function newSignal(): any
	local handlers: { any } = {}
	local signal: any = {}
	function signal:Connect(handler: any): any
		local entry: any = { handler = handler, connected = true }
		table.insert(handlers, entry)
		local connection: any = { Connected = true }
		function connection.Disconnect()
			if not entry.connected then
				return
			end
			entry.connected = false
			connection.Connected = false
		end
		entry.connection = connection
		return connection
	end
	function signal:Fire(...: any)
		for _, entry in table.clone(handlers) do
			if entry.connected then
				entry.handler(...)
			end
		end
	end
	return signal
end

local function hostTheme(): any
	local C = R.Color3
	local body = R.Font.fromEnum(R.Enum.Font.Gotham)
	return {
		name = "test",
		font = { display = body, heading = body, body = body, mono = body },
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

local function hostUIS(touch: boolean): any
	local uis: any = {
		PreferredInput = nil,
		TouchEnabled = touch == true,
		GamepadEnabled = false,
		KeyboardEnabled = true,
		MouseEnabled = true,
		OnScreenKeyboardVisible = false,
		OnScreenKeyboardPosition = R.Vector2.new(0, 0),
		OnScreenKeyboardSize = R.Vector2.new(0, 0),
		_signals = {},
	}
	uis.InputBegan = newSignal()
	uis.TextBoxFocused = newSignal()
	uis.TextBoxFocusReleased = newSignal()
	uis.LastInputTypeChanged = newSignal()
	function uis:GetPropertyChangedSignal(prop: string): any
		if self._signals[prop] == nil then
			self._signals[prop] = newSignal()
		end
		return self._signals[prop]
	end
	function uis:GetFocusedTextBox(): any
		return nil
	end
	return uis
end

local function hostGuiService(): any
	local gui: any = {
		SelectedObject = nil,
		ReducedMotionEnabled = false,
		SelectCalls = {},
		_signals = {},
	}
	function gui:GetGuiInset(): (any, any)
		return R.Vector2.new(0, 0), R.Vector2.new(0, 0)
	end
	function gui:Select(object: any)
		table.insert(self.SelectCalls, object)
		self.SelectedObject = object
	end
	function gui:GetPropertyChangedSignal(prop: string): any
		if self._signals[prop] == nil then
			self._signals[prop] = newSignal()
		end
		return self._signals[prop]
	end
	return gui
end

local function hostCAS(): any
	local cas: any = { actions = {}, unbound = {} }
	function cas:BindActionAtPriority(
		name: string,
		handler: any,
		_createTouch: boolean,
		priority: number,
		...: any
	)
		self.actions[name] = { name = name, handler = handler, priority = priority, inputs = { ... } }
	end
	function cas:BindAction(name: string, handler: any, _createTouch: boolean, ...: any)
		self.actions[name] = { name = name, handler = handler, inputs = { ... } }
	end
	function cas:UnbindAction(name: string)
		self.actions[name] = nil
		table.insert(self.unbound, name)
	end
	return cas
end

local function hostTask(): any
	local taskLib: any = { delayed = {} }
	function taskLib.delay(seconds: number, callback: () -> ())
		table.insert(taskLib.delayed, { seconds = seconds, callback = callback })
	end
	function taskLib.defer(callback: () -> ())
		callback()
	end
	return taskLib
end

local function hostCamera(width: number, height: number): any
	local camera: any = { ViewportSize = R.Vector2.new(width, height), _signals = {} }
	function camera:GetPropertyChangedSignal(prop: string): any
		if self._signals[prop] == nil then
			self._signals[prop] = newSignal()
		end
		return self._signals[prop]
	end
	return camera
end

local function hostWorkspace(camera: any): any
	local workspace: any = { CurrentCamera = camera, _signals = {} }
	function workspace:GetPropertyChangedSignal(prop: string): any
		if self._signals[prop] == nil then
			self._signals[prop] = newSignal()
		end
		return self._signals[prop]
	end
	return workspace
end

local function hostInstanceFactory(): any
	local factory: any = {}
	function factory.new(className: string, parent: any?): any
		local inst = R.Instance.new(className, parent)
		if className == "TextBox" then
			rawset(inst, "CaptureFocus", function() end)
			rawset(inst, "ReleaseFocus", function() end)
			rawset(inst, "IsFocused", function()
				return false
			end)
		end
		return inst
	end
	return factory
end

local function hostFixture(touch: boolean, width: number, height: number): any
	local playerGui = R.Instance.new("PlayerGui")
	local camera = hostCamera(width, height)
	local workspace = hostWorkspace(camera)
	local uis = hostUIS(touch)
	local gui = hostGuiService()
	local cas = hostCAS()
	local factory = hostInstanceFactory()
	local tweenService: any = {
		Create = function()
			return {
				Play = function() end,
				Cancel = function() end,
				Completed = newSignal(),
			}
		end,
	}
	local host: any = {
		Instance = factory,
		Enum = R.Enum,
		Color3 = R.Color3,
		UDim = R.UDim,
		UDim2 = R.UDim2,
		Vector2 = R.Vector2,
		TweenInfo = R.TweenInfo,
		PlayerGui = playerGui,
		GuiService = gui,
		Workspace = workspace,
		Camera = camera,
		UserInputService = uis,
		ContextActionService = cas,
		TweenService = tweenService,
		clock = function()
			return 0
		end,
		task = hostTask(),
	}
	return {
		host = host,
		playerGui = playerGui,
		camera = camera,
		workspace = workspace,
		uis = uis,
		gui = gui,
		cas = cas,
		factory = factory,
	}
end

local function safeRead(inst: any, key: string, fallback: any): any
	local ok, value = pcall(function()
		return inst[key]
	end)
	if ok and value ~= nil then
		return value
	end
	return fallback
end

local function checkHostInstances(
	component: string,
	instances: { any },
	touch: boolean,
	decorativeRoots: { any }
): { string }
	local violations = {}
	local minHeight = if touch then TOUCH_MIN else DESKTOP_MIN
	local touchLabel = if touch then "touch" else "desktop"
	local pressableSet: { [any]: boolean } = {}
	for _, inst in instances do
		pressableSet[inst] = true
		local name = tostring(safeRead(inst, "Name", inst.ClassName))
		if safeRead(inst, "Selectable", false) ~= true then
			table.insert(
				violations,
				string.format(
					"%s.%s [%s] gamepad: expected Selectable=true, measured Selectable=%s",
					component,
					name,
					touchLabel,
					tostring(safeRead(inst, "Selectable", false))
				)
			)
		end
		local selectionImage = safeRead(inst, "SelectionImageObject", nil)
		if selectionImage == nil then
			table.insert(
				violations,
				string.format(
					"%s.%s [%s] focus: expected SelectionImageObject, measured nil",
					component,
					name,
					touchLabel
				)
			)
		end
		local absSize = safeRead(inst, "AbsoluteSize", nil)
		local absY = if absSize ~= nil and type(absSize.Y) == "number" then absSize.Y else -1
		if absY < minHeight then
			table.insert(
				violations,
				string.format(
					"%s.%s [%s] touch target: expected >= %dpx tall, measured %spx",
					component,
					name,
					touchLabel,
					minHeight,
					tostring(absY)
				)
			)
		end
	end
	for _, root in decorativeRoots do
		if root ~= nil then
			local ok, descendants = pcall(function()
				return root:GetDescendants()
			end)
			if ok and type(descendants) == "table" then
				for _, inst in descendants do
					local cls = safeRead(inst, "ClassName", "")
					if
						not pressableSet[inst]
						and cls ~= "ScrollingFrame"
						and safeRead(inst, "Selectable", false) == true
					then
						table.insert(
							violations,
							string.format(
								"%s.%s [%s] decorative: expected Selectable not set/true, measured Selectable=true",
								component,
								tostring(safeRead(inst, "Name", inst.ClassName)),
								touchLabel
							)
						)
					end
				end
			end
		end
	end
	return violations
end

local function askBarPressables(parent: any): { any }
	local out = {}
	for _, inst in parent:GetDescendants() do
		local cls = inst.ClassName
		if cls == "TextButton" or cls == "ImageButton" or cls == "TextBox" then
			table.insert(out, inst)
		end
	end
	return out
end

local function assertAskBar(touch: boolean)
	local width, height = (if touch then 390 else 1280), (if touch then 844 else 720)
	local fixture = hostFixture(touch, width, height)
	local parent = R.Instance.new("ScreenGui")
	local bar = AskBar.new({
		host = fixture.host,
		parent = parent,
		theme = hostTheme(),
		placeholder = "Ask something",
		suggestions = { "Alpha", "Beta" },
		cooldown = 0,
		onSubmit = function() end,
	})
	bar:open()
	R.Mock.layout(parent, R.Vector2.new(width, height))
	local pressables = askBarPressables(parent)
	local names: { string } = {}
	local violations = checkHostInstances("AskBar", pressables, touch, { parent })
	for _, inst in pressables do
		table.insert(names, tostring(inst.Name))
	end
	table.sort(names)
	local expectedNames = { "AskInput", "SendButton", "Suggestion1", "Suggestion2" }
	if table.concat(names, ",") ~= table.concat(expectedNames, ",") then
		table.insert(
			violations,
			string.format(
				"AskBar [%s] inventory: expected %s, measured %s",
				if touch then "touch" else "desktop",
				table.concat(expectedNames, ","),
				table.concat(names, ",")
			)
		)
	end
	bar:destroy()
	T.ok(#violations == 0, table.concat(violations, "\n  "))
end

local function assertPanelHost(touch: boolean)
	local width, height = (if touch then 390 else 1280), (if touch then 844 else 720)
	local fixture = hostFixture(touch, width, height)
	local panel = PanelHost.new({
		host = fixture.host,
		theme = hostTheme(),
		platform = if touch then "touch" else "mouse",
	})
	panel:open("a1")
	panel:open("a2")
	panel:open("a3")
	panel:back() -- index 2 of 3: Back and Forward are both enabled
	R.Mock.layout(panel.screenGui, R.Vector2.new(width, height))
	local pressables = {
		panel.backButton,
		panel.forwardButton,
		panel.closeButton,
	}
	local violations = checkHostInstances("PanelHost", pressables, touch, { panel.screenGui })
	for _, inst in pressables do
		if safeRead(inst, "Active", false) ~= true then
			table.insert(
				violations,
				string.format(
					"PanelHost.%s [%s] enabled: expected Active=true when enabled, measured Active=%s",
					tostring(inst.Name),
					if touch then "touch" else "desktop",
					tostring(safeRead(inst, "Active", false))
				)
			)
		end
	end
	panel:destroy()
	T.ok(#violations == 0, table.concat(violations, "\n  "))
end

local function gapAwareIt(it: any, name: string, fn: () -> ())
	local ok = pcall(fn)
	local testName = if ok then name else "GAP: " .. name
	it(testName, fn)
end

return function(it)
	for _, case in COMPONENT_CASES do
		gapAwareIt(it, "input access: " .. case.name .. " desktop (44px, gamepad, focus)", function()
			assertVNodeCase(case, false)
		end)
		gapAwareIt(it, "input access: " .. case.name .. " touch (48px, gamepad, focus)", function()
			assertVNodeCase(case, true)
		end)
		gapAwareIt(it, "input access: " .. case.name .. " locks pressables while streaming", function()
			assertStreamingCase(case)
		end)
	end

	gapAwareIt(it, "input access: AskBar desktop controls (44px, gamepad, focus)", function()
		assertAskBar(false)
	end)
	gapAwareIt(it, "input access: AskBar touch controls (48px, gamepad, focus)", function()
		assertAskBar(true)
	end)
	gapAwareIt(it, "input access: PanelHost desktop chrome (44px, gamepad, focus)", function()
		assertPanelHost(false)
	end)
	gapAwareIt(it, "input access: PanelHost touch chrome (48px, gamepad, focus)", function()
		assertPanelHost(true)
	end)
end
