--!strict
-- One answer on screen: feeds streamed text to the lang runtime and keeps Roblox instances in sync.
--
--   local session = Session.new({ parent = frame, library = Library, theme = Themes.default })
--   session:append(chunk)      -- as text arrives
--   session:finish()           -- stream ended
--   session:destroy()
--
-- Components receive (props, ctx); see `docs/COMPONENTS.md` for the ctx contract.

local Js = require("../lang/js")
local Task = require("../lang/task")
local Runtime = require("../lang/runtime/renderer/runtime")
local StateField = require("../lang/runtime/state-field")
local Reconciler = require("./reconciler")
local V = require("./vnode")

export type Callbacks = {
	onAction: ((event: any) -> ())?,
	onStateUpdate: ((state: any) -> ())?,
	onError: ((errors: { any }) -> ())?,
}

export type Options = {
	parent: Instance,
	library: any,
	theme: any,
	callbacks: Callbacks?,
	toolProvider: any?,
	initialState: { [string]: any }?,
	platform: { [string]: any }?,
	assets: any?,
	host: Reconciler.Host?,
}

local Session = {}
Session.__index = Session

local function defaultHost(): Reconciler.Host
	local host: any = {
		Instance = Instance,
		defer = function(fn)
			Task.defer(fn)
		end,
	}
	setmetatable(host, {
		__index = function(self: any, key: string): any
			if key == "TweenService" then
				local gameGlobal = (getfenv() :: any).game
				local service = if gameGlobal ~= nil then gameGlobal:GetService("TweenService") else nil
				rawset(self, key, service)
				return service
			end
			return nil
		end,
	})
	local result: any = host
	return result
end

function Session.new(options: Options)
	local self = setmetatable({}, Session) :: any
	self.options = options
	self.text = ""
	self.streaming = true
	self.destroyed = false
	self.scheduled = false
	self.mounted = nil :: Reconciler.Mounted?
	self.host = options.host or defaultHost()
	self.platform = options.platform or {}

	self.runtime = Runtime.createRendererRuntime({
		library = options.library,
		initialState = function()
			return options.initialState
		end,
		toolProvider = function()
			return options.toolProvider
		end,
		callbacks = function()
			return options.callbacks or {}
		end,
	})

	self.reconciler = Reconciler.new(self.host, {
		renderElement = function(el, state, scope)
			return self:_renderElement(el, state, scope)
		end,
	})

	self.unsubscribe = self.runtime.subscribe(function()
		self:invalidate()
	end)
	self.runtime.mount()
	return self
end

-- Text so far. Streaming answers call this with the growing text or use :append.
function Session.setResponse(self: any, text: string, isStreaming: boolean)
	self.text = text
	self.streaming = isStreaming
	self:invalidate()
end

function Session.append(self: any, chunk: string)
	self.text ..= chunk
	self:invalidate()
end

function Session.finish(self: any)
	self.streaming = false
	self:render()
end

-- A render that costs more than this (seconds) is "slow": the next streamed render waits
-- SLOW_RENDER_DELAY instead of the next frame, so huge answers cannot eat every frame.
local RENDER_BUDGET = 0.004
local SLOW_RENDER_DELAY = 0.1

-- Re-render at most once per frame (or once per SLOW_RENDER_DELAY after a slow render).
function Session.invalidate(self: any)
	if self.scheduled or self.destroyed then
		return
	end
	self.scheduled = true
	local function run()
		self.scheduled = false
		if not self.destroyed then
			self:render()
		end
	end
	if self.streaming and (self.lastRenderCost or 0) > RENDER_BUDGET then
		Task.delay(SLOW_RENDER_DELAY, run)
	else
		self.host.defer(run)
	end
end

