--!nonstrict
-- Brickbloom input components: vnode trees, state bindings, interactions and streaming locks.
--!nolint DeprecatedApi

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

local Themes = require("../../src/OpenUI/themes")
local Button = require("../../src/OpenUI/components/Button")
local Buttons = require("../../src/OpenUI/components/Buttons")
local Form = require("../../src/OpenUI/components/Form")
local Input = require("../../src/OpenUI/components/Input")
local Select = require("../../src/OpenUI/components/Select")
local SelectItem = require("../../src/OpenUI/components/SelectItem")
local Toggle = require("../../src/OpenUI/components/Toggle")
local Slider = require("../../src/OpenUI/components/Slider")
local Stepper = require("../../src/OpenUI/components/Stepper")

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

	ctx.lastSet = function(): any?
		local last = calls.sets[#calls.sets]
		return if last ~= nil then last.value else nil
	end
	ctx.setCount = function(): number
		return #calls.sets
	end
	ctx.lastTrigger = function(): any?
		return calls.triggers[#calls.triggers]
	end

	if overrides ~= nil then
		for key, value in overrides do
			ctx[key] = value
		end
	end
	return ctx
end

local function find(node: any, predicate: (any) -> boolean): any
	if type(node) ~= "table" then
		return nil
	end
	if predicate(node) then
		return node
	end
	for _, child in node.children or {} do
		local found = find(child, predicate)
		if found ~= nil then
			return found
		end
	end
	return nil
end

local function findHost(node: any, class: string, name: string?): any
	return find(node, function(item: any): boolean
		return item.kind == "host"
			and item.class == class
			and (name == nil or (item.props ~= nil and item.props.Name == name))
	end)
end

local function findAllHost(node: any, class: string, name: string?): { any }
	local out: { any } = {}
	local function visit(item: any)
		if type(item) ~= "table" then
			return
		end
		if
			item.kind == "host"
			and item.class == class
			and (name == nil or (item.props ~= nil and item.props.Name == name))
		then
			table.insert(out, item)
		end
		for _, child in item.children or {} do
			visit(child)
		end
	end
	visit(node)
	return out
end

local function findAllElements(node: any): { any }
	local out: { any } = {}
	local function visit(item: any)
		if type(item) ~= "table" then
			return
		end
		if item.kind == "element" then
			table.insert(out, item)
			return
		end
		for _, child in item.children or {} do
			visit(child)
		end
	end
	visit(node)
	return out
end

local function press(node: any)
	local handler = node.props["@Activated"]
	T.ok(type(handler) == "function", "expected Activated handler")
	handler()
end

local function propNames(def: any): { string }
	local names: { string } = {}
	for index, entry in def.props do
		names[index] = entry[1]
	end
	return names
end

return function(it)
	it("components expose the Brickbloom prop names, order and reactive bindings", function()
		local expected = {
			{ def = Button, names = { "label", "action", "variant", "share" }, required = { "label" } },
			{ def = Buttons, names = { "buttons" }, required = { "buttons" } },
			{ def = Form, names = { "name", "children", "submit" }, required = { "name", "children" } },
			{ def = Input, names = { "name", "placeholder", "value", "rules" }, required = { "name" } },
			{ def = Select, names = { "name", "items", "value" }, required = { "name", "items" } },
			{ def = SelectItem, names = { "value", "label" }, required = { "value", "label" } },
			{ def = Toggle, names = { "name", "label", "value" }, required = { "name", "label" } },
			{
				def = Slider,
				names = { "name", "min", "max", "step", "value" },
				required = { "name", "min", "max" },
			},
			{ def = Stepper, names = { "name", "min", "max", "value" }, required = { "name", "min", "max" } },
		}
		for _, spec in expected do
			T.ok(
				spec.def.name ~= nil and type(spec.def.description) == "string" and #spec.def.description > 0
			)
			T.ok(type(spec.def.component) == "function", spec.def.name .. " has component function")
			T.eq(propNames(spec.def), spec.names, spec.def.name .. " prop order")
			local required: { [string]: boolean } = {}
			for _, name in spec.required do
				required[name] = true
			end
			for _, entry in spec.def.props do
				if required[entry[1]] then
					T.eq(entry.required, true, spec.def.name .. "." .. entry[1] .. " required")
				end
			end
		end
		for _, def in { Input, Select, Toggle, Slider, Stepper } do
			local valueEntry: any = nil
			for _, entry in def.props do
				if entry[1] == "value" then
					valueEntry = entry
					break
				end
			end
			T.ok(valueEntry ~= nil and valueEntry.reactive == true, def.name .. ".value is reactive")
		end
	end)

	it("Button builds a tall themed button, triggers its action and locks while streaming", function()
		local ctx = makeCtx()
		local action = { actions = { { action = "ToAssistant", args = { "Buy" } } } }
		local node = Button.component({ label = "Buy", action = action, variant = "primary" }, ctx)
		T.eq(node.class, "TextButton")
		T.eq(node.props.Text, "Buy")
		T.eq(node.props.Active, true)
		T.eq(node.props.Selectable, true)
		T.ok(node.props.Size.Y.Offset >= 44)
		T.ok(node.props["@SelectionGained"] ~= nil)
		T.ok(node.props.BackgroundColor3 == ctx.theme.tone.primary.fill)
		press(node)
		local trigger = ctx.lastTrigger()
		T.ok(trigger ~= nil and trigger.label == "Buy" and trigger.action == action)

		local secondary = Button.component({ label = "Cancel", variant = "secondary" }, ctx)
		T.ok(secondary.props.BackgroundColor3 == ctx.theme.color.surfaceAlt)
		press(secondary)
		T.eq(ctx.lastTrigger().label, "Cancel")
		T.eq(ctx.lastTrigger().action, nil)

		local touchCtx = makeCtx({
			platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
		})
		local touch = Button.component({ label = "Tap" }, touchCtx)
		T.eq(touch.props.Size.Y.Offset, 48)

		local streamingCtx = makeCtx({ isStreaming = true })
		local locked = Button.component({ label = "Wait", action = action }, streamingCtx)
		T.eq(locked.props.Active, false)
		T.eq(locked.props.Selectable, false)
		press(locked)
		T.eq(#streamingCtx._calls.triggers, 0)
	end)

	it("Buttons lays out a wrapping row of rendered buttons", function()
		local ctx = makeCtx()
		local node = Buttons.component({
			buttons = { element("Button", { label = "A" }), element("Button", { label = "B" }) },
		}, ctx)
		T.eq(node.class, "Frame")
		T.eq(node.props.Name, "Buttons")
		local layout = findHost(node, "UIListLayout")
		T.ok(layout ~= nil)
		T.eq(layout.props.FillDirection, Enum.FillDirection.Horizontal)
		T.eq(layout.props.Wraps, true)
		local rendered = findAllElements(node)
		T.eq(#rendered, 2)
		T.eq(rendered[1].el.typeName, "Button")
	end)

	it("Form scopes children with formName and renders an optional submit button", function()
		local ctx = makeCtx()
		local childA = element("Input", { name = "email" })
		local childB = element("Button", { label = "Send" })
		local node = Form.component({
			name = "contact",
			children = { childA, childB },
		}, ctx)
		T.eq(node.props.Name, "Form")
		local elements = findAllElements(node)
		T.eq(#elements, 2)
		for _, rendered in elements do
			T.ok(rendered.scope ~= nil, "child has scope")
			T.eq(rendered.scope.formName, "contact")
		end

		local submitAction = { type = "continue_conversation", message = "Send" }
		local withSubmit = Form.component({
			name = "contact",
			children = { childA },
			submit = submitAction,
		}, ctx)
		local submit = findHost(withSubmit, "TextButton", "FormSubmit")
		T.ok(submit ~= nil, "submit button rendered")
		T.ok(submit.props.Size.Y.Offset >= 44)
		press(submit)
		local trigger = ctx.lastTrigger()
		T.ok(trigger ~= nil and trigger.action == submitAction)
	end)

	it("Input keeps a stable TextBox Key, writes on change/FocusLost and shows validation", function()
		local ctx = makeCtx()
		local rules = { required = true, minLength = 3 }
		local node = Input.component({
			name = "search",
			placeholder = "Search",
			value = "",
			rules = rules,
		}, ctx)
		T.eq(node.props.Name, "Input")
		local box = findHost(node, "TextBox", "InputBox")
		T.ok(box ~= nil, "TextBox exists")
		T.eq(box.key, "input:search")
		T.eq(box.props.Key, "input:search")
		T.eq(box.props.PlaceholderText, "Search")
		T.eq(box.props.Text, "")
		T.eq(box.props.TextEditable, true)
		T.eq(box.props.Selectable, true)
		T.ok(box.props.Size.Y.Offset >= 44)
		T.ok(box.props["@SelectionGained"] ~= nil)
		local label = findHost(node, "TextLabel", "Label")
		T.ok(label ~= nil and label.props.Text == "search")
		local message = findHost(node, "TextLabel", "ValidationMessage")
		T.ok(message ~= nil)
		T.eq(message.props.Text, "This field is required")
		T.eq(message.props.Visible, true)

		box.props["Changed:Text"]("hey")
		T.eq(ctx.lastSet(), "hey")
		local valueField = ctx._fields.search
		T.eq(valueField.value, "hey")
		box.props["@FocusLost"]()
		T.eq(ctx.lastSet(), "hey")

		local fakeBox = { Text = "from-ref" }
		box.props.Bind(fakeBox)
		box.props["@FocusLost"]()
		T.eq(ctx.lastSet(), "from-ref")

		local rerendered = Input.component({
			name = "search",
			placeholder = "Search",
			value = "",
			rules = rules,
		}, ctx)
		local boxAgain = findHost(rerendered, "TextBox", "InputBox")
		T.eq(boxAgain.key, box.key, "TextBox Key stays stable across re-renders")
		T.eq(boxAgain.props.Text, "from-ref")
		local msgAgain = findHost(rerendered, "TextLabel", "ValidationMessage")
		T.eq(msgAgain.props.Visible, false, "valid typed text clears the message")

		local validCtx = makeCtx()
		local valid = Input.component({
			name = "email",
			value = "a@b.co",
			rules = { required = true, email = true },
		}, validCtx)
		local validMessage = findHost(valid, "TextLabel", "ValidationMessage")
		T.eq(validMessage.props.Visible, false)

		local streamingCtx = makeCtx({ isStreaming = true })
		local locked = Input.component({ name = "locked", value = "x" }, streamingCtx)
		local lockedBox = findHost(locked, "TextBox", "InputBox")
		T.eq(lockedBox.props.TextEditable, false)
		T.eq(lockedBox.props.Active, false)
		T.eq(lockedBox.props.Selectable, false)
		lockedBox.props["Changed:Text"]("nope")
		lockedBox.props["@FocusLost"]()
		T.eq(streamingCtx.setCount(), 0)
	end)

	it("Toggle flips its bound value with an animated knob", function()
		local ctx = makeCtx()
		local node = Toggle.component({ name = "music", label = "Music", value = false }, ctx)
		T.eq(node.class, "TextButton")
		T.eq(node.props.Name, "Toggle")
		T.eq(node.props.Selectable, true)
		T.ok(node.props.Size.Y.Offset >= 44)
		T.ok(node.props["@SelectionGained"] ~= nil)
		local label = findHost(node, "TextLabel", "Label")
		T.ok(label ~= nil and label.props.Text == "Music")
		local knob = findHost(node, "Frame", "Knob")
		T.ok(knob ~= nil, "Knob exists")
		local offX = knob.props.Position.X.Offset

		press(node)
		T.eq(ctx.lastSet(), true)
		T.eq(ctx._fields.music.value, true)

		local rerendered = Toggle.component({ name = "music", label = "Music", value = false }, ctx)
		local knobOn = findHost(rerendered, "Frame", "Knob")
		T.ok(knobOn.props.Position.X.Offset > offX, "knob moves to the on position")
		T.ok(knobOn.props.Enter ~= nil and knobOn.props.Enter.info == ctx.theme.motion.fast)

		local touchCtx = makeCtx({
			platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
		})
		local touch = Toggle.component({ name = "music", label = "Music", value = false }, touchCtx)
		T.eq(touch.props.Size.Y.Offset, 48)

		local streamingCtx = makeCtx({ isStreaming = true })
		local locked = Toggle.component({ name = "music", label = "Music", value = false }, streamingCtx)
		T.eq(locked.props.Active, false)
		T.eq(locked.props.Selectable, false)
		press(locked)
		T.eq(streamingCtx.setCount(), 0)
	end)

	it("Slider fill reflects the value inside a range that does not start at 0", function()
		local node = Slider.component({ name = "level", min = 10, max = 20, step = 1, value = 15 }, makeCtx())
		local fill = findHost(node, "Frame", "Fill")
		T.ok(fill ~= nil)
		T.eq(fill.props.Size.X.Scale, 0.5)
	end)

	it("Slider drags, jumps on click, snaps to step and clamps to bounds", function()
		local ctx = makeCtx()
		local node = Slider.component({
			name = "sensitivity",
			min = 0,
			max = 100,
			step = 10,
			value = 0,
		}, ctx)
		T.eq(node.props.Name, "Slider")
		local track = findHost(node, "Frame", "Track")
		local knob = findHost(node, "TextButton", "Knob")
		local valueLabel = findHost(node, "TextLabel", "ValueLabel")
		T.ok(track ~= nil and knob ~= nil and valueLabel ~= nil)
		T.ok(track.props.Size.Y.Offset >= 44)
		T.ok(track.props.Selectable and knob.props.Selectable)
		T.ok(track.props["@SelectionGained"] ~= nil and knob.props["@SelectionGained"] ~= nil)
		T.eq(valueLabel.props.Text, "0")

		local fakeTrack = {
			AbsolutePosition = Vector2.new(100, 0),
			AbsoluteSize = Vector2.new(200, 44),
		}
		track.props.Bind(fakeTrack)

		track.props["@InputBegan"]({ Position = Vector2.new(100 + 0.44 * 200, 20) }, false)
		T.eq(ctx.lastSet(), 40, "track click snaps 44 to step 10")

		track.props["@InputBegan"]({ Position = Vector2.new(1000, 20) }, false)
		T.eq(ctx.lastSet(), 100, "clamped to max")
		track.props["@InputBegan"]({ Position = Vector2.new(-500, 20) }, false)
		T.eq(ctx.lastSet(), 0, "clamped to min")

		knob.props["@InputBegan"]({ Position = Vector2.new(150, 20) }, false)
		T.eq(ctx._state.dragging, true)
		knob.props["@InputChanged"]({ Position = Vector2.new(100 + 0.55 * 200, 20) })
		T.eq(ctx.lastSet(), 60, "knob drag snaps 55 to step 10")
		knob.props["@InputEnded"]()
		T.eq(ctx._state.dragging, false)

		local rerendered = Slider.component({
			name = "sensitivity",
			min = 0,
			max = 100,
			step = 10,
			value = 0,
		}, ctx)
		T.eq(findHost(rerendered, "TextLabel", "ValueLabel").props.Text, "60")

		local streamingCtx = makeCtx({ isStreaming = true })
		local locked = Slider.component({
			name = "sensitivity",
			min = 0,
			max = 100,
			step = 10,
			value = 50,
		}, streamingCtx)
		local lockedTrack = findHost(locked, "Frame", "Track")
		local lockedKnob = findHost(locked, "TextButton", "Knob")
		T.eq(lockedTrack.props.Active, false)
		T.eq(lockedTrack.props.Selectable, false)
		T.eq(lockedKnob.props.Active, false)
		T.eq(lockedKnob.props.Selectable, false)
		lockedTrack.props.Bind(fakeTrack)
		lockedTrack.props["@InputBegan"]({ Position = Vector2.new(150, 20) }, false)
		lockedKnob.props["@InputBegan"]({ Position = Vector2.new(150, 20) }, false)
		lockedKnob.props["@InputChanged"]({ Position = Vector2.new(150, 20) })
		T.eq(streamingCtx.setCount(), 0)
	end)

	it("Stepper steps within min and max bounds", function()
		local ctx = makeCtx()
		local node = Stepper.component({ name = "count", min = 0, max = 2, value = 1 }, ctx)
		T.eq(node.props.Name, "Stepper")
		local minus = findHost(node, "TextButton", "StepperMinus")
		local plus = findHost(node, "TextButton", "StepperPlus")
		T.ok(minus ~= nil and plus ~= nil)
		T.ok(minus.props.Size.Y.Offset >= 44 and plus.props.Size.Y.Offset >= 44)
		T.eq(minus.props.Selectable, true)
		T.ok(minus.props["@SelectionGained"] ~= nil)
		T.eq(findHost(node, "TextLabel", "ValueLabel").props.Text, "1")

		press(minus)
		T.eq(ctx.lastSet(), 0)
		press(plus)
		T.eq(ctx.lastSet(), 2)

		local atMinCtx = makeCtx()
		local atMin = Stepper.component({ name = "count", min = 0, max = 2, value = 0 }, atMinCtx)
		local minMinus = findHost(atMin, "TextButton", "StepperMinus")
		T.eq(minMinus.props.Active, false, "minus disabled at min")
		press(minMinus)
		T.eq(atMinCtx.setCount(), 0, "cannot go below min")

		local atMaxCtx = makeCtx()
		local atMax = Stepper.component({ name = "count", min = 0, max = 2, value = 2 }, atMaxCtx)
		local maxPlus = findHost(atMax, "TextButton", "StepperPlus")
		T.eq(maxPlus.props.Active, false, "plus disabled at max")
		press(maxPlus)
		T.eq(atMaxCtx.setCount(), 0, "cannot go above max")

		local clamped = Stepper.component({ name = "count", min = 0, max = 2, value = 9 }, makeCtx())
		T.eq(findHost(clamped, "TextLabel", "ValueLabel").props.Text, "2")

		local touchCtx = makeCtx({
			platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
		})
		local touch = Stepper.component({ name = "count", min = 0, max = 5, value = 2 }, touchCtx)
		T.eq(findHost(touch, "TextButton", "StepperMinus").props.Size.Y.Offset, 48)

		local streamingCtx = makeCtx({ isStreaming = true })
		local locked = Stepper.component({ name = "count", min = 0, max = 5, value = 2 }, streamingCtx)
		T.eq(findHost(locked, "TextButton", "StepperMinus").props.Active, false)
		T.eq(findHost(locked, "TextButton", "StepperPlus").props.Active, false)
	end)

	it("Select opens and closes with ctx.state, shows option labels and sets its value", function()
		local ctx = makeCtx()
		local items = {
			element("SelectItem", { value = "low", label = "Low" }),
			element("SelectItem", { value = "medium", label = "Medium" }),
			element("SelectItem", { value = "high", label = "High" }),
		}
		local node = Select.component({ name = "severity", items = items, value = "" }, ctx)
		T.eq(node.props.Name, "Select")
		local trigger = findHost(node, "TextButton", "SelectTrigger")
		T.ok(trigger ~= nil, "trigger exists")
		T.eq(trigger.props.Text, "Select...")
		T.eq(trigger.props.Selectable, true)
		T.ok(trigger.props["@SelectionGained"] ~= nil)
		T.ok(trigger.props.Size.Y.Offset >= 44)
		T.eq(findHost(node, "Frame", "SelectList"), nil, "list starts closed")

		press(trigger)
		T.eq(ctx._state.open, true, "trigger opens the list")
		press(trigger)
		T.eq(ctx._state.open, false, "trigger closes the list")

		press(trigger)
		local opened = Select.component({ name = "severity", items = items, value = "" }, ctx)
		local list = findHost(opened, "Frame", "SelectList")
		T.ok(list ~= nil, "list panel rendered when open")
		local optionButtons = findAllHost(opened, "TextButton")
		local mediumButton = findHost(opened, "TextButton", "SelectOption:medium")
		T.ok(mediumButton ~= nil)
		T.eq(mediumButton.props.Text, "Medium")
		T.ok(#optionButtons >= 4)
		for _, option in optionButtons do
			T.ok(option.props.Size.Y.Offset >= 44)
		end

		press(mediumButton)
		T.eq(ctx.lastSet(), "medium")
		T.eq(ctx._state.open, false, "choosing an option closes the list")

		local selected = Select.component({ name = "severity", items = items, value = "" }, ctx)
		local selectedTrigger = findHost(selected, "TextButton", "SelectTrigger")
		T.eq(selectedTrigger.props.Text, "Medium", "trigger shows the current label")
		T.eq(findHost(selected, "Frame", "SelectList"), nil)

		local streamingCtx = makeCtx({ isStreaming = true })
		streamingCtx._state.open = true
		local locked = Select.component({ name = "severity", items = items, value = "" }, streamingCtx)
		local lockedTrigger = findHost(locked, "TextButton", "SelectTrigger")
		T.eq(lockedTrigger.props.Active, false)
		T.eq(lockedTrigger.props.Selectable, false)
		T.eq(findHost(locked, "Frame", "SelectList"), nil, "cannot show list while streaming")
	end)

	it("SelectItem renders its label and streaming lock helper works on all inputs", function()
		local ctx = makeCtx()
		local item = SelectItem.component({ value = "low", label = "Low" }, ctx)
		T.eq(item.class, "TextLabel")
		T.eq(item.props.Text, "Low")

		local streaming = makeCtx({ isStreaming = true })
		local button = Button.component({ label = "Go" }, streaming)
		local input = Input.component({ name = "q" }, streaming)
		local toggle = Toggle.component({ name = "t", label = "T" }, streaming)
		local slider = Slider.component({ name = "s", min = 0, max = 10 }, streaming)
		local stepper = Stepper.component({ name = "n", min = 0, max = 10 }, streaming)
		for _, node in { button, input, toggle, slider, stepper } do
			local interactive = find(node, function(host: any): boolean
				return host.kind == "host"
					and (host.class == "TextButton" or host.class == "TextBox")
					and (
						host.props.Active == true
						or host.props.Selectable == true
						or host.props.TextEditable == true
					)
			end)
			T.eq(interactive, nil, "no active input while streaming")
		end
	end)
end
