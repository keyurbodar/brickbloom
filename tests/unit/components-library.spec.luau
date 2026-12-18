--!nonstrict
-- Brickbloom library assembly: spec parity, game actions, overrides and the custom action path.

local fs = require("@lune/fs")
local rb: any = require("@lune/roblox")

-- Install Roblox datatypes before loading the component modules (themes use them at load time).
local env: any = getfenv(0)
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
install("Vector3", rb.Vector3)
install("ColorSequence", rb.ColorSequence)
install("ColorSequenceKeypoint", rb.ColorSequenceKeypoint)
install("Rect", rb.Rect)
install("NumberSequence", rb.NumberSequence)
install("NumberSequenceKeypoint", rb.NumberSequenceKeypoint)
install("TweenInfo", rb.TweenInfo)
if rawget(env, "TweenInfo") == nil then
	rawset(env, "TweenInfo", {
		new = function(
			time: number?,
			easingStyle: any?,
			easingDirection: any?,
			repeatCount: number?,
			reverses: boolean?,
			delayTime: number?
		): any
			return {
				Time = time or 0,
				EasingStyle = easingStyle,
				EasingDirection = easingDirection,
				RepeatCount = repeatCount or 0,
				Reverses = reverses or false,
				DelayTime = delayTime or 0,
			}
		end,
	})
end

local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local RendererRuntime = require("../../src/OpenUI/lang/runtime/renderer/runtime")
local Components = require("../../src/OpenUI/components")
local TextModule = require("../../src/OpenUI/components/Text")
local Themes = require("../../src/OpenUI/themes")

