local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Store = require("../../src/OpenUI/lang/runtime/store")
local RendersSame = require("../../src/OpenUI/lang/runtime/renders-same")

local function element(typeName: string, props: any, extra: any?): any
	local el: any = {
		type = "element",
		typeName = typeName,
		props = props,
		partial = false,
	}
	if extra then
		for k, v in extra do
			el[k] = v
		end
	end
	return el
end

return function(it)
	it("store get, set, subscribe and notify", function()
		local store = Store.createStore()
		local calls = 0
		local unsub = store.subscribe(function()
			calls += 1
		end)
		store.set("$count", 1)
		store.set("$count", 1)
		T.eq(store.get("$count"), 1)
		T.eq(calls, 1)
		T.eq(store.getSnapshot()["$count"], 1)
		store.set("$count", 2)
		T.eq(calls, 2)
		unsub()
		store.set("$count", 3)
		T.eq(calls, 2)
		T.eq(store.get("$count"), 3)
	end)

	it("store subscribe dedupes and notifies a snapshot of listeners", function()
		local store = Store.createStore()
		local calls = 0
		local listener = function()
			calls += 1
		end
		local unsub1 = store.subscribe(listener)
		local unsub2 = store.subscribe(listener)
		store.set("$x", 1)
		T.eq(calls, 1)
		unsub1()
		store.set("$x", 2)
		T.eq(calls, 1)
		unsub2()
		store.set("$x", 3)
		T.eq(calls, 1)
	end)

	it("store shallow-compares plain objects", function()
		local store = Store.createStore()
		local calls = 0
		store.subscribe(function()
			calls += 1
		end)
		store.set("form", { f = 1 })
		T.eq(calls, 1)
		store.set("form", { f = 1 })
		T.eq(calls, 1)
		store.set("form", { f = 2 })
		T.eq(calls, 2)
		store.set("arr", Js.array({ 1, 2 }))
		store.set("arr", Js.array({ 1, 2 }))
		T.eq(calls, 4)
	end)

	it("store initializes defaults and keeps user edits", function()
		local store = Store.createStore()
		local notifications = 0
		store.subscribe(function()
			notifications += 1
		end)
		store.initialize({ ["$title"] = "Quarterly rev", ["$count"] = 0 }, {})
		T.eq(notifications, 1)
		T.eq(store.get("$title"), "Quarterly rev")
		T.eq(store.getSnapshot()["$title"], "Quarterly rev")
		store.set("$title", "user edit")
		T.eq(notifications, 2)
		store.initialize({ ["$title"] = "Quarterly revenue", ["$count"] = 0 }, {})
		T.eq(store.get("$title"), "user edit")
		T.eq(notifications, 2)
	end)

	it("a value restored with pristine: true (@Reset) can still be replaced", function()
		local store = Store.createStore()
		store.initialize({ ["$title"] = "Quarterly rev" }, {})
		store.set("$title", "user edit")
		store.set("$title", "Quarterly rev", { pristine = true })
		store.initialize({ ["$title"] = "Quarterly revenue" }, {})
		T.eq(store.get("$title"), "Quarterly revenue")
	end)

	it("store persisted values win and are not pristine", function()
		local store = Store.createStore()
		store.initialize({ ["$count"] = 0, ["$other"] = "d" }, { ["$count"] = 7 })
		T.eq(store.get("$count"), 7)
		T.eq(store.get("$other"), "d")
		-- Persisted keys are no longer pristine, so defaults leave them alone.
		store.initialize({ ["$count"] = 1 }, {})
		T.eq(store.get("$count"), 7)
		-- A second persisted value replaces it without warning.
		store.initialize({}, { ["$count"] = 8 })
		T.eq(store.get("$count"), 8)
	end)

	it("store never deletes keys when declarations disappear", function()
		local store = Store.createStore()
		store.initialize({ ["$a"] = 1, ["$b"] = 2 }, {})
		store.initialize({ ["$a"] = 1 }, {})
		T.eq(store.get("$b"), 2)
		T.eq(table.concat(Js.keys(store.getSnapshot()), ","), "$a,$b")
	end)

	it("store notifies once for a batch initialize and skips unchanged", function()
		local store = Store.createStore()
		local calls = 0
		store.subscribe(function()
			calls += 1
		end)
		store.initialize({ ["$a"] = 1, ["$b"] = 2 }, {})
		T.eq(calls, 1)
		store.initialize({ ["$a"] = 1, ["$b"] = 2 }, {})
		T.eq(calls, 1)
		store.initialize({ ["$a"] = 3 }, {})
		T.eq(calls, 2)
		T.eq(store.get("$a"), 3)
	end)

	it("store dispose clears state, listeners and snapshot", function()
		local store = Store.createStore()
		local calls = 0
		store.subscribe(function()
			calls += 1
		end)
		store.initialize({ ["$a"] = 1 }, {})
		store.dispose()
		T.eq(store.get("$a"), nil)
		T.eq(#Js.keys(store.getSnapshot()), 0)
		store.set("$a", 2)
		T.eq(calls, 1)
		T.eq(store.getSnapshot()["$a"], 2)
	end)

	it("rendersSame compares primitives and Object.is edge cases", function()
		T.ok(RendersSame.rendersSame(1, 1))
		T.ok(not RendersSame.rendersSame(1, 2))
		T.ok(RendersSame.rendersSame(nil, nil))
		T.ok(RendersSame.rendersSame(Js.null, Js.null))
		T.ok(not RendersSame.rendersSame(nil, Js.null))
		T.ok(RendersSame.rendersSame(0 / 0, 0 / 0))
		T.ok(not RendersSame.rendersSame(0, -0))
		T.ok(not RendersSame.rendersSame(0, ""))
		T.ok(RendersSame.rendersSame({}, {}))
		T.ok(not RendersSame.rendersSame({}, { a = 1 }))
	end)

	it("rendersSame compares arrays and nested values", function()
		T.ok(RendersSame.rendersSame(Js.array({ 1, 2 }), Js.array({ 1, 2 })))
		T.ok(not RendersSame.rendersSame(Js.array({ 1, 2 }), Js.array({ 1 })))
		T.ok(not RendersSame.rendersSame(Js.array({}), Js.object({})))
		T.ok(RendersSame.rendersSame({ a = { b = 1 } }, { a = { b = 1 } }))
		T.ok(not RendersSame.rendersSame({ a = { b = 1 } }, { a = { b = 2 } }))
	end)

	it("rendersSame ignores element partial and compares what a renderer reads", function()
		local a = element("Text", { text = "Hi" }, { statementId = "s", componentId = "s.0", partial = true })
		local b = element(
			"Text",
			{ text = "Hi" },
			{ statementId = "s", componentId = "s.0", partial = false }
		)
		T.ok(RendersSame.rendersSame(a, b))
		T.ok(not RendersSame.rendersSame(a, element("Text", { text = "Bye" }, { statementId = "s" })))
		T.ok(not RendersSame.rendersSame(a, element("Title", { text = "Hi" }, { statementId = "s" })))
		T.ok(
			not RendersSame.rendersSame(
				a,
				element("Text", { text = "Hi" }, { statementId = "other", componentId = "s.0" })
			)
		)
		T.ok(
			not RendersSame.rendersSame(
				a,
				element("Text", { text = "Hi" }, { statementId = "s", componentId = "s.1" })
			)
		)
		-- Nested elements in props are compared recursively.
		local nestedA = element("Col", { child = element("Text", { text = "Hi" }) })
		local nestedB = element("Col", { child = element("Text", { text = "Hi" }) })
		T.ok(RendersSame.rendersSame(nestedA, nestedB))
		nestedB.props.child.props.text = "Bye"
		T.ok(not RendersSame.rendersSame(nestedA, nestedB))
	end)

	it("rendersSame only treats real elements as elements", function()
		local real = element("Text", { text = "Hi" })
		local fake = { type = "element", typeName = "Text", props = { text = "Hi" } }
		T.ok(not RendersSame.rendersSame(real, fake))
		T.ok(RendersSame.rendersSame(fake, { props = { text = "Hi" }, type = "element", typeName = "Text" }))
	end)

	it("rendersSame compares object keys in order", function()
		local a = Js.ordered({ a = 1, b = 2 }, { "a", "b" })
		local b = Js.ordered({ b = 2, a = 1 }, { "b", "a" })
		T.ok(not RendersSame.rendersSame(a, b))
		T.ok(RendersSame.rendersSame(a, Js.ordered({ a = 1, b = 2 }, { "a", "b" })))
	end)

	it("rendersSame compares class instances by identity and stops on cycles", function()
		local mt = { __name = "custom" }
		local c1 = setmetatable({ a = 1 }, mt)
		local c2 = setmetatable({ a = 1 }, mt)
		T.ok(RendersSame.rendersSame(c1, c1))
		T.ok(not RendersSame.rendersSame(c1, c2))
		local cyclicA: any = {}
		local cyclicB: any = {}
		cyclicA.self = cyclicA
		cyclicB.self = cyclicB
		T.ok(not RendersSame.rendersSame(cyclicA, cyclicB))
	end)
end
