--!nonstrict
-- Game action feedback end to end: real Brickbloom components in a Session, a button press,
-- the server's verdict through Session:actionResult, and the reset after the hold.

local fs = require("@lune/fs")
local rb: any = require("@lune/roblox")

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
local Json = require("../../src/OpenUI/lang/json")
local Session = require("../../src/OpenUI/render/session")
local Components = require("../../src/OpenUI/components")
local Themes = require("../../src/OpenUI/themes")
local R = require("../mock/roblox")

local SOURCE = 'root = Panel("Forge", [Button("Buy sword", @Buy("iron_sword")), Button("Ask more")])'

local function find(root: any, predicate: (any) -> boolean): any
	if predicate(root) then
		return root
	end
	for _, child in root:GetChildren() do
		local hit = find(child, predicate)
		if hit ~= nil then
			return hit
		end
	end
	return nil
end

local function buttonWith(root: any, text: string): any
	return find(root, function(inst)
		return inst:IsA("TextButton") and inst.Text == text
	end)
end

local function setup()
	local declarations = Json.decode(fs.readFile("library/games/blacksmith.actions.json"))
	local library = Components.create({ actions = declarations })
	local delayed: { { seconds: number, fn: () -> () } } = {}
	local played: { string } = {}
	local events: { any } = {}
	local parent = R.Instance.new("Folder")
	local session = Session.new({
		parent = parent,
		library = library,
		theme = Themes.clean,
		callbacks = {
			onAction = function(event)
				table.insert(events, event)
			end,
		},
		sound = {
			play = function(_self, kind)
				table.insert(played, kind)
			end,
		},
		host = {
			Instance = R.Instance,
			defer = function(fn)
				fn()
			end,
			task = {
				spawn = function(fn, ...)
					fn(...)
				end,
				defer = function(fn, ...)
					fn(...)
				end,
				delay = function(seconds, fn)
					table.insert(delayed, { seconds = seconds, fn = fn })
				end,
			},
		},
	})
	session:setResponse(SOURCE, false)
	session:finish()
	return session, parent, delayed, played, events
end

local function runLastDelay(delayed: { any }): number
	local entry = table.remove(delayed)
	entry.fn()
	return entry.seconds
end

return function(it)
	it("a pressed game action holds the button, then shows Done and the server's message", function()
		local session, parent, delayed, played, events = setup()
		local buy = buttonWith(parent, "Buy sword")
		T.ok(buy ~= nil, "Buy sword button rendered")
		buy.Activated:Fire()

		T.eq(#events, 1)
		T.eq(events[1].type, "Buy")
		T.eq(played[1], "press")
		local held = buttonWith(parent, "Buy sword")
		T.ok(held ~= nil, "label stays while busy")
		T.eq(held.Active, false, "busy button is not pressable")

		-- A second press while busy does nothing.
		held.Activated:Fire()
		T.eq(#events, 1, "busy button ignores presses")

		session:actionResult({ name = "Buy", ok = true, message = "Bought Iron Sword for 50 coins." })
		T.eq(played[#played], "success")
		local done = buttonWith(parent, "Done")
		T.ok(done ~= nil, "button shows Done")
		local note = find(parent, function(inst)
			return inst.Name == "ActionNoteText"
		end)
		T.ok(note ~= nil, "panel shows the full message")
		T.eq(note.Text, "Bought Iron Sword for 50 coins.")

		T.eq(runLastDelay(delayed), 1.6)
		T.ok(buttonWith(parent, "Buy sword") ~= nil, "label returns after the hold")
		T.eq(
			find(parent, function(inst)
				return inst.Name == "ActionNote"
			end),
			nil,
			"note clears after the hold"
		)
		session:destroy()
	end)

	it("a failed action shows Failed, keeps the reason longer, and plays the failure cue", function()
		local session, parent, delayed, played = setup()
		buttonWith(parent, "Buy sword").Activated:Fire()
		session:actionResult({ name = "Buy", ok = false, message = "Not enough coins." })
		T.eq(played[#played], "failure")
		T.ok(buttonWith(parent, "Failed") ~= nil, "button shows Failed")
		local note = find(parent, function(inst)
			return inst.Name == "ActionNoteText"
		end)
		T.eq(note.Text, "Not enough coins.")
		T.eq(runLastDelay(delayed), 2.6)
		T.ok(buttonWith(parent, "Buy sword") ~= nil)
		session:destroy()
	end)

	it("a busy button resets quietly if the server never answers", function()
		local session, parent, delayed = setup()
		buttonWith(parent, "Buy sword").Activated:Fire()
		T.eq(runLastDelay(delayed), 6)
		local buy = buttonWith(parent, "Buy sword")
		T.ok(buy ~= nil and buy.Active == true, "button is pressable again")
		session:destroy()
	end)

	it("follow-up questions never mark a button busy", function()
		local session, parent, delayed, _, events = setup()
		buttonWith(parent, "Ask more").Activated:Fire()
		T.eq(events[1].type, "continue_conversation")
		T.eq(#delayed, 0)
		T.eq(buttonWith(parent, "Ask more").Active, true)
		session:destroy()
	end)
end
