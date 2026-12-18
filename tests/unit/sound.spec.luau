--!nonstrict
-- Sound unit tests: built-in ids, theme overrides, throttling, volume, pitch and cleanup.

local T = require("../t")
local R = require("../mock/roblox")

local Sound = require("../../src/OpenUI/render/sound")

local KINDS = { "press", "success", "failure", "open", "close" }
local MULTIPLIERS = {
	press = 0.3,
	success = 0.45,
	failure = 0.4,
	open = 0.18,
	close = 0.12,
}
local DEFAULTS = {
	press = "rbxasset://sounds/button.wav",
	success = "rbxasset://sounds/electronicpingshort.wav",
	failure = "rbxasset://sounds/electronicpingshort.wav",
	open = "rbxasset://sounds/swoosh.wav",
	close = "rbxasset://sounds/swoosh.wav",
}

local function approx(actual: number, expected: number, label: string?)
	if math.abs(actual - expected) > 1e-5 then
		error(
			string.format("%sexpected %.6f, got %.6f", if label then label .. ": " else "", expected, actual),
			2
		)
	end
end

local function clearGroups()
	for _, child in R.SoundService:GetChildren() do
		if child.Name == "OpenUISounds" then
			child:Destroy()
		end
	end
end

local function makeHost(state: any)
	return {
		SoundService = R.SoundService,
		Instance = R.Instance,
		clock = function()
			return state.now
		end,
		random = function()
			return state.random
		end,
	}
end

local function findGroup(): any
	return R.SoundService:FindFirstChild("OpenUISounds")
end

local function findSound(group: any, kind: string): any
	return group:FindFirstChild("OpenUISound_" .. kind)
end

local function countPlays(sound: any): () -> number
	local count = 0
	sound.Played:Connect(function()
		count += 1
	end)
	return function(): number
		return count
	end
end

