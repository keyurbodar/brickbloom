--!strict
-- Slider: track + draggable knob with click-to-jump and step snapping.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")

local function xOf(value: any): number?
	if type(value) == "number" then
		return value
	end
	if value == nil then
		return nil
	end
	local ok, x = pcall(function()
		return value.X
	end)
	if ok and type(x) == "number" then
		return x
	end
	return nil
end

local function pointerX(input: any): number?
	if type(input) ~= "table" then
		return nil
	end
	local fromPosition = xOf(input.Position)
	if fromPosition ~= nil then
		return fromPosition
	end
	return xOf(input.X)
end

local function formatNumber(value: number): string
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	local text = string.format("%.3f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return text
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local name = if props.name ~= nil and props.name ~= Js.null then tostring(props.name) else ""
	local disabled = ctx.isStreaming == true
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local hitHeight = if touch then 48 else 44

	local min = tonumber(props.min) or 0
	local max = tonumber(props.max) or 100
	if max < min then
		min, max = max, min
	end
	local step = tonumber(props.step) or 1
	if step <= 0 then
		step = 1
	end

	local function clamp(value: number): number
		if value < min then
			return min
		elseif value > max then
			return max
		end
		return value
	end

	local function snap(value: number): number
		local clamped = clamp(value)
		local nextValue = min + math.floor((clamped - min) / step + 0.5) * step
		nextValue = math.floor(nextValue * 1e6 + 0.5) / 1e6
		return clamp(nextValue)
	end

	local field = ctx.field(name, props.value)
	local rawValue = field.value
	local initialValue: number = if Js.isNullish(rawValue) then min else (tonumber(rawValue) or min)
	local currentValue = snap(initialValue)
	local span = max - min
	local fraction = if span > 0 then math.clamp((currentValue - min) / span, 0, 1) else 0

	local trackRef: any = nil
	local knobStrokeRef: any = nil
	local trackStrokeRef: any = nil

	local knobInset = hitHeight / 2

	local function fractionFromInput(input: any): number?
		local x = pointerX(input)
		if x == nil then
			if type(input) == "table" and type(input.Fraction) == "number" then
				return input.Fraction
			end
			return nil
		end
		local track = trackRef
		if track ~= nil then
			local okLeft, absPos = pcall(function()
				return track.AbsolutePosition
			end)
			local okSize, absSize = pcall(function()
				return track.AbsoluteSize
			end)
			local left = if okLeft then xOf(absPos) else nil
			local width = if okSize then xOf(absSize) else nil
			if left ~= nil and width ~= nil and width > knobInset * 2 then
				return (x - left - knobInset) / (width - knobInset * 2)
			end
		end
		return nil
	end

	local function setFromFraction(rawFraction: number)
		if disabled then
			return
		end
		local clampedFraction = math.clamp(rawFraction, 0, 1)
		local raw = min + span * clampedFraction
		field.setValue(snap(raw))
	end

	local function dragging(): boolean
		local value = ctx.state("dragging", false)
		return value == true
	end

	local function setDragging(value: boolean)
		local _, set = ctx.state("dragging", false)
		set(value)
	end

	local glow = theme.tone.primary and theme.tone.primary.glow
	local focusColor = if glow ~= nil then glow else theme.color.text

	local trackStrokeColor = theme.color.border
	local knobStrokeColor = theme.tone.primary.stroke

	local knobVisual = V.h("Frame", {
		Name = "KnobVisual",
		Size = UDim2.fromOffset(30, 30),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		BackgroundColor3 = theme.tone.primary.fill,
		BackgroundTransparency = if disabled then 0.4 else 0,
		BorderSizePixel = 0,
		Active = false,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
		V.h("UIStroke", {
			Color = knobStrokeColor,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Ref = function(inst: any)
				knobStrokeRef = inst
			end,
		}),
	})

	local knob = V.h("TextButton", {
		Name = "Knob",
		Size = UDim2.fromOffset(hitHeight, hitHeight),
		Position = UDim2.new(fraction, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		Active = not disabled,
		Selectable = not disabled,
		["@SelectionGained"] = function()
			if knobStrokeRef == nil then
				return
			end
			knobStrokeRef.Color = focusColor
			knobStrokeRef.Thickness = theme.stroke.thick
		end,
		["@SelectionLost"] = function()
			if knobStrokeRef == nil then
				return
			end
			knobStrokeRef.Color = knobStrokeColor
			knobStrokeRef.Thickness = theme.stroke.thin
		end,
		["@InputBegan"] = function(_input: any, gameProcessed: any)
			if disabled or gameProcessed == true then
				return
			end
			setDragging(true)
		end,
		["@InputChanged"] = function(input: any)
			if disabled then
				return
			end
			if not dragging() then
				return
			end
			local nextFraction = fractionFromInput(input)
			if nextFraction ~= nil then
				setFromFraction(nextFraction)
			end
		end,
		["@InputEnded"] = function()
			if disabled then
				return
			end
			setDragging(false)
		end,
	}, { knobVisual })

	local fill = V.h("Frame", {
		Name = "Fill",
		Size = UDim2.new(fraction, 0, 1, 0),
		BackgroundColor3 = theme.tone.primary.fill,
		BackgroundTransparency = if disabled then 0.4 else 0,
		BorderSizePixel = 0,
		Active = false,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})

	local trackBar = V.h("Frame", {
		Name = "TrackBar",
		Size = UDim2.new(1, 0, 0, 14),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		BackgroundColor3 = theme.color.surfaceSunken,
		BackgroundTransparency = if disabled then 0.4 else 0,
		BorderSizePixel = 0,
		Active = false,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
		V.h("UIStroke", {
			Color = trackStrokeColor,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Ref = function(inst: any)
				trackStrokeRef = inst
			end,
		}),
		fill,
	})

	local track = V.h("Frame", {
		Name = "Track",
		Size = UDim2.new(1, 0, 0, hitHeight),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = not disabled,
		Selectable = not disabled,
		Ref = function(inst: any)
			trackRef = inst
		end,
		["@SelectionGained"] = function()
			if trackStrokeRef == nil then
				return
			end
			trackStrokeRef.Color = focusColor
			trackStrokeRef.Thickness = theme.stroke.thick
		end,
		["@SelectionLost"] = function()
			if trackStrokeRef == nil then
				return
			end
			trackStrokeRef.Color = trackStrokeColor
			trackStrokeRef.Thickness = theme.stroke.thin
		end,
		["@InputBegan"] = function(input: any, gameProcessed: any)
			if disabled or gameProcessed == true then
				return
			end
			local nextFraction = fractionFromInput(input)
			if nextFraction ~= nil then
				setFromFraction(nextFraction)
			end
		end,
	}, {
		-- Half a knob of room at each end so the knob stays inside the slider at 0% and 100%.
		V.h("UIPadding", {
			PaddingLeft = UDim.new(0, knobInset),
			PaddingRight = UDim.new(0, knobInset),
		}),
		trackBar,
		knob,
	})

	local label = P.text(theme, {
		name = "Label",
		text = name,
		role = "heading",
		size = "sm",
		color = theme.color.text,
	})

	local valueLabel = P.text(theme, {
		name = "ValueLabel",
		text = formatNumber(currentValue),
		role = "mono",
		size = "sm",
		color = theme.color.textMuted,
	})
	valueLabel.props.TextXAlignment = Enum.TextXAlignment.Right
	valueLabel.props.Size = UDim2.new(1, 0, 0, 0)
	valueLabel.props.AutomaticSize = Enum.AutomaticSize.Y

	return P.stack(theme, {
		name = "Slider",
		direction = "column",
		gap = theme.space.xs,
	}, { label, track, valueLabel })
end

return {
	name = "Slider",
	description = "Labelled slider for choosing a number in a range; bind value to a $variable.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Field name used in form state.",
		},
		{
			"min",
			{ type = "number" },
			required = true,
			description = "Minimum slider value.",
		},
		{
			"max",
			{ type = "number" },
			required = true,
			description = "Maximum slider value.",
		},
		{
			"step",
			{ type = "number" },
			description = "Increment between values (default 1).",
		},
		{
			"value",
			{ type = "number" },
			reactive = true,
			description = "Current value; pass a $variable to bind it two-way.",
		},
	},
	component = component,
}
