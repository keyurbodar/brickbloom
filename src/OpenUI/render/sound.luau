--!strict
-- Sound: quiet, consistent UI sound feedback.
--
-- Design rules:
--   press    soft tick (button.wav), pitch varies +-3% so rapid presses do not machine-gun
--   success  pleasant chime (electronicpingshort.wav)
--   failure  low thud (collide.wav)
--   open     faint whoosh as an answer panel opens (swoosh.wav)
--   close    soft switch as a panel closes (switch.wav)
--
-- Sounds are pre-created once per kind inside a "OpenUISounds" SoundGroup parented to
-- SoundService, so games can mix the whole set through that group. Ids come from
-- `theme.sound` / `theme.sounds` when present, otherwise the built-in defaults above.
-- Each kind is throttled to at most one play per 60ms.
--
-- Services are injected through `host`:
--   { SoundService, Instance, clock?, random? }
-- Global fallbacks: game:GetService("SoundService"), Instance, os.clock, math.random.

local Sound = {}

export type Kind = "press" | "success" | "failure" | "open" | "close"

export type Host = {
	SoundService: any?,
	Instance: any?,
	clock: any?,
	random: any?,
	[string]: any,
}

export type Options = {
	host: Host?,
	theme: any?,
	enabled: boolean?,
	volume: number?,
}

local KIND_ORDER: { string } = { "press", "success", "failure", "open", "close" }

-- Two built-in voices keep the set coherent: a soft ping (success, and pitched
-- down for failure) and a short air swoosh (open, and faster/quieter for close).
-- Press is a dry tick, slightly raised so it reads as small and quick.
local DEFAULT_IDS: { [string]: string } = {
	press = "rbxasset://sounds/button.wav",
	success = "rbxasset://sounds/electronicpingshort.wav",
	failure = "rbxasset://sounds/electronicpingshort.wav",
	open = "rbxasset://sounds/swoosh.wav",
	close = "rbxasset://sounds/swoosh.wav",
}

local VOLUME_SCALE: { [string]: number } = {
	press = 0.3,
	success = 0.45,
	failure = 0.4,
	open = 0.18,
	close = 0.12,
}

-- Base PlaybackSpeed per kind (only applied to the default voices).
local DEFAULT_SPEED: { [string]: number } = {
	press = 1.1,
	success = 1,
	failure = 0.72,
	open = 1.25,
	close = 1.5,
}

-- Direct semantic keys win; the preset theme's click/open/success/error tokens alias them.
local THEME_KEYS: { [string]: { string } } = {
	press = { "press", "click" },
	success = { "success" },
	failure = { "failure", "error" },
	open = { "open" },
	close = { "close", "open" },
}

local THROTTLE_SECONDS = 0.06
local THROTTLE_EPSILON = 1e-6
local PRESS_PITCH_JITTER = 0.03
local GROUP_NAME = "OpenUISounds"

local function global(name: string): any
	local env: any = getfenv()
	return env[name]
end

local function resolveService(host: Host?): any
	if type(host) == "table" then
		local injected = (host :: any).SoundService
		if injected ~= nil then
			return injected
		end
	end
	local gameService = global("game")
	if gameService ~= nil then
		local ok, service = pcall(function()
			return gameService:GetService("SoundService")
		end)
		if ok and service ~= nil then
			return service
		end
	end
	local direct = global("SoundService")
	if direct ~= nil then
		return direct
	end
	return nil
end

local function resolveInstance(host: Host?): any
	if type(host) == "table" then
		local injected = (host :: any).Instance
		if injected ~= nil then
			return injected
		end
	end
	return global("Instance")
end

local function createInstance(host: Host?, className: string): any
	local api = resolveInstance(host)
	if api ~= nil then
		local okNew, newFn = pcall(function()
			return api.new
		end)
		if okNew and type(newFn) == "function" then
			local ok, created = pcall(newFn, className)
			if ok and created ~= nil then
				return created
			end
		end
		if type(api) == "function" then
			local ok, created = pcall(api, className)
			if ok and created ~= nil then
				return created
			end
		end
	end
	local fallback = global("Instance")
	if fallback ~= nil and fallback ~= api then
		local okNew, newFn = pcall(function()
			return fallback.new
		end)
		if okNew and type(newFn) == "function" then
			local ok, created = pcall(newFn, className)
			if ok and created ~= nil then
				return created
			end
		end
	end
	error("Sound: Instance.new is not available", 3)