local function firstDiff(actual: any, expected: any, path: string): string?
	if Js.deepEqual(actual, expected) then
		return nil
	end
	if Js.isNullish(actual) or Js.isNullish(expected) then
		return string.format(
			"%s: expected %s, got %s",
			path,
			T.show(if expected == nil then Js.null else expected),
			T.show(if actual == nil then Js.null else actual)
		)
	end
	if type(actual) ~= type(expected) then
		return string.format("%s: expected type %s, got type %s", path, type(expected), type(actual))
	end
	if type(actual) ~= "table" then
		return string.format("%s: expected %s, got %s", path, T.show(expected), T.show(actual))
	end
	local actualIsArray = Js.isArray(actual)
	local expectedIsArray = Js.isArray(expected)
	if actualIsArray ~= expectedIsArray then
		return string.format(
			"%s: expected %s, got %s",
			path,
			if expectedIsArray then "array" else "object",
			if actualIsArray then "array" else "object"
		)
	end
	if actualIsArray then
		local count = math.max(#actual, #expected)
		for i = 1, count do
			local indexPath = string.format("%s[%d]", path, i - 1)
			if actual[i] == nil then
				return string.format("%s: missing (expected %s)", indexPath, T.show(expected[i]))
			elseif expected[i] == nil then
				return string.format("%s: unexpected %s", indexPath, T.show(actual[i]))
			end
			local diff = firstDiff(actual[i], expected[i], indexPath)
			if diff ~= nil then
				return diff
			end
		end
		return path .. ": arrays differ"
	end
	for _, key in Js.keys(expected) do
		if actual[key] == nil then
			return string.format("%s.%s: missing (expected %s)", path, key, T.show(expected[key]))
		end
		local diff = firstDiff(actual[key], expected[key], path .. "." .. key)
		if diff ~= nil then
			return diff
		end
	end
	for _, key in Js.keys(actual) do
		if expected[key] == nil then
			return string.format("%s.%s: unexpected %s", path, key, T.show(actual[key]))
		end
	end
	return path .. ": values differ"
end

local function assertDeepEqual(actual: any, expected: any, label: string)
	if not Js.deepEqual(actual, expected) then
		error(label .. ": " .. tostring(firstDiff(actual, expected, label)), 2)
	end
end

local function readJson(path: string): any
	return Json.decode(fs.readFile(path))
end

local function findElement(node: any, typeName: string): any
	if type(node) ~= "table" or node == Js.null then
		return nil
	end
	if node.type == "element" then
		if node.typeName == typeName then
			return node
		end
		for _, entry in Js.entries(node.props or {}) do
			local found = findElement(entry[2], typeName)
			if found ~= nil then
				return found
			end
		end
		return nil
	end
	if Js.isArray(node) then
		for _, item in node do
			local found = findElement(item, typeName)
			if found ~= nil then
				return found
			end
		end
	end
	return nil
end

return function(it)
	it("assembles all 38 components with root Panel", function()
		T.eq(Components.library.root, "Panel")
		T.eq(#Js.keys(Components.library.components), 38)
	end)

	it("default library matches library/brickbloom.spec.json", function()
		local spec = readJson("library/brickbloom.spec.json")
		local generated = Components.library:toSpec()
		assertDeepEqual(generated.root, spec.root, "root")
		assertDeepEqual(generated.componentGroups, spec.componentGroups, "componentGroups")
		assertDeepEqual(generated.components, spec.components, "components")
		assertDeepEqual(generated.actions, spec.actions, "actions")
		assertDeepEqual(generated.schema, spec.schema, "schema")
		assertDeepEqual(generated.id, spec.id, "id")
	end)

	it("merges blacksmith game actions into the spec like game-actions.mjs", function()
		local declarations = readJson("library/games/blacksmith.actions.json")
		local expected = readJson("tests/fixtures/brickbloom-blacksmith.spec.json")
		local library = Components.create({ actions = declarations })
		local generated = library:toSpec()
		assertDeepEqual(generated.root, expected.root, "blacksmith.root")
		assertDeepEqual(generated.componentGroups, expected.componentGroups, "blacksmith.componentGroups")
		assertDeepEqual(generated.components, expected.components, "blacksmith.components")
		assertDeepEqual(generated.actions, expected.actions, "blacksmith.actions")
		assertDeepEqual(generated.schema, expected.schema, "blacksmith.schema")
	end)

	it("parses and routes @Buy to the host callback with named params", function()
		local declarations = readJson("library/games/blacksmith.actions.json")
		local library = Components.create({ actions = declarations })
		local events: { any } = {}
		local runtime = RendererRuntime.createRendererRuntime({
			library = library,
			callbacks = function(): any
				return {
					onAction = function(event: any)
						table.insert(events, event)
					end,
				}
			end,
		})

		local source = 'root = Panel("Shop", [Button("Buy", @Buy("iron_sword", 2))])'
		local out = runtime.render(source, false)
		runtime.mount()
		out = runtime.render(source, false)

		local root = out.tree.root
		T.ok(root ~= nil and root ~= Js.null, "root rendered")
		local button = findElement(root, "Button")
		T.ok(button ~= nil, "Button rendered")
		T.eq(button.props.label, "Buy")
		T.ok(button.props.action ~= nil and button.props.action ~= Js.null, "Button action parsed")
		local step = button.props.action.steps[1]
		T.eq(step.type, "custom_action")
		T.eq(step.name, "Buy")
		T.eq(step.params, { itemId = "iron_sword", quantity = 2 })

		out.view.triggerAction(button.props.label, nil, button.props.action)
		T.eq(#events, 1, "one host action event")
		T.eq(events[1].type, "Buy")
		T.eq(events[1].params, { itemId = "iron_sword", quantity = 2 })
		T.eq(events[1].humanFriendlyMessage, "")
		T.eq(events[1].formState, {})
		runtime.unmount()
	end)

	it("override wraps the default render and keeps props and schema", function()
		local sawDefault = false
		local library = Components.create({
			overrides = {
				Text = function(props: any, ctx: any, default: any)
					T.eq(type(default), "function")
					T.ok(default == TextModule.component, "override receives module default render")
					T.eq(props.text, "Hello")
					sawDefault = true
					local inner = default(props, ctx)
					T.eq(inner.kind, "host")
					T.eq(inner.class, "TextLabel")
					return { kind = "custom", inner = inner, ctx = ctx }
				end,
			},
		})
		local node = library.components.Text.component({ text = "Hello" }, { theme = Themes.clean })
		T.ok(sawDefault)
		T.eq(node.kind, "custom")
		T.eq(node.inner.class, "TextLabel")
		T.eq(node.ctx.theme, Themes.clean)
		assertDeepEqual(
			library:toSpec().components,
			Components.library:toSpec().components,
			"override.components"
		)
		assertDeepEqual(library.toJSONSchema(), Components.library:toJSONSchema(), "override.schema")
	end)

	it("unknown override names fail clearly", function()
		local ok, err = pcall(function()
			Components.create({ overrides = { NotAComponent = function() end } })
		end)
		T.ok(not ok, "unknown override rejected")
		local message = tostring(err)
		T.ok(
			string.find(message, "unknown component override", 1, true) ~= nil,
			"message names unknown override: " .. message
		)
		T.ok(string.find(message, "NotAComponent", 1, true) ~= nil, "message names the component")
	end)
end
