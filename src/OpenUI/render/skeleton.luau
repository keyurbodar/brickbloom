--!strict
-- Streaming skeletons: calm placeholder blocks for forward references while an answer streams.
--
-- An unresolved child is omitted from a materialized children array (so a component sees `nil`
-- at that slot), and an unresolved reference in a value/expression position becomes `Js.null`.
-- `Skeleton.render` turns either into a muted placeholder only while `ctx.isStreaming` is true.
-- Once streaming ends it renders nothing, matching the language spec's streaming behavior.

local Js = require("../lang/js")
local V = require("./vnode")

export type HintKind = "line" | "block" | "tile" | "row"

export type Hint = {
	kind: HintKind,
	width: any?, -- UDim
	height: number?,
	reduced: boolean?,
}

type Family = {
	kind: HintKind,
	widthScale: number?,
	height: number,
}

local Skeleton = {}

local PULSE_LOW = 0.55
local PULSE_HIGH = 0.75
local PULSE_STEADY = 0.65
local PULSE_TIME = 1.2

local function env(): any
	return getfenv()
end

local function makeUDim(scale: number, offset: number): any
	local UDim = env().UDim
	local newFn: any = if UDim ~= nil then UDim.new else nil
	if newFn ~= nil then
		return (newFn :: any)(scale, offset)
	end
	return { Scale = scale, Offset = offset }
end

local function makeUDim2(xScale: number, xOffset: number, yScale: number, yOffset: number): any
	local UDim2 = env().UDim2
	local newFn: any = if UDim2 ~= nil then UDim2.new else nil
	if newFn ~= nil then
		return (newFn :: any)(xScale, xOffset, yScale, yOffset)
	end
	return {
		X = { Scale = xScale, Offset = xOffset },
		Y = { Scale = yScale, Offset = yOffset },
	}
end

local function makeColor(r: number, g: number, b: number): any
	local Color3 = env().Color3
	local newFn: any = if Color3 ~= nil then Color3.new else nil
	if newFn ~= nil then
		return (newFn :: any)(r, g, b)
	end
	return { R = r, G = g, B = b }
end

local function makeColorRGB(r: number, g: number, b: number): any
	local Color3 = env().Color3
	local fromRGB: any = if Color3 ~= nil then Color3.fromRGB else nil
	if fromRGB ~= nil then
		return (fromRGB :: any)(r, g, b)
	end
	return makeColor(r / 255, g / 255, b / 255)
end

local function enumItem(groupName: string, itemName: string): any
	local En = env().Enum
	if En ~= nil then
		local okGroup, group = pcall(function()
			return En[groupName]
		end)
		if okGroup and group ~= nil then
			local okItem, item = pcall(function()
				return group[itemName]
			end)
			if okItem and item ~= nil then
				return item
			end
		end
	end
	return itemName
end

local function makeTweenInfo(
	time: number,
	easingStyle: any,
	easingDirection: any,
	repeatCount: number,
	reverses: boolean,
	delayTime: number
): any
	local TI = env().TweenInfo
	if TI ~= nil then
		local newFn: any = if type(TI) == "function" then TI else TI.new
		if newFn ~= nil then
			local ok, created =
				pcall(newFn, time, easingStyle, easingDirection, repeatCount, reverses, delayTime)
			if ok then
				return created
			end
		end
	end
	return {
		Time = time,
		EasingStyle = easingStyle,
		EasingDirection = easingDirection,
		RepeatCount = repeatCount,
		Reverses = reverses,
		DelayTime = delayTime,
	}
end

local function family(kind: HintKind, height: number, widthScale: number?): Family
	return { kind = kind, widthScale = widthScale, height = height }
end

local LINE = family("line", 14, 0.7)
local BLOCK = family("block", 48, nil)
local BUTTON = family("block", 36, nil)
local TILE = family("tile", 120, nil)
local ROW = family("row", 28, nil)

-- Brickbloom component families (library/brickbloom.spec.json).
local FAMILIES: { [string]: Family } = {
	-- Text
	Text = LINE,
	Title = LINE,
	Tag = LINE,
	Objective = LINE,
	Reward = LINE,
	-- Buttons and controls
	Button = BUTTON,
	Buttons = BUTTON,
	Choice = BUTTON,
	Input = BUTTON,
	Select = BUTTON,
	SelectItem = BUTTON,
	Toggle = BUTTON,
	Slider = BUTTON,
	Stepper = BUTTON,
	-- Tiles and cards
	ItemTile = TILE,
	Card = TILE,
	Shop = TILE,
	Grid = TILE,
	Dialogue = TILE,
	Quest = TILE,
	BarChart = TILE,
	LineChart = TILE,
	-- Table-like rows
	Table = ROW,
	Col = ROW,
	Leaderboard = ROW,
	-- Containers and misc blocks
	Panel = BLOCK,
	Stack = BLOCK,
	Tabs = BLOCK,
	Tab = BLOCK,
	Divider = BLOCK,
	Callout = BLOCK,
	Metric = BLOCK,
	StatBar = BLOCK,
	Confirm = BLOCK,
	Countdown = BLOCK,
	Form = BLOCK,
	Series = BLOCK,
	Progress = BLOCK,
}