end

local function resolveClock(host: Host?): () -> number
	local clockService: any = if type(host) == "table" then (host :: any).clock else nil
	if type(clockService) == "function" then
		return function(): number
			local ok, value = pcall(clockService)
			if ok and type(value) == "number" then
				return value
			end
			return 0
		end
	end
	if clockService ~= nil then
		local fn: any = nil
		local owner: any = nil
		pcall(function()
			if type(clockService.now) == "function" then
				fn = clockService.now
				owner = clockService
			elseif type(clockService.getTime) == "function" then
				fn = clockService.getTime
				owner = clockService
			elseif type(clockService.clock) == "function" then
				fn = clockService.clock
				owner = clockService
			end
		end)
		if type(fn) == "function" then
			return function(): number
				local ok, value = pcall(fn, owner)
				if ok and type(value) == "number" then
					return value
				end
				return 0
			end
		end
	end
	local osLib = global("os")
	if type(osLib) == "table" and type(osLib.clock) == "function" then
		local clockFn: any = osLib.clock
		return function(): number
			return clockFn()
		end
	end
	return function(): number
		return 0
	end
end

local function resolveRandom(host: Host?): () -> number
	local randomService: any = if type(host) == "table" then (host :: any).random else nil
	if type(randomService) == "function" then
		return function(): number
			local ok, value = pcall(randomService)
			if ok and type(value) == "number" and value == value then
				return math.clamp(value, 0, 1)
			end
			return 0.5
		end
	end
	if randomService ~= nil then
		local fn: any = nil
		local owner: any = nil
		pcall(function()
			if type(randomService.next) == "function" then
				fn = randomService.next
				owner = randomService
			elseif type(randomService.Next) == "function" then
				fn = randomService.Next
				owner = randomService
			end
		end)
		if type(fn) == "function" then
			return function(): number
				local ok, value = pcall(fn, owner)
				if ok and type(value) == "number" and value == value then
					return math.clamp(value, 0, 1)
				end
				return 0.5
			end
		end
	end
	return function(): number
		local ok, value = pcall(function()
			return math.random()
		end)
		if ok and type(value) == "number" and value == value then
			return math.clamp(value, 0, 1)
		end
		return 0.5
	end
end

local function themeSounds(theme: any): { [string]: any }?
	if type(theme) ~= "table" then
		return nil
	end
	local plural = theme.sounds
	if type(plural) == "table" then
		return plural
	end
	local singular = theme.sound
	if type(singular) == "table" then
		return singular
	end
	return nil
end

local function resolveId(theme: any, kind: string): string
	local sounds = themeSounds(theme)
	if sounds ~= nil then
		local keys = THEME_KEYS[kind]
		if keys ~= nil then
			for _, key in keys do
				local value = sounds[key]
				if type(value) == "string" and value ~= "" then
					return value
				end
			end
		end
	end
	return DEFAULT_IDS[kind]
end

local function setProp(instance: any, key: string, value: any)
	pcall(function()
		instance[key] = value
	end)
end

local Player: any = {}
Player.__index = Player

local function applyVolume(self: any)
	for kind, sound in self._sounds do
		local scale = VOLUME_SCALE[kind] or 1
		setProp(sound, "Volume", scale * self._volume)
	end
end

