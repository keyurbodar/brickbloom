--!strict
-- Stepper: minus / value / plus integer stepper with min and max bounds.

local Js = require("../lang/js")
local P = require("./primitives")

local function focusRing(theme: any, node: any, disabled: boolean)
	if disabled then
		return node
	end
	local strokeInst: any = nil
	local originalColor: any = nil
	local originalThickness: any = nil
	for _, child in node.children or {} do
		if child.kind == "host" and child.class == "UIStroke" then
			local childProps = child.props or {}
			originalColor = childProps.Color
			originalThickness = childProps.Thickness
			local oldRef = childProps.Ref
			childProps.Ref = function(inst: any)
				strokeInst = inst
				if oldRef ~= nil then
					oldRef(inst)
				end
			end
			break
		end
	end
	node.props.Selectable = true
	node.props["@SelectionGained"] = function()
		if strokeInst == nil then
			return
		end
		local glow = theme.tone.primary and theme.tone.primary.glow
		strokeInst.Color = if glow ~= nil then glow else theme.color.text
		strokeInst.Thickness = theme.stroke.thick
	end
	node.props["@SelectionLost"] = function()
		if strokeInst == nil then
			return
		end
		if originalColor ~= nil then
			strokeInst.Color = originalColor
		end
		if originalThickness ~= nil then
			strokeInst.Thickness = originalThickness
		end
	end
	return node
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

	local function clamp(value: number): number
		if value < min then
			return min
		elseif value > max then
			return max
		end
		return value
	end

	local field = ctx.field(name, props.value)
	local rawValue = field.value
	local initialValue: number = if Js.isNullish(rawValue) then min else (tonumber(rawValue) or min)
	local currentValue = clamp(math.floor(initialValue + 0.5))
	local atMin = currentValue <= min
	local atMax = currentValue >= max

	local minus = P.button(theme, ctx, {
		name = "StepperMinus",
		label = "−",
		variant = "secondary",
		width = hitHeight,
		disabled = disabled or atMin,
		onPress = function()
			if disabled then
				return
			end
			local nextValue = clamp(currentValue - 1)
			if nextValue ~= currentValue then
				field.setValue(nextValue)
			end
		end,
	})
	focusRing(theme, minus, disabled or atMin)

	local plus = P.button(theme, ctx, {
		name = "StepperPlus",
		label = "+",
		variant = "secondary",
		width = hitHeight,
		disabled = disabled or atMax,
		onPress = function()
			if disabled then
				return
			end
			local nextValue = clamp(currentValue + 1)
			if nextValue ~= currentValue then
				field.setValue(nextValue)
			end
		end,
	})
	focusRing(theme, plus, disabled or atMax)

	local label = P.text(theme, {
		name = "Label",
		text = name,
		role = "heading",
		size = "sm",
		color = theme.color.text,
	})

	local valueLabel = P.text(theme, {
		name = "ValueLabel",
		text = tostring(currentValue),
		role = "mono",
		size = "md",
		color = theme.color.text,
		align = "center",
	})
	valueLabel.props.Size = UDim2.new(1, -(hitHeight * 2 + theme.space.sm * 2), 0, hitHeight)
	valueLabel.props.AutomaticSize = Enum.AutomaticSize.None
	valueLabel.props.TextYAlignment = Enum.TextYAlignment.Center
	if disabled then
		valueLabel.props.TextTransparency = 0.45
	end

	local row = P.stack(theme, {
		name = "StepperRow",
		direction = "row",
		gap = theme.space.sm,
		align = "center",
	}, { minus, valueLabel, plus })

	return P.stack(theme, {
		name = "Stepper",
		direction = "column",
		gap = theme.space.xs,
	}, { label, row })
end

return {
	name = "Stepper",
	description = "Minus/plus number stepper for small integer choices; bind value to a $variable.",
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
			description = "Minimum allowed value.",
		},
		{
			"max",
			{ type = "number" },
			required = true,
			description = "Maximum allowed value.",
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