function Session.render(self: any)
	if self.destroyed then
		return
	end
	local started = os.clock()
	local out = self.runtime.render(self.text, self.streaming)
	self.view = out.view
	self.tree = out.tree
	-- References the answer has named but not defined yet (forward refs while streaming).
	local parsed = self.runtime.getParseResult()
	local meta = if type(parsed) == "table" and not Js.isNull(parsed) then parsed.meta else nil
	local unresolved = if type(meta) == "table" then meta.unresolved else nil
	self.pending = if self.streaming and type(unresolved) == "table" then #unresolved else 0
	local root = out.tree.root
	local v = if root ~= nil and not Js.isNull(root) then V.element(root) else nil
	self.mounted = self.reconciler:reconcile(self.mounted, v, self.options.parent, {})
	self.runtime.commit()
	self.lastRenderCost = os.clock() - started
end

function Session.destroy(self: any)
	self.destroyed = true
	if self.unsubscribe then
		self.unsubscribe()
	end
	self.runtime.unmount()
	self.reconciler:unmount(self.mounted)
	self.mounted = nil
end

--------------------------------------------------------------------------------
-- Component context
--------------------------------------------------------------------------------

function Session._renderElement(
	self: any,
	el: any,
	state: { [string]: any },
	scope: { [string]: any }
): V.VNode?
	local def = self.options.library.components[el.typeName]
	if not def or type(def.component) ~= "function" then
		return nil
	end
	local view = self.view
	local session = self
	local formName = scope.formName

	local ctx = {
		theme = self.options.theme,
		platform = self.platform,
		-- The game's asset catalog (src/OpenUI/assets.luau): item names → images, models, prices.
		assets = self.options.assets,
		el = el,
		typeName = el.typeName,
		statementId = el.statementId,
		isStreaming = view.isStreaming,
		-- How many named pieces have not streamed in yet (0 once the answer is complete).
		-- The root uses it to show placeholders for content on its way.
		pending = self.pending or 0,
		formName = formName,
		scope = scope,
	}

	-- Render a prop that holds an element (or anything else: nil for non-elements).
	-- `childScope` adds values descendants inherit, e.g. { formName = "signup" }.
	function ctx.render(child: any, childScope: { [string]: any }?): V.VNode?
		if type(child) == "table" and child.type == "element" then
			return V.element(child, childScope)
		end
		return nil
	end

	-- Render every element in a list prop, skipping non-elements.
	function ctx.renderList(list: any, childScope: { [string]: any }?): { V.VNode }
		local out = {}
		if Js.isArray(list) then
			for _, child in list do
				local v = ctx.render(child, childScope)
				if v then
					table.insert(out, v)
				end
			end
		else
			local v = ctx.render(list, childScope)
			if v then
				table.insert(out, v)
			end
		end
		return out
	end

	-- Local UI state for this element (open/closed, hover, page). Setting it re-renders.
	function ctx.state(name: string, initial: any): (any, (any) -> ())
		if state[name] == nil then
			state[name] = if initial == nil then Js.null else initial
		end
		local value = state[name]
		return (if value == Js.null then nil else value),
			function(nextValue: any)
				state[name] = if nextValue == nil then Js.null else nextValue
				session:invalidate()
			end
	end

	-- A bindable input value: `$state` binding, form field, or plain value. Returns a StateField
	-- { name, value, setValue(v), isReactive }.
	function ctx.field(name: string, binding: any)
		return StateField.resolveStateField(
			name,
			binding,
			view.store,
			view.evaluationContext,
			function(fieldName)
				return view.getFieldValue(formName, fieldName)
			end,
			function(fieldName, value)
				view.setFieldValue(formName, el.typeName, fieldName, value)
			end
		)
	end

	-- Fire an action, as a click would. `label` is what the user "said" (the button text).
	function ctx.trigger(label: string, action: any?)
		Task.spawn(view.triggerAction, label, formName, action)
	end

	local ok, result = pcall(def.component, el.props, ctx)
	if not ok then
		-- The reporter reads { component, error }. Players see nothing in this slot; siblings
		-- still render and the error goes to onError for the developer.
		self.runtime.setRenderError(state, { component = el.typeName, error = Js.errorMessage(result) })
		return nil
	end
	self.runtime.setRenderError(state, nil)
	return result
end

return Session