function Player.play(self: any, kind: string): boolean
	if self._destroyed or not self._enabled then
		return false
	end
	local sound = self._sounds[kind]
	if sound == nil then
		return false
	end
	local now = self._clock()
	local last = self._lastPlayed[kind]
	if type(last) == "number" and now >= last and now - last < THROTTLE_SECONDS - THROTTLE_EPSILON then
		return false
	end
	self._lastPlayed[kind] = now

	local okId, soundId = pcall(function()
		return sound.SoundId
	end)
	local speed = if okId and soundId == DEFAULT_IDS[kind] then DEFAULT_SPEED[kind] or 1 else 1
	if kind == "press" then
		local roll = self._random()
		speed *= 1 + (math.clamp(roll, 0, 1) * 2 - 1) * PRESS_PITCH_JITTER
	end
	setProp(sound, "PlaybackSpeed", speed)
	setProp(sound, "Volume", (VOLUME_SCALE[kind] or 1) * self._volume)

	local ok = pcall(function()
		sound:Play()
	end)
	if not ok then
		local okMember = pcall(function()
			sound.Play(sound)
		end)
		if not okMember then
			if self._service ~= nil then
				local okLocal = pcall(function()
					self._service:PlayLocalSound(sound)
				end)
				return okLocal
			end
			return false
		end
	end
	return true
end

function Player.setEnabled(self: any, enabled: boolean): any
	if self._destroyed then
		return self
	end
	self._enabled = enabled == true
	return self
end

function Player.setVolume(self: any, volume: number): any
	if self._destroyed then
		return self
	end
	if type(volume) == "number" and volume == volume and volume ~= math.huge and volume ~= -math.huge then
		self._volume = math.max(0, volume)
	end
	applyVolume(self)
	return self
end

function Player.setTheme(self: any, theme: any): any
	if self._destroyed then
		return self
	end
	self._theme = theme
	for kind, sound in self._sounds do
		setProp(sound, "SoundId", resolveId(theme, kind))
	end
	return self
end

function Player.destroy(self: any)
	if self._destroyed then
		return
	end
	self._destroyed = true
	local sounds = self._sounds
	self._sounds = {}
	for _, sound in sounds do
		pcall(function()
			sound:Destroy()
		end)
	end
	local group = self._group
	self._group = nil
	if group ~= nil then
		pcall(function()
			group:Destroy()
		end)
		pcall(function()
			if group.Parent ~= nil then
				group.Parent = nil
			end
		end)
	end
	self._lastPlayed = {}
end

-- options: { host, theme, enabled = true, volume = 0.5 }. Returns a player with
-- :play(kind), :setEnabled(bool), :setVolume(n), :setTheme(theme), :destroy().
function Sound.new(options: Options?): any
	local opts: any = if type(options) == "table" then options else {}
	local host: Host? = if type(opts.host) == "table" then opts.host else nil
	local service = resolveService(host)
	if service == nil then
		error("Sound: SoundService is not available", 2)
	end

	local theme = opts.theme
	if theme == nil and host ~= nil then
		theme = (host :: any).theme
	end

	local group = createInstance(host, "SoundGroup")
	group.Name = GROUP_NAME
	setProp(group, "Volume", 1)
	group.Parent = service

	local sounds: { [string]: any } = {}
	for _, kind in KIND_ORDER do
		local sound = createInstance(host, "Sound")
		sound.Name = "OpenUISound_" .. kind
		sound.SoundId = resolveId(theme, kind)
		sound.Looped = false
		sound.Volume = VOLUME_SCALE[kind] * 0.5
		sound.PlaybackSpeed = 1
		setProp(sound, "SoundGroup", group)
		sound.Parent = group
		sounds[kind] = sound
	end

	local masterVolume = 0.5
	if
		type(opts.volume) == "number"
		and opts.volume == opts.volume
		and opts.volume ~= math.huge
		and opts.volume ~= -math.huge
	then
		masterVolume = math.max(0, opts.volume)
	end
	local enabled = if type(opts.enabled) == "boolean" then opts.enabled else true

	local self: any = setmetatable({
		_host = host,
		_theme = theme,
		_enabled = enabled,
		_volume = masterVolume,
		_group = group,
		_service = service,
		_sounds = sounds,
		_lastPlayed = {} :: { [string]: number },
		_clock = resolveClock(host),
		_random = resolveRandom(host),
		_destroyed = false,
	}, Player)
	applyVolume(self)
	return self
end

return Sound
