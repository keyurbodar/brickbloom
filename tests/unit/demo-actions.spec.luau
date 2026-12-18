--!nonstrict
-- The demo must render answers with a library that declares the game's actions.
-- Found live: with the plain OpenUI.library every @Buy(...) parsed as an unknown
-- function, so the shop's Buy buttons did nothing.
local fs = require("@lune/fs")
local rb: any = require("@lune/roblox")

-- The runner restores globals after each spec file.
local env: any = getfenv(0)
for _, name in
	{
		"Color3",
		"Font",
		"Enum",
		"UDim2",
		"UDim",
		"Vector2",
		"Vector3",
		"ColorSequence",
		"ColorSequenceKeypoint",
		"Rect",
		"NumberSequence",
		"NumberSequenceKeypoint",
		"TweenInfo",
	}
do
	if rawget(env, name) == nil then
		rawset(env, name, rb[name])
	end
end

-- Same shape as the other specs' stand-in: globals installed here are shared with later specs.
if rawget(env, "TweenInfo") == nil then
	rawset(env, "TweenInfo", {
		new = function(time, easingStyle, easingDirection, repeatCount, reverses, delayTime)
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
local Engine = require("../support/engine")
local Session = require("../../src/OpenUI/render/session")
local Components = require("../../src/OpenUI/components")
local Themes = require("../../src/OpenUI/themes")
local R = require("../mock/roblox")
local Actions = require("../../examples/blacksmith/shared/Actions")

-- A real answer from the relay for "what swords can I buy under 100 coins?".
local ANSWER = table.concat({
	'root = Panel("Affordable Swords", [intro, shop], "Under 100 coins", "⚔️", "info")',
	'intro = Text("You have 120 coins. One sword fits your budget.", "body", "md", "neutral")',
	'shop = Shop("Swords under 100 coins", [ironSword], 120, "coins")',
	'ironSword = ItemTile("Iron Sword", 50, null, "common", null, "⚔️", @Buy("iron_sword"), false)',
}, "\n")

local function render(library: any): ({ any }, { any })
	local events: { any } = {}
	local errors: { any } = {}
	local parent = R.Instance.new("Folder")
	local immediate = function(fn, ...)
		fn(...)
	end
	local session = Session.new({
		parent = parent,
		library = library,
		theme = Themes.fantasy,
		callbacks = {
			onAction = function(event)
				table.insert(events, event)
			end,
			onError = function(list)
				for _, e in list do
					table.insert(errors, e)
				end
			end,
		},
		sound = { play = function() end },
		host = {
			Instance = R.Instance,
			defer = immediate,
			task = { spawn = immediate, defer = immediate, delay = function() end },
		},
	})
	session:setResponse(ANSWER, false)
	session:finish()
	for _, inst in parent:GetDescendants() do
		if inst:IsA("TextButton") or inst:IsA("ImageButton") then
			inst.Activated:Fire()
		end
	end
	session:destroy()
	return events, errors
end

local function firstOfType(events: { any }, kind: string): any
	for _, e in events do
		if e.type == kind then
			return e
		end
	end
	return nil
end

return function(it)
	it("a library built from the demo's Actions sends Buy with the item id", function()
		local events, errors = render(Components.create({ actions = Actions }))
		T.eq(#errors, 0)
		local buy = firstOfType(events, "Buy")
		T.ok(buy ~= nil, "pressing the tile fires Buy")
		T.eq(buy.params.itemId, "iron_sword")
	end)

	it("the plain library cannot resolve @Buy, which is why the demo must not use it", function()
		local events, errors = render(Components.library)
		T.ok(#errors > 0, "expected an unknown-function error")
		T.eq(errors[1].code, "unknown-function")
		T.eq(firstOfType(events, "Buy"), nil)
	end)

	it("demo scripts render with the action-aware library", function()
		-- Reads source files, which the engine bundle does not carry.
		if Engine.isEngine() then
			return
		end
		for _, path in
			{ "examples/blacksmith/client/Main.client.luau", "examples/blacksmith/server/Main.server.luau" }
		do
			local source = fs.readFile(path)
			T.ok(string.find(source, "Components.create({ actions = Actions })", 1, true) ~= nil, path)
			T.ok(string.find(source, "OpenUI.library", 1, true) == nil, path .. " still uses OpenUI.library")
		end
	end)
end
