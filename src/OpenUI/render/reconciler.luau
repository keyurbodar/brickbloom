--!strict
-- Turns OpenUI element trees into Roblox instances and keeps them in sync while text streams in.
--
-- Two kinds of virtual node:
--   host    : one Roblox instance. `V.h("Frame", props, children)`.
--   element : an OpenUI ElementNode from the runtime. Its library component renders it to host nodes.
-- Each pass re-renders the whole tree and diffs it against what is mounted: same kind, class and
-- key keeps the instance (so a TextBox keeps focus and typed text); anything else is replaced.

local V = require("./vnode")

export type Host = {
	Instance: any,
	TweenService: any?,
	defer: (fn: () -> ()) -> (),
}

export type Mounted = {
	vnode: V.VNode,
	instance: Instance?, -- host nodes only
	children: { Mounted },
	handlers: { [string]: (...any) -> () }, -- latest event handlers (host)
	connections: { [string]: RBXScriptConnection }, -- one per event name (host)
	-- element nodes
	state: { [string]: any }?,
	child: Mounted?,
}

export type RenderEnv = {
	-- Renders an element node's component to a host vnode. Supplied by the session.
	renderElement: (el: any, state: { [string]: any }, scope: { [string]: any }) -> V.VNode?,
}

local Reconciler = {}
Reconciler.__index = Reconciler

export type Reconciler = typeof(setmetatable(
	{} :: {
		host: Host,
		env: RenderEnv,
		defaults: { [string]: Instance },
	},
	Reconciler
))

function Reconciler.new(host: Host, env: RenderEnv): Reconciler
	return setmetatable({ host = host, env = env, defaults = {} }, Reconciler)
end

-- The value a property has on a fresh instance, to restore when a prop is removed.
function Reconciler.defaultValue(self: Reconciler, class: string, prop: string): any
	local template = self.defaults[class]
	if not template then
		template = self.host.Instance.new(class)
		self.defaults[class] = template
	end
	return (template :: any)[prop]
end

local function keyOf(v: V.VNode, index: number): any
	if v.key ~= nil then
		return v.key
	end
	if v.kind == "element" then
		local id = v.el.componentId or v.el.statementId
		if id then
			return "el:" .. tostring(v.el.typeName) .. ":" .. tostring(id)
		end
	end
	return index
end

local function sameType(a: V.VNode, b: V.VNode): boolean
	if a.kind ~= b.kind then
		return false
	end
	if a.kind == "host" then
		return a.class == b.class
	end
	return a.el.typeName == b.el.typeName
end

--------------------------------------------------------------------------------
-- Host props
--------------------------------------------------------------------------------

local function setProp(self: Reconciler, node: Mounted, name: string, value: any, old: any)
	local inst = node.instance :: any
	if name == "Key" or name == "Ref" or name == "Bind" or name == "Enter" then
		return
	end
	local event = string.match(name, "^@(.+)$")
	if event then
		node.handlers[event] = value
		if value ~= nil and not node.connections[event] then
			node.connections[event] = inst[event]:Connect(function(...)
				local h = node.handlers[event]
				if h then
					h(...)
				end
			end)
		end
		return
	end
	local changed = string.match(name, "^Changed:(.+)$")
	if changed then
		local key = "Changed:" .. changed
		node.handlers[key] = value
		if value ~= nil and not node.connections[key] then
			node.connections[key] = inst:GetPropertyChangedSignal(changed):Connect(function()
				local h = node.handlers[key]
				if h then
					h(inst[changed])
				end
			end)
		end
		return
	end
	if value == nil then
		if old ~= nil then
			inst[name] = self:defaultValue(node.vnode.class :: string, name)
		end
		return
	end
	if value ~= old then
		inst[name] = value
	end
end

local function applyProps(self: Reconciler, node: Mounted, props: { [string]: any }, old: { [string]: any }?)
	-- Name first, so errors name the instance; Parent is never a prop.
	for name, value in props do
		setProp(self, node, name, value, if old then old[name] else nil)
	end
	if old then
		for name, value in old do
			if props[name] == nil then
				setProp(self, node, name, nil, value)
			end
		end
	end
end

-- Enter animation: start from `enter.from`, tween to the vnode's props.
local function playEnter(self: Reconciler, node: Mounted)
	local enter = node.vnode.props and node.vnode.props.Enter
	local tweens = self.host.TweenService
	if not enter or not tweens then
		return
	end
	local inst = node.instance :: any
	local goal = {}
	for k, v in enter.from do
		goal[k] = inst[k]
		inst[k] = v
	end
	local tween = tweens:Create(inst, enter.info, goal)
	tween:Play()
end

--------------------------------------------------------------------------------
-- Mount / update / unmount
--------------------------------------------------------------------------------