local PARENT_FAMILIES: { [string]: Family } = {
	Table = ROW,
	Leaderboard = ROW,
	Grid = TILE,
	Buttons = BUTTON,
	Shop = TILE,
	Card = TILE,
	Tabs = BLOCK,
	Tab = BLOCK,
	Form = BLOCK,
	Panel = BLOCK,
	Stack = BLOCK,
}

local function toHint(f: Family): Hint
	local hint: Hint = { kind = f.kind, height = f.height }
	if f.widthScale ~= nil then
		hint.width = makeUDim(f.widthScale :: number, 0)
	end
	return hint
end

-- Sensible placeholder dimensions for a component type, with an optional parent context.
function Skeleton.hintFor(typeName: string?, parentTypeName: string?): Hint
	if type(typeName) == "string" and typeName ~= "" then
		local found = FAMILIES[typeName]
		if found ~= nil then
			return toHint(found)
		end
	end
	if type(parentTypeName) == "string" and parentTypeName ~= "" then
		local parent = PARENT_FAMILIES[parentTypeName]
		if parent ~= nil then
			return toHint(parent)
		end
	end
	return toHint(BLOCK)
end

local function reducedMotion(hint: Hint?): boolean
	if hint ~= nil and type(hint.reduced) == "boolean" then
		return hint.reduced :: boolean
	end
	local e = env()
	local gui = e.GuiService
	if gui == nil then
		local gameService = e.game
		if gameService ~= nil then
			local ok, service = pcall(function()
				return gameService:GetService("GuiService")
			end)
			if ok then
				gui = service
			end
		end
	end
	if gui == nil then
		return false
	end
	local ok, value = pcall(function()
		return (gui :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

local function mix(a: any, b: any, t: number): any
	return makeColor(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

-- A muted fill derived from the theme's surface and text tokens, kept low contrast.
local function skeletonColor(theme: any): any
	local colors = if type(theme) == "table" then theme.color else nil
	if type(colors) == "table" then
		local base = colors.surfaceAlt or colors.surface
		local tint = colors.textMuted or colors.text
		if base ~= nil and tint ~= nil then
			return mix(base, tint, 0.14)
		end
		if base ~= nil then
			return base
		end
	end
	return makeColorRGB(58, 64, 80)
end

local function resolveSize(hint: Hint): (any, number)
	local kind = hint.kind
	local defaultWidth: any
	if kind == "line" then
		defaultWidth = makeUDim(0.7, 0)
	else
		defaultWidth = makeUDim(1, 0)
	end
	local width = if hint.width ~= nil then hint.width else defaultWidth
	local defaultHeight = if kind == "line"
		then 14
		elseif kind == "block" then 48
		elseif kind == "tile" then 120
		else 28
	local height = if type(hint.height) == "number" then hint.height :: number else defaultHeight
	return width :: any, math.max(0, height)
end

-- A rounded, muted block. Pulses 0.55 <-> 0.75 over 1.2s (Sine InOut, repeating); with reduced
-- motion it holds a steady transparency and carries no tween.
function Skeleton.vnode(theme: any, hint: Hint?): V.VNode
	local resolved: Hint = if hint ~= nil then hint else { kind = "block" }
	local width, height = resolveSize(resolved)
	local reduced = reducedMotion(resolved)
	local radius = 12
	if type(theme) == "table" then
		local r = theme.radius
		if type(r) == "table" then
			radius = if type(r.md) == "number" then r.md else if type(r.sm) == "number" then r.sm else 12
		end
	end
	local props: { [string]: any } = {
		Name = "Skeleton",
		BackgroundColor3 = skeletonColor(theme),
		BackgroundTransparency = if reduced then PULSE_STEADY else PULSE_HIGH,
		BorderSizePixel = 0,
		Size = makeUDim2(width.Scale, width.Offset, 0, height),
		Active = false,
	}
	if not reduced then
		props.Enter = {
			from = { BackgroundTransparency = PULSE_LOW },
			info = makeTweenInfo(
				PULSE_TIME,
				enumItem("EasingStyle", "Sine"),
				enumItem("EasingDirection", "InOut"),
				-1,
				true,
				0
			),
		}
	end
	return V.h("Frame", props, {
		V.h("UICorner", { CornerRadius = makeUDim(0, math.max(0, radius)) }),
	})
end

local function isElement(child: any): boolean
	return type(child) == "table" and child.type == "element"
end

local function isUnresolved(child: any): boolean
	if child == nil or child == Js.null then
		return true
	end
	if type(child) == "table" then
		return child.k == "Ph" or child.type == "null"
	end
	return false
end

-- Render a real child through the component context, or a skeleton for an unresolved reference
-- while streaming. After streaming ends (or for non-reference values) it renders nothing.
function Skeleton.render(theme: any, ctx: any, child: any, hint: Hint?): V.VNode?
	if isElement(child) then
		if ctx ~= nil and type(ctx.render) == "function" then
			local renderFn: any = ctx.render
			return renderFn(child)
		end
		return nil
	end
	if not isUnresolved(child) then
		return nil
	end
	if ctx == nil or ctx.isStreaming ~= true then
		return nil
	end
	local resolved = hint
	if resolved == nil then
		local parentType = if type(ctx) == "table" and type(ctx.typeName) == "string"
			then ctx.typeName
			else nil
		resolved = Skeleton.hintFor(nil, parentType)
	end
	local actualTheme = if theme ~= nil then theme else if type(ctx) == "table" then ctx.theme else nil
	return Skeleton.vnode(actualTheme, resolved)
end

return Skeleton
