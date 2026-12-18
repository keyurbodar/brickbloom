--!strict
-- Virtual nodes that library components return.
--
--   V.h("TextButton", { Text = "Buy", ["@Activated"] = onBuy, Key = "buy" }, { V.h("UICorner", {...}) })
--
-- Props are Roblox properties, plus:
--   Key = any          keeps identity among siblings (default: position)
--   ["@Event"] = fn    connects inst.Event (the handler can change between renders)
--   ["Changed:Prop"]   fn(newValue) on GetPropertyChangedSignal("Prop")
--   Ref = fn(inst)     called once after mount
--   Bind = fn(inst)    called after mount and after every update, so this render's
--                      closures see the live instance (use it to capture references)
--   Enter = { from = { Prop = startValue }, info = TweenInfo }   tweens from `from` to the props on mount
-- Children may contain nil, false and nested arrays; they are flattened.

export type VNode = {
	kind: "host" | "element",
	class: string?, -- host
	props: { [string]: any }?, -- host
	children: { VNode }?, -- host
	key: any,
	el: any, -- element: an evaluated OpenUI ElementNode
	scope: { [string]: any }?, -- element: values its descendants inherit (form name, ...)
}

local V = {}

local function flattenInto(out: { VNode }, list: any)
	if type(list) ~= "table" then
		return
	end
	if list.kind ~= nil then
		table.insert(out, list)
		return
	end
	for i = 1, #list do
		local item = list[i]
		if item then
			flattenInto(out, item)
		end
	end
	-- Arrays may have holes where a child was nil: walk to the highest index.
	local n = 0
	for k in list do
		if type(k) == "number" and k > n then
			n = k
		end
	end
	for i = #list + 1, n do
		local item = list[i]
		if item then
			flattenInto(out, item)
		end
	end
end

function V.flatten(children: any): { VNode }
	local out = {}
	flattenInto(out, children)
	return out
end

function V.h(class: string, props: { [string]: any }?, children: any?): VNode
	return {
		kind = "host",
		class = class,
		props = props or {},
		children = V.flatten(children),
		key = props and props.Key,
	}
end

-- An OpenUI element to render through its library component.
function V.element(el: any, scope: { [string]: any }?, key: any?): VNode
	return { kind = "element", el = el, scope = scope, key = key }
end

return V