local mount: (self: Reconciler, v: V.VNode, parent: Instance, order: number, scope: { [string]: any }) -> Mounted
local update: (
	self: Reconciler,
	node: Mounted,
	v: V.VNode,
	parent: Instance,
	order: number,
	scope: { [string]: any }
) -> Mounted
local unmount: (self: Reconciler, node: Mounted) -> ()

local function reconcileChildren(
	self: Reconciler,
	node: Mounted,
	list: { V.VNode },
	parent: Instance,
	scope: { [string]: any }
)
	local oldByKey: { [any]: Mounted } = {}
	for i, child in node.children do
		oldByKey[keyOf(child.vnode, i)] = child
	end
	local next: { Mounted } = {}
	for i, v in list do
		local k = keyOf(v, i)
		local old = oldByKey[k]
		if old and sameType(old.vnode, v) then
			oldByKey[k] = nil
			next[i] = update(self, old, v, parent, i, scope)
		else
			next[i] = mount(self, v, parent, i, scope)
		end
	end
	for _, leftover in oldByKey do
		unmount(self, leftover)
	end
	node.children = next
end

local function renderElement(
	self: Reconciler,
	node: Mounted,
	parent: Instance,
	order: number,
	scope: { [string]: any }
)
	local v = node.vnode
	-- An element's scope (a Form's formName, a container's contentWidth) applies to the
	-- element itself and everything below it.
	local childScope = if v.scope
		then setmetatable(table.clone(v.scope), { __index = scope }) :: any
		else scope
	local rendered = self.env.renderElement(v.el, node.state :: any, childScope)
	if rendered == nil then
		if node.child then
			unmount(self, node.child)
			node.child = nil
		end
		return
	end
	if
		node.child
		and sameType(node.child.vnode, rendered)
		and keyOf(node.child.vnode, 1) == keyOf(rendered, 1)
	then
		node.child = update(self, node.child, rendered, parent, order, childScope)
	else
		if node.child then
			unmount(self, node.child)
		end
		node.child = mount(self, rendered, parent, order, childScope)
	end
end

function mount(
	self: Reconciler,
	v: V.VNode,
	parent: Instance,
	order: number,
	scope: { [string]: any }
): Mounted
	local node: Mounted = { vnode = v, children = {}, handlers = {}, connections = {} }
	if v.kind == "host" then
		local inst = self.host.Instance.new(v.class)
		node.instance = inst
		if inst:IsA("GuiObject") and (v.props == nil or v.props.LayoutOrder == nil) then
			(inst :: any).LayoutOrder = order
		end
		applyProps(self, node, v.props or {}, nil)
		reconcileChildren(self, node, v.children or {}, inst, scope)
		inst.Parent = parent
		if v.props and v.props.Ref then
			(v.props.Ref :: any)(inst)
		end
		if v.props and v.props.Bind then
			(v.props.Bind :: any)(inst)
		end
		playEnter(self, node)
	else
		node.state = {}
		renderElement(self, node, parent, order, scope)
	end
	return node
end

function update(
	self: Reconciler,
	node: Mounted,
	v: V.VNode,
	parent: Instance,
	order: number,
	scope: { [string]: any }
): Mounted
	local old = node.vnode
	node.vnode = v
	if v.kind == "host" then
		local inst = node.instance :: Instance
		local props = v.props or {}
		if inst:IsA("GuiObject") and props.LayoutOrder == nil then
			(inst :: any).LayoutOrder = order
		end
		applyProps(self, node, props, old.props or {})
		reconcileChildren(self, node, v.children or {}, inst, scope)
		-- Each render builds new closures; Bind hands the live instance to this render's.
		if props.Bind then
			(props.Bind :: any)(inst)
		end
	else
		renderElement(self, node, parent, order, scope)
	end
	return node
end

function unmount(self: Reconciler, node: Mounted)
	for _, c in node.connections do
		c:Disconnect()
	end
	if node.child then
		unmount(self, node.child)
	end
	for _, child in node.children do
		unmount(self, child)
	end
	if node.instance then
		node.instance:Destroy()
	end
end

--------------------------------------------------------------------------------
-- Public
--------------------------------------------------------------------------------

-- Reconcile `v` into `parent`, given what is mounted there now (or nil). Returns the new mount.
function Reconciler.reconcile(
	self: Reconciler,
	current: Mounted?,
	v: V.VNode?,
	parent: Instance,
	scope: { [string]: any }?
): Mounted?
	local s = scope or {}
	if v == nil then
		if current then
			unmount(self, current)
		end
		return nil
	end
	if current and sameType(current.vnode, v) then
		return update(self, current, v, parent, 1, s)
	end
	if current then
		unmount(self, current)
	end
	return mount(self, v, parent, 1, s)
end

function Reconciler.unmount(self: Reconciler, node: Mounted?)
	if node then
		unmount(self, node)
	end
end

return Reconciler
