--!strict
-- Countdown: a live display-font timer that ticks down and shows "Ended" at zero.

local Js = require("../lang/js")
local P = require("./primitives")
local taskLib = require("../lang/task")
local TextUtil = require("./text-util")

local function stringProp(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

local function secondsProp(value: any): number
	if value == nil or value == Js.null then
		return 0
	end
	local n = TextUtil.finiteNumber(value)
	if n == nil then
		return 0
	end
	return math.max(0, math.floor(n))
end

local function formatDisplay(remaining: number): string
	if remaining <= 0 then
		return "Ended"
	end
	local total = math.max(0, math.floor(remaining))
	local hours = math.floor(total / 3600)
	local minutes = math.floor((total % 3600) / 60)
	local seconds = total % 60
	if hours > 0 then
		return string.format("%02d:%02d:%02d", hours, minutes, seconds)
	end
	return string.format("%02d:%02d", minutes, seconds)
end

local function disconnect(meta: any)
	if meta.connection ~= nil then
		local connection = meta.connection
		meta.connection = nil
		pcall(function()
			connection:Disconnect()
		end)
	end
	if meta.thread ~= nil then
		local thread = meta.thread
		meta.thread = nil
		pcall(function()
			taskLib.cancel(thread)
		end)
	end
end

local function startLoop(meta: any, timerInst: any)
	if meta.running or meta.connection ~= nil then
		meta.running = false
		meta.generation += 1
		disconnect(meta)
	end
	meta.timerInst = timerInst
	if meta.remaining <= 0 then
		return
	end
	meta.generation += 1
	local generation = meta.generation
	meta.running = true

	local okConnect, connection = pcall(function()
		return timerInst.Destroying:Connect(function()
			if meta.generation ~= generation then
				return
			end
			meta.running = false
			meta.generation += 1
			disconnect(meta)
			if meta.timerInst == timerInst then
				meta.timerInst = nil
			end
		end)
	end)
	if okConnect and connection ~= nil then
		meta.connection = connection
	end

	local function tick()
		meta.thread = nil
		if not meta.running or meta.generation ~= generation then
			return
		end
		if timerInst == nil or timerInst.Parent == nil then
			meta.running = false
			meta.generation += 1
			disconnect(meta)
			return
		end
		meta.remaining = math.max(0, meta.remaining - 1)
		pcall(function()
			timerInst.Text = formatDisplay(meta.remaining)
		end)
		if meta.remaining <= 0 then
			meta.running = false
			meta.generation += 1
			disconnect(meta)
			return
		end
		meta.thread = taskLib.delay(1, tick)
	end

	meta.thread = taskLib.delay(1, tick)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local initialSeconds = secondsProp(props.seconds)
	local label = stringProp(props.label)

	local meta = ctx.state("countdown", {
		remaining = initialSeconds,
		source = initialSeconds,
		running = false,
		generation = 0,
		timerInst = nil,
		connection = nil,
		thread = nil,
	})
	if meta.source ~= initialSeconds then
		meta.source = initialSeconds
		meta.remaining = initialSeconds
		if meta.timerInst ~= nil then
			pcall(function()
				meta.timerInst.Text = formatDisplay(meta.remaining)
			end)
			if meta.remaining > 0 and not meta.running then
				startLoop(meta, meta.timerInst)
			end
		end
	end

	local ended = meta.remaining <= 0
	local labelNode = P.text(theme, {
		name = "Label",
		text = label,
		role = "heading",
		size = "sm",
		color = theme.color.textMuted,
		align = "center",
		wrap = true,
		layoutSize = UDim2.new(1, 0, 0, 0),
	})
	labelNode.props.Visible = label ~= ""

	local timerNode = P.text(theme, {
		name = "Timer",
		text = formatDisplay(meta.remaining),
		role = "display",
		size = "xxl",
		color = if ended then theme.color.textMuted else theme.color.text,
		align = "center",
		wrap = true,
		layoutSize = UDim2.new(1, 0, 0, 0),
	})
	timerNode.props.Ref = function(inst: any)
		startLoop(meta, inst)
	end

	local content = P.stack(theme, {
		name = "CountdownContent",
		direction = "column",
		gap = theme.space.xs,
		align = "center",
		size = UDim2.new(1, 0, 0, 0),
	}, {
		labelNode,
		timerNode,
	})

	return P.panel(theme, {
		name = "Countdown",
		radius = theme.radius.lg,
		padding = theme.space.lg,
		gradient = theme.gradient.surface,
		shadow = true,
	}, content)
end

return {
	name = "Countdown",
	description = "Live countdown timer for events, sales or cooldowns.",
	props = {
		{
			"seconds",
			{ type = "number" },
			required = true,
			description = "Seconds remaining; the renderer ticks it down.",
		},
		{
			"label",
			{ type = "string" },
			description = "Optional caption above or beside the timer.",
		},
	},
	component = component,
}