return function(it)
	it("pre-creates one reused Sound per kind in an OpenUISounds SoundGroup", function()
		clearGroups()
		local state = { now = 0, random = 0.5 }
		local player = Sound.new({
			host = makeHost(state),
			volume = 0.5,
		})
		local group = findGroup()
		T.ok(group ~= nil, "OpenUISounds group exists")
		T.eq(group.ClassName, "SoundGroup")
		T.eq(group.Parent, R.SoundService)
		approx(group.Volume, 1, "group volume")

		local children = group:GetChildren()
		T.eq(#children, 5, "one Sound per kind")
		local plays = {}
		for _, kind in KINDS do
			local sound = findSound(group, kind)
			T.ok(sound ~= nil, "sound for " .. kind)
			T.eq(sound.ClassName, "Sound")
			T.eq(sound.Parent, group)
			T.eq(sound.SoundId, DEFAULTS[kind], "default id " .. kind)
			T.eq(sound.Looped, false)
			T.eq(sound.PlaybackSpeed, 1)
			approx(sound.Volume, MULTIPLIERS[kind] * 0.5, "initial volume " .. kind)
			T.eq((sound :: any).SoundGroup, group)
			plays[kind] = countPlays(sound)
		end

		local press = findSound(group, "press")
		local pressPlays = plays.press
		T.eq(player:play("press"), true)
		T.eq(pressPlays(), 1, "first press plays")
		T.eq(#group:GetChildren(), 5, "playing does not add instances")
		T.eq(findSound(group, "press"), press, "same press instance is reused")

		state.now = 0.03
		T.eq(player:play("press"), false, "press throttled inside 60ms")
		T.eq(pressPlays(), 1, "throttled press stays silent")

		state.now = 0.06
		T.eq(player:play("press"), true, "press plays again after 60ms")
		T.eq(pressPlays(), 2, "reused instance plays again")
		T.eq(findSound(group, "press"), press, "still the same instance")
		T.eq(#group:GetChildren(), 5)

		T.eq(player:play("success"), true, "other kinds are not blocked")
		T.eq(plays.success(), 1)
		T.eq(player:play("failure"), true)
		T.eq(player:play("open"), true)
		T.eq(player:play("close"), true)
		T.eq(plays.failure(), 1)
		T.eq(plays.open(), 1)
		T.eq(plays.close(), 1)

		T.eq(player:play("bogus"), false, "unknown kind is ignored")
		player:destroy()
	end)

	it("reads ids from theme.sounds and the preset theme.sound shape, then setTheme rebuilds", function()
		clearGroups()
		local state = { now = 0, random = 0.5 }
		local player = Sound.new({
			host = makeHost(state),
			theme = {
				sounds = {
					press = "rbxassetid://101",
					success = "rbxassetid://202",
					failure = "rbxassetid://303",
					open = "rbxassetid://404",
					close = "rbxassetid://505",
				},
			},
		})
		local group = findGroup()
		T.eq(findSound(group, "press").SoundId, "rbxassetid://101")
		T.eq(findSound(group, "success").SoundId, "rbxassetid://202")
		T.eq(findSound(group, "failure").SoundId, "rbxassetid://303")
		T.eq(findSound(group, "open").SoundId, "rbxassetid://404")
		T.eq(findSound(group, "close").SoundId, "rbxassetid://505")

		-- A preset theme uses the singular `sound` table with click/open/success/error.
		player:setTheme({
			sound = {
				click = "rbxassetid://11",
				success = "rbxassetid://22",
				error = "rbxassetid://33",
				open = "rbxassetid://44",
			},
		})
		T.eq(findSound(group, "press").SoundId, "rbxassetid://11", "press aliases click")
		T.eq(findSound(group, "success").SoundId, "rbxassetid://22")
		T.eq(findSound(group, "failure").SoundId, "rbxassetid://33", "failure aliases error")
		T.eq(findSound(group, "open").SoundId, "rbxassetid://44")
		T.eq(findSound(group, "close").SoundId, "rbxassetid://44", "close falls back to open token")

		-- Partial theme: only overrides what it provides, defaults fill the rest.
		player:setTheme({
			sounds = {
				success = "rbxassetid://999",
			},
		})
		T.eq(findSound(group, "success").SoundId, "rbxassetid://999")
		T.eq(findSound(group, "press").SoundId, DEFAULTS.press)
		T.eq(findSound(group, "failure").SoundId, DEFAULTS.failure)
		T.eq(findSound(group, "open").SoundId, DEFAULTS.open)
		T.eq(findSound(group, "close").SoundId, DEFAULTS.close)

		player:setTheme(nil)
		for _, kind in KINDS do
			T.eq(findSound(group, kind).SoundId, DEFAULTS[kind], "nil theme restores default " .. kind)
		end
		player:destroy()
	end)

	it("throttles each kind to one play per 60ms", function()
		clearGroups()
		local state = { now = 1.0, random = 0.5 }
		local player = Sound.new({ host = makeHost(state) })
		local group = findGroup()
		local pressPlays = countPlays(findSound(group, "press"))
		local successPlays = countPlays(findSound(group, "success"))

		T.eq(player:play("press"), true)
		state.now = 1.059
		T.eq(player:play("press"), false, "59ms later is throttled")
		state.now = 1.06
		T.eq(player:play("press"), true, "60ms later is allowed")
		T.eq(pressPlays(), 2)

		state.now = 1.07
		T.eq(player:play("success"), true, "success has its own throttle")
		state.now = 1.1
		T.eq(player:play("press"), false, "press re-throttled at 1.10")
		T.eq(pressPlays(), 2)
		state.now = 1.13
		T.eq(player:play("success"), true)
		T.eq(successPlays(), 2)
		player:destroy()
	end)

	it("plays nothing while disabled", function()
		clearGroups()
		local state = { now = 0, random = 0.5 }
		local player = Sound.new({
			host = makeHost(state),
			enabled = false,
		})
		local group = findGroup()
		local pressPlays = countPlays(findSound(group, "press"))
		T.eq(player:play("press"), false)
		T.eq(pressPlays(), 0, "disabled player is silent")
		state.now = 1
		T.eq(player:play("press"), false)
		T.eq(pressPlays(), 0)

		player:setEnabled(true)
		T.eq(player:play("press"), true)
		T.eq(pressPlays(), 1)

		player:setEnabled(false)
		state.now = 2
		T.eq(player:play("press"), false)
		T.eq(pressPlays(), 1, "re-disabled player is silent")
		player:destroy()
	end)

	it("scales sound volumes by per-kind multipliers and master volume", function()
		clearGroups()
		local state = { now = 0, random = 0.5 }
		local player = Sound.new({
			host = makeHost(state),
			volume = 0.5,
		})
		local group = findGroup()
		for _, kind in KINDS do
			approx(findSound(group, kind).Volume, MULTIPLIERS[kind] * 0.5, "0.5 master " .. kind)
		end

		player:setVolume(0.8)
		for _, kind in KINDS do
			approx(findSound(group, kind).Volume, MULTIPLIERS[kind] * 0.8, "0.8 master " .. kind)
		end

		player:setVolume(1)
		for _, kind in KINDS do
			approx(findSound(group, kind).Volume, MULTIPLIERS[kind], "1.0 master " .. kind)
		end
		approx(group.Volume, 1, "group volume stays at 1")

		player:setVolume(0)
		for _, kind in KINDS do
			approx(findSound(group, kind).Volume, 0, "0 master " .. kind)
		end

		-- Playing does not change the master volume math.
		player:setVolume(0.4)
		state.now = 1
		T.eq(player:play("success"), true)
		approx(findSound(group, "success").Volume, 0.45 * 0.4, "played volume")
		player:destroy()
	end)

	it("varies press pitch within +-3% of its base and gives each default voice its base speed", function()
		clearGroups()
		local state = { now = 0, random = 0 }
		local player = Sound.new({ host = makeHost(state) })
		local group = findGroup()
		local press = findSound(group, "press")
		local success = findSound(group, "success")

		T.eq(player:play("press"), true)
		approx(press.PlaybackSpeed, 1.1 * 0.97, "low pitch bound")

		state.now = 0.1
		state.random = 1
		T.eq(player:play("press"), true)
		approx(press.PlaybackSpeed, 1.1 * 1.03, "high pitch bound")

		state.now = 0.2
		state.random = 0.5
		T.eq(player:play("press"), true)
		approx(press.PlaybackSpeed, 1.1, "mid pitch")

		state.now = 0.3
		state.random = 0
		T.eq(player:play("success"), true)
		approx(success.PlaybackSpeed, 1.0, "non-press has no jitter")

		state.now = 0.4
		T.eq(player:play("failure"), true)
		approx(findSound(group, "failure").PlaybackSpeed, 0.72, "failure is the ping pitched down")
		T.eq(player:play("close"), true)
		approx(findSound(group, "close").PlaybackSpeed, 1.5, "close is a faster swoosh")

		for i = 0, 20 do
			state.now = 1 + i * 0.1
			state.random = i / 20
			T.eq(player:play("press"), true)
			local speed = press.PlaybackSpeed
			T.ok(
				speed >= 1.1 * 0.97 - 1e-6 and speed <= 1.1 * 1.03 + 1e-6,
				"pitch stays in bounds: " .. tostring(speed)
			)
		end
		player:destroy()
	end)

	it("destroy cleans up the SoundGroup and stops all playback", function()
		clearGroups()
		local state = { now = 0, random = 0.5 }
		local player = Sound.new({ host = makeHost(state) })
		local group = findGroup()
		T.ok(group ~= nil)
		local sound = findSound(group, "press")
		local pressPlays = countPlays(sound)

		T.eq(player:play("press"), true)
		player:destroy()
		T.ok(R.SoundService:FindFirstChild("OpenUISounds") == nil, "group removed from SoundService")
		T.eq(group.Parent, nil, "group parent cleared")
		T.eq(sound.Parent, nil, "sound parent cleared")

		state.now = 1
		T.eq(player:play("press"), false, "destroyed player is silent")
		T.eq(pressPlays(), 1)

		-- State changes and repeated destroy are harmless no-ops.
		player:setEnabled(true)
		player:setVolume(1)
		player:setTheme({})
		player:destroy()
		T.eq(player:play("success"), false)
		T.ok(R.SoundService:FindFirstChild("OpenUISounds") == nil)
	end)
end
