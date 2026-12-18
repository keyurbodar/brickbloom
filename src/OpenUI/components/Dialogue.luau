--!strict
-- Dialogue: NPC dialogue box with speaker plate, portrait circle, typewriter line and reply choices.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local TextUtil = require("./text-util")

local function isAssetId(value: any): boolean
	return type(value) == "string" and string.match(value, "^rbxassetid://%d+") ~= nil
end

local function callAny(fn: any, ...: any): any
	return fn(...)
end

local function callState(stateFn: any, name: string, initial: any): (any, any)
	return stateFn(name, initial)
end

local function currentTask(): any
	local ok, taskLib = pcall(function()
		return (getfenv() :: any).task
	end)
	if ok and taskLib ~= nil then
		return taskLib
	end
	return nil
end

local function revealText(props: any, ctx: any): string
	local text = if not Js.isNullish(props.text) then tostring(props.text) else ""
	if ctx.isStreaming ~= true or text == "" then
		return text
	end
	local stateFn: any = ctx.state
	if stateFn == nil then
		return text
	end

	local revealValue, setReveal = callState(stateFn, "reveal", math.min(1, #text))
	if setReveal == nil then
		return text
	end
	local revealing, setRevealing = callState(stateFn, "revealing", false)
	if setRevealing == nil then
		return text
	end

	local count = TextUtil.finiteNumber(revealValue) or 0
	count = math.clamp(math.floor(count), 0, #text)
	if count >= #text then
		return text
	end

	if revealing ~= true then
		local taskLib: any = currentTask()
		local spawnFn: any = if taskLib ~= nil then taskLib.spawn else nil
		local waitFn: any = if taskLib ~= nil then taskLib.wait else nil
		if spawnFn == nil or waitFn == nil then
			return TextUtil.truncate(text, count, "")
		end
		callAny(setRevealing, true)
		local target = #text
		callAny(spawnFn, function()
			while true do
				callAny(waitFn, 0.02)
				local current = 0
				local latestFn: any = ctx.state
				if latestFn ~= nil then
					local latestValue = callState(latestFn, "reveal", 0)
					current = TextUtil.finiteNumber(latestValue) or 0
				end
				local nextCount = math.min(current + 2, target)
				callAny(setReveal, nextCount)
				if nextCount >= target then
					callAny(setRevealing, false)
					break
				end
			end
		end)
	end

	return TextUtil.truncate(text, count, "")
end

local function portraitNode(theme: any, speaker: string, portrait: any, touch: boolean): any
	local diameter = theme.space.xl * 2 + (if touch then theme.space.sm else 0)
	local inner: any
	if isAssetId(portrait) then
		inner = V.h("ImageLabel", {
			Name = "PortraitImage",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Image = portrait,
			Size = UDim2.fromScale(1, 1),
			ScaleType = Enum.ScaleType.Crop,
			ZIndex = 4,
		})
	else
		local glyph: string
		if type(portrait) == "string" and portrait ~= "" and not isAssetId(portrait) then
			local length = utf8.len(portrait)
			if length ~= nil and length <= 2 then
				glyph = portrait
			else
				glyph = TextUtil.firstChar(speaker)
			end
		else
			glyph = TextUtil.firstChar(speaker)
		end
		if glyph == "" then
			glyph = "?"
		end
		local label: any
		if utf8.len(glyph) == 1 then
			label = P.text(theme, {
				name = "PortraitInitial",
				text = glyph,
				role = "display",
				size = "xl",
				color = theme.color.text,
				align = "center",
				wrap = false,
				animated = false,
			})
		else
			label = P.icon(theme, {
				name = "PortraitGlyph",
				glyph = glyph,
				size = "xl",
				color = theme.color.text,
				animated = false,
			})
		end
		inner = P.stack(theme, {
			name = "PortraitCenter",
			direction = "vertical",
			align = "center",
			justify = "center",
			size = UDim2.fromScale(1, 1),
			automaticSize = Enum.AutomaticSize.None,
			animated = false,
		}, label)
	end
	return P.panel(theme, {
		name = "Portrait",
		fill = theme.color.surfaceAlt,
		stroke = theme.tone.primary.fill,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.pill,
		padding = 0,
		size = UDim2.fromOffset(diameter, diameter),
		automaticSize = Enum.AutomaticSize.None,
		gradient = false,
		shadow = false,
		clipsDescendants = true,
		zIndex = 3,
	}, inner)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local speaker = if not Js.isNullish(props.speaker) then tostring(props.speaker) else ""
	local shown = revealText(props, ctx)

	local header = P.stack(theme, {
		name = "DialogueHeader",
		direction = "horizontal",
		gap = theme.space.md,
		align = "center",
	}, {
		portraitNode(theme, speaker, props.portrait, touch),
		P.badge(theme, {
			name = "SpeakerPlate",
			text = speaker,
			tone = "primary",
			zIndex = 3,
		}),
	})

	local renderList: any = ctx.renderList
	local renderedChoices: any = if renderList ~= nil
		then callAny(renderList, props.choices, ctx.scope)
		else {}
	if type(renderedChoices) ~= "table" then
		renderedChoices = {}
	end
	local choices = P.stack(theme, {
		name = "DialogueChoices",
		direction = "vertical",
		gap = theme.space.sm,
	}, renderedChoices)

	return P.panel(
		theme,
		{
			name = "Dialogue",
			fill = theme.color.surface,
			stroke = theme.color.border,
			strokeThickness = theme.stroke.thin,
			radius = theme.radius.lg,
			padding = theme.space.lg,
		},
		P.stack(theme, {
			name = "DialogueLayout",
			direction = "vertical",
			gap = theme.space.md,
		}, {
			header,
			P.divider(theme),
			P.text(theme, {
				name = "DialogueLine",
				text = shown,
				role = "body",
				size = "md",
				color = theme.color.text,
				zIndex = 3,
			}),
			choices,
		})
	)
end

return {
	name = "Dialogue",
	description = "NPC dialogue box with speaker, spoken line, portrait and reply choices.",
	props = {
		{
			"speaker",
			{ type = "string" },
			required = true,
			description = "NPC name shown as the speaker.",
		},
		{
			"text",
			{ type = "string" },
			required = true,
			description = "What the NPC says; keep it short.",
		},
		{
			"choices",
			{ type = "array", items = { ["$ref"] = "#/$defs/Choice" } },
			required = true,
			description = "Reply Choice buttons, usually 1-3.",
		},
		{
			"portrait",
			{ type = "string" },
			description = "Optional rbxassetid:// portrait image for the NPC.",
		},
	},
	component = component,
}
