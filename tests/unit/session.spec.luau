--!strict
-- Session + reconciler end to end: streamed OpenUI Lang text -> runtime -> Session ->
-- reconciler -> real instances (wrapped by the mock proxy only for signals, which Lune lacks).

local T = require("../t")
local FakeTask = require("../support/fake-task")
local Js = require("../../src/OpenUI/lang/js")
local Library = require("../../src/OpenUI/lang/library")
local V = require("../../src/OpenUI/render/vnode")
local Session = require("../../src/OpenUI/render/session")
local R = require("../mock/roblox")

local function strSchema(): any
	return Js.ordered({ type = "string" }, { "type" })
end

local function ref(name: string): any
	return Js.ordered({ ["$ref"] = "#/$defs/" .. name }, { "$ref" })
end

local function propText(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

type Tracker = {
	byId: { [string]: any },
	mounts: { [string]: number },
	remounts: { { id: string, previous: any, instance: any } },
}

local function newTracker(): Tracker
	return { byId = {}, mounts = {}, remounts = {} }
end

local function refFor(tracker: Tracker, ctx: any): (any) -> ()
	local id = tostring(ctx.el.componentId or ctx.el.statementId or ctx.el.typeName)
	return function(inst: any)
		local previous = tracker.byId[id]
		if previous == nil then
			tracker.byId[id] = inst
			tracker.mounts[id] = 1
		else
			tracker.mounts[id] = (tracker.mounts[id] or 1) + 1
			table.insert(tracker.remounts, {
				id = id,
				previous = previous,
				instance = inst,
			})
			tracker.byId[id] = inst
		end
	end
end

local function makeLibrary(tracker: Tracker): any
	local Panel = Library.defineComponent({
		name = "Panel",
		description = "A panel with a title and children",
		props = Library.props({
			{ "title", strSchema(), required = true },
			{
				"children",
				Js.ordered({ type = "array" }, { "type" }),
				required = true,
			},
		}),
	})

	local Text = Library.defineComponent({
		name = "Text",
		description = "A text label",
		props = Library.props({
			{ "text", strSchema(), required = true },
		}),
	})

	local Button = Library.defineComponent({
		name = "Button",
		description = "A clickable button",
		props = Library.props({
			{ "label", strSchema(), required = true },
			{ "action", ref("ActionExpression") },
		}),
	})

	local Counter = Library.defineComponent({
		name = "Counter",
		description = "Local state counter",
		props = Library.props({}),
	})

	local Boom = Library.defineComponent({
		name = "Boom",
		description = "A component that throws while rendering",
		props = Library.props({}),
	})

	local Ping = Library.defineAction({
		name = "Ping",
		description = "Send a ping to the library action handler",
		params = Library.props({
			{ "target", strSchema(), required = true },
		}),
	})

	local function panel(props: any, ctx: any): any
		return V.h("Frame", {
			Name = "Panel",
			Ref = refFor(tracker, ctx),
		}, {
			V.h("TextLabel", {
				Name = "Title",
				Text = propText(props.title),
			}),
			V.h("UIListLayout", { Name = "Layout" }),
			ctx.renderList(props.children),
		})
	end

	local function text(props: any, ctx: any): any
		return V.h("TextLabel", {
			Name = "Text",
			Text = propText(props.text),
			Ref = refFor(tracker, ctx),
		})
	end

	local function button(props: any, ctx: any): any
		local label = propText(props.label)
		local action = props.action
		if action == Js.null then
			action = nil
		end
		return V.h("TextButton", {
			Name = "Button",
			Text = label,
			Ref = refFor(tracker, ctx),
			["@Activated"] = function()
				ctx.trigger(label, action)
			end,
		})
	end

	local function counter(_props: any, ctx: any): any
		local count, setCount = ctx.state("count", 0)
		local value = tonumber(count) or 0
		return V.h("Frame", {
			Name = "Counter",
			Ref = refFor(tracker, ctx),
		}, {
			V.h("TextLabel", {
				Name = "Count",
				Text = "Count: " .. tostring(value),
			}),
			V.h("TextButton", {
				Name = "Increment",
				Text = "+",
				["@Activated"] = function()
					setCount(value + 1)
				end,
			}),
		})
	end

	local function boom(_props: any, ctx: any): any
		error("boom from " .. tostring(ctx.typeName))
	end

	Panel.component = panel
	Text.component = text
	Button.component = button
	Counter.component = counter
	Boom.component = boom

	return Library.createLibrary({
		components = Js.array({ Panel, Text, Button, Counter, Boom }),
		actions = Js.array({ Ping }),
		root = "Panel",
		id = "session-test",
	})
end

local function makeHost()
	local host = {
		Instance = R.Instance,
		TweenService = {
			Create = function(_self: any, inst: any, _info: any, goals: any)
				return {
					Play = function()
						for key, value in goals do
							inst[key] = value
						end
					end,
				}
			end,
		},
		defer = function(fn: () -> ())
			fn()
		end,
		clock = function()
			return 0
		end,
		task = FakeTask.new(),
	}
	return host
end

local function newSession(options: any?): (any, Tracker, any)
	local tracker = newTracker()
	local opts = options or {}
	local library = opts.library or makeLibrary(tracker)
	local parent = opts.parent or R.Instance.new("Folder")
	local callbacks = opts.callbacks or {}
	local session = Session.new({
		parent = parent,
		library = library,
		theme = opts.theme or {},
		callbacks = callbacks,
		host = makeHost(),
		platform = opts.platform or {},
		initialState = opts.initialState,
		toolProvider = opts.toolProvider,
	})
	return session, tracker, parent
end

local function snapshot(inst: any): any
	local text: any = nil
	if inst:IsA("TextLabel") or inst:IsA("TextButton") then
		text = inst.Text
	end
	local children = {}
	for _, child in inst:GetChildren() do
		table.insert(children, snapshot(child))
	end
	return {
		class = inst.ClassName,
		name = inst.Name,
		text = text,
		children = children,
	}
end

local function treeSnapshot(parent: any): any
	local out = {}
	for _, child in parent:GetChildren() do
		table.insert(out, snapshot(child))
	end
	return out
end

local function allInstances(parent: any): { any }
	local out: { any } = {}
	local function walk(inst: any)
		for _, child in inst:GetChildren() do
			table.insert(out, child)
			walk(child)
		end
	end
	walk(parent)
	return out
end

local function containsInstance(list: { any }, target: any): boolean
	for _, inst in list do
		if inst == target then
			return true
		end
	end
	return false
end

local function findByName(parent: any, name: string): any
	for _, inst in allInstances(parent) do
		if inst.Name == name then
			return inst
		end
	end
	return nil
end

local STREAM_PROGRAM = table.concat({
	'root = Panel("Shop", [heading, body, cta])',
	'heading = Text("Welcome")',
	"body = Counter()",
	'cta = Button("Go", @ToAssistant("hi"))',
}, "\n")

-- Literal text is filled in while streaming, so its TextLabel exists early and its Text grows.
local TEXT_STREAM_PROGRAM = 'root = Text("Hello streaming world")'

return function(it)
	it("after a slow streamed render, the next render waits instead of taking the next frame", function()
		local session = newSession()
		local deferred = 0
		session.host.defer = function(fn: () -> ())
			deferred += 1
			fn()
		end
		session:setResponse('root = Panel("P", [Text("hi")])', true)
		T.eq(deferred, 1, "fast renders use the next frame")
		session.lastRenderCost = 1
		session:setResponse('root = Panel("P", [Text("hi there")])', true)
		T.eq(deferred, 1, "a slow render pushes the next one onto a delay")
		T.eq(session.scheduled, true)
		session:destroy()
	end)

	it("counts pieces that are named but not streamed yet", function()
		local session = newSession()
		session:setResponse('root = Panel("P", [a, b])\na = Text("x")\n', true)
		T.eq(session.pending, 1)
		session:setResponse('root = Panel("P", [a, b])\na = Text("x")\nb = Text("y")', false)
		T.eq(session.pending, 0)
		session:destroy()
	end)

	it("renders a full program to the expected instance tree", function()
		local session, _tracker, parent = newSession()
		session:setResponse(STREAM_PROGRAM, false)
		T.eq(treeSnapshot(parent), {
			{
				class = "Frame",
				name = "Panel",
				text = nil,
				children = {
					{ class = "TextLabel", name = "Title", text = "Shop", children = {} },
					{ class = "UIListLayout", name = "Layout", text = nil, children = {} },
					{
						class = "TextLabel",
						name = "Text",
						text = "Welcome",
						children = {},
					},
					{
						class = "Frame",
						name = "Counter",
						text = nil,
						children = {
							{
								class = "TextLabel",
								name = "Count",
								text = "Count: 0",
								children = {},
							},
							{
								class = "TextButton",
								name = "Increment",
								text = "+",
								children = {},
							},
						},
					},
					{
						class = "TextButton",
						name = "Button",
						text = "Go",
						children = {},
					},
				},
			},
		})
		session:destroy()
	end)

	it("streams in place at 1-byte, 7-byte and whole chunks without remounting", function()
		local function run(chunkSize: number?): (any, Tracker, any)
			local session, tracker, parent = newSession()
			local seenInstances: { [string]: any } = {}
			local offset = 1
			while offset <= #STREAM_PROGRAM do
				local stop = if chunkSize == nil
					then #STREAM_PROGRAM
					else math.min(#STREAM_PROGRAM, offset + chunkSize - 1)
				local chunk = string.sub(STREAM_PROGRAM, offset, stop)
				session:append(chunk)
				session:render()
				local instances = allInstances(parent)
				for _, inst in instances do
					local key = inst.ClassName .. ":" .. inst.Name
					local previous = seenInstances[key]
					if previous ~= nil then
						T.ok(previous == inst, "instance " .. key .. " must stay the same object")
					else
						seenInstances[key] = inst
					end
				end
				for id in tracker.byId do
					T.ok(
						containsInstance(instances, tracker.byId[id]),
						"instance for " .. id .. " must stay on screen"
					)
				end
				offset = stop + 1
			end
			session:finish()
			T.eq(#tracker.remounts, 0, "streaming must not remount components")
			for id, count in tracker.mounts do
				T.eq(count, 1, "component " .. id .. " mounts exactly once")
			end
			return session, tracker, parent
		end

		local whole, _wholeTracker, wholeParent = run(nil)
		local wholeTree = treeSnapshot(wholeParent)
		whole:destroy()

		for _, size in { 1, 7 } do
			local session, _tracker, parent = run(size)
			T.eq(treeSnapshot(parent), wholeTree, size .. "-byte stream matches whole tree")
			session:destroy()
		end
	end)

	it("updates a Text prop in place while a string literal streams in", function()
		local session, tracker, parent = newSession()
		local firstInstance: any = nil
		local previousText = ""
		for i = 1, #TEXT_STREAM_PROGRAM do
			local prefix = string.sub(TEXT_STREAM_PROGRAM, 1, i)
			session:setResponse(prefix, true)
			local label = findByName(parent, "Text")
			if label ~= nil then
				if firstInstance == nil then
					firstInstance = label
				else
					T.ok(label == firstInstance, "TextLabel must update in place")
				end
				T.ok(
					string.sub(label.Text, 1, #previousText) == previousText,
					"streamed text should only grow"
				)
				T.ok(#label.Text >= #previousText, "streamed text should not shrink")
				previousText = label.Text
			end
		end
		session:finish()
		local label = findByName(parent, "Text")
		T.ok(label ~= nil)
		T.ok(label == firstInstance)
		T.eq(label.Text, "Hello streaming world")
		T.eq(#tracker.remounts, 0)
		session:destroy()
	end)

	it("keeps ctx.state across rerenders and new chunks, incrementing on Activated", function()
		local session, tracker, parent = newSession()
		local prefix = 'root = Panel("P", [counter, note])\ncounter = Counter()\nnote = Text("A'
		session:setResponse(prefix, true)

		local counter = findByName(parent, "Counter")
		T.ok(counter ~= nil, "Counter should render from a partial stream")
		local countLabel = findByName(counter, "Count")
		local increment = findByName(counter, "Increment")
		T.eq(countLabel.Text, "Count: 0")
		local countInstance = countLabel
		local incrementInstance = increment

		-- Reconciler connects @Activated on the TextButton; firing it runs the handler.
		increment.Activated:Fire()
		T.eq(countLabel.Text, "Count: 1")
		T.ok(findByName(parent, "Count") == countInstance, "Count label updates in place")
		T.ok(findByName(parent, "Increment") == incrementInstance, "Increment stays in place")

		session:append('B")')
		T.eq(findByName(parent, "Count").Text, "Count: 1", "state survives a new chunk")

		findByName(parent, "Increment").Activated:Fire()
		T.eq(findByName(parent, "Count").Text, "Count: 2")
		T.ok(findByName(parent, "Count") == countInstance)
		T.eq(#tracker.remounts, 0)
		session:destroy()
	end)

	it("calls onAction with continue_conversation for @ToAssistant", function()
		local events: { any } = {}
		local session, _tracker, parent = newSession({
			callbacks = {
				onAction = function(event: any)
					table.insert(events, event)
				end,
			},
		})
		session:setResponse('root = Panel("P", [Button("Ask", @ToAssistant("hi"))])', false)
		local button = findByName(parent, "Button")
		T.ok(button ~= nil)
		button.Activated:Fire()
		T.eq(#events, 1)
		T.eq(events[1].type, "continue_conversation")
		T.eq(events[1].humanFriendlyMessage, "hi")
		session:destroy()
	end)

	it("calls onAction with the library action name and params", function()
		local events: { any } = {}
		local session, _tracker, parent = newSession({
			callbacks = {
				onAction = function(event: any)
					table.insert(events, event)
				end,
			},
		})
		session:setResponse('root = Panel("P", [Button("Ping", @Ping("target-1"))])', false)
		local button = findByName(parent, "Button")
		T.ok(button ~= nil)
		button.Activated:Fire()
		T.eq(#events, 1)
		T.eq(events[1].type, "Ping")
		T.eq(events[1].params.target, "target-1")
		session:destroy()
	end)

	it("contains a component error so siblings still render", function()
		local reports: { any } = {}
		local session, _tracker, parent = newSession({
			callbacks = {
				onError = function(errors: any)
					table.insert(reports, errors)
				end,
			},
		})
		session:setResponse('root = Panel("Errors", [Text("before"), Boom(), Text("after")])', false)

		local labels = {}
		for _, inst in allInstances(parent) do
			if inst.Name == "Text" then
				table.insert(labels, inst.Text)
			end
		end
		T.eq(labels, { "before", "after" })
		-- Panel, Title, Layout and the two sibling labels; the failed component has no child.
		T.eq(#allInstances(parent), 5)

		T.ok(#reports > 0, "onError should report the failed component")
		local hasRenderError = false
		for _, errors in reports do
			for _, err in errors do
				if err.code == "render-error" then
					hasRenderError = true
				end
			end
		end
		T.ok(hasRenderError, "expected a render-error report")
		session:destroy()
	end)

	it("render errors keep the component name and thrown message", function()
		local reports: { any } = {}
		local session, _tracker, _parent = newSession({
			callbacks = {
				onError = function(errors: any)
					table.insert(reports, errors)
				end,
			},
		})
		session:setResponse('root = Panel("Errors", [Text("before"), Boom(), Text("after")])', false)
		local renderError: any = nil
		for _, errors in reports do
			for _, err in errors do
				if err.code == "render-error" then
					renderError = err
				end
			end
		end
		T.ok(renderError ~= nil, "expected a render-error report")
		-- Session passes `{ message = ... }` to runtime.setRenderError, but the reporter
		-- reads `{ component, error }`, so the report is "Component undefined render failed:
		-- undefined" instead of the failing component and its thrown message.
		T.eq(renderError.component, "Boom")
		T.eq(renderError.message, "Component Boom render failed: boom from Boom")
		session:destroy()
	end)

	it("destroy removes every instance and disconnects event handlers", function()
		local events: { any } = {}
		local session, _tracker, parent = newSession({
			callbacks = {
				onAction = function(event: any)
					table.insert(events, event)
				end,
			},
		})
		session:setResponse('root = Panel("P", [Button("Ask", @ToAssistant("hi"))])', false)
		local button = findByName(parent, "Button")
		T.ok(button ~= nil)
		T.ok(#parent:GetChildren() > 0)

		session:destroy()
		T.eq(#parent:GetChildren(), 0, "destroy should remove the mounted tree")
		button.Activated:Fire()
		T.eq(#events, 0, "destroy should disconnect @Activated handlers")
	end)

	it("a destroyed session does not render again", function()
		local session, _tracker, parent = newSession()
		session:setResponse('root = Panel("P", [Text("hi")])', false)
		session:destroy()
		T.eq(#parent:GetChildren(), 0)
		-- Session.render has no destroyed guard (only Session.invalidate does), so finish()
		-- mounts a fresh tree into parent after the session was destroyed.
		session:finish()
		T.eq(#parent:GetChildren(), 0, "destroyed session should not remount on finish")
	end)
end
