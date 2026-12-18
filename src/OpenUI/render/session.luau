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
	-- Optional Sound player (render/sound.luau): press, success and failure cues for actions.
	sound: any?,
}

export type ActionState = {
	name: string,
	status: "busy" | "ok" | "failed",
	message: string?,
	token: number,
}

-- How long a pressed button waits for the server before it quietly resets, and how long
-- it shows the outcome. Failures stay a little longer so the reason can be read.
local ACTION_TIMEOUT = 6
local ACTION_OK_HOLD = 1.6
local ACTION_FAILED_HOLD = 2.6

local BUILTIN_ACTIONS = { continue_conversation = true, open_url = true }

local Session = {}
Session.__index = Session

local function resolveClock(host: any): () -> number
	local value = if type(host) == "table" then host.clock else nil
	if type(value) == "function" then
		return value
	end
	return os.clock
end

local function resolveTask(host: any): any
	local value = if type(host) == "table" then host.task else nil
	if type(value) == "table" then
		return value
	end
	return Task
end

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
	-- Game actions in flight, by the label of the button that fired them.
	self.actionStates = {} :: { [string]: ActionState }

	local hostTask = if type(self.host) == "table" then (self.host :: any).task else nil
	self.runtime = Runtime.createRendererRuntime({
		library = options.library,
		task = if type(hostTask) == "table" then hostTask else nil,
		initialState = function()
			return options.initialState
		end,
		toolProvider = function()
			return options.toolProvider
		end,
		callbacks = function()
			return self:_callbacks()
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
		resolveTask(self.host).delay(SLOW_RENDER_DELAY, run)
	else
		self.host.defer(run)
	end
end

function Session.render(self: any)
	if self.destroyed then
		return
	end
	local clock = resolveClock(self.host)
	local started = clock()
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
	self.lastRenderCost = clock() - started
end

function Session._playSound(self: any, kind: string)
	local sound = self.options.sound
	if sound ~= nil and type(sound.play) == "function" then
		pcall(sound.play, sound, kind)
	end
end

-- Callbacks seen by the runtime: game actions (anything but the built-in follow-up and
-- link actions) mark the pressed button busy until the server answers.
function Session._callbacks(self: any): Callbacks
	local base: Callbacks = self.options.callbacks or {}
	local onAction = base.onAction
	return {
		onStateUpdate = base.onStateUpdate,
		onError = base.onError,
		onAction = function(event: any)
			local label = self._pressedLabel
			local kind = if type(event) == "table" then event.type else nil
			if label ~= nil and type(kind) == "string" and not BUILTIN_ACTIONS[kind] then
				self:_setActionState(label, { name = kind, status = "busy" }, ACTION_TIMEOUT)
			end
			if onAction ~= nil then
				onAction(event)
			end
		end,
	}
end

function Session._setActionState(self: any, label: string, state: any?, hold: number?)
	self._actionToken = (self._actionToken or 0) + 1
	local token = self._actionToken
	if state ~= nil then
		state.token = token
	end
	self.actionStates[label] = state
	if state ~= nil and hold ~= nil then
		resolveTask(self.host).delay(hold, function()
			local current = self.actionStates[label]
			if not self.destroyed and current ~= nil and current.token == token then
				self.actionStates[label] = nil
				self:invalidate()
			end
		end)
	end
	self:invalidate()
end

-- The server's verdict for a game action ({ name, ok, message? }, see transport/Server.luau).
-- It lands on the newest busy button that fired an action with that name.
function Session.actionResult(self: any, result: any)
	if self.destroyed or type(result) ~= "table" then
		return
	end
	local label: string? = nil
	local newest = -1
	for candidate, state in self.actionStates do
		if state.status == "busy" and state.name == result.name and state.token > newest then
			label, newest = candidate, state.token
		end
	end
	local ok = result.ok == true
	self:_playSound(if ok then "success" else "failure")
	if label == nil then
		return
	end
	local message = if type(result.message) == "string" and result.message ~= "" then result.message else nil
	self:_setActionState(
		label,
		{ name = result.name, status = if ok then "ok" else "failed", message = message },
		if ok then ACTION_OK_HOLD else ACTION_FAILED_HOLD
	)
end

function Session.destroy(self: any)
	if self.destroyed then
		return
	end
	self.destroyed = true
	if self.unsubscribe then
		(self.unsubscribe :: any)()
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
	-- `inForm` names the form whose values go with the action; it defaults to the form this
	-- element sits in. A Form's own submit button passes its name.
	function ctx.trigger(label: string, action: any?, inForm: string?)
		local actionForm = if inForm ~= nil then inForm else formName
		local current = session.actionStates[label]
		if current ~= nil and current.status == "busy" then
			return
		end
		session:_playSound("press")
		resolveTask(session.host).spawn(function()
			session._pressedLabel = label
			local ok, err = pcall(view.triggerAction, label, actionForm, action)
			session._pressedLabel = nil
			if not ok then
				error(err, 0)
			end
		end)
	end

	-- The in-flight game action for a button label: nil, or { status = "busy" | "ok" | "failed", message? }.
	function ctx.actionState(label: string): ActionState?
		return session.actionStates[label]
	end

	-- The newest finished game action that came back with a message, for the root to show
	-- in full (buttons only have room for "Done" / "Failed").
	function ctx.actionNote(): ActionState?
		local newest: ActionState? = nil
		for _, state in session.actionStates do
			if
				state.status ~= "busy"
				and state.message ~= nil
				and (newest == nil or state.token > newest.token)
			then
				newest = state
			end
		end
		return newest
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
