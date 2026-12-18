--!strict
-- Toggle: labelled chunky switch with an animated knob.

local Js = require("../lang/js")
local V = require("../render/vnode")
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
	local label = if props.label ~= nil and props.label ~= Js.null then tostring(props.label) else ""
	local disabled = ctx.isStreaming == true
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local hitHeight = if touch then 48 else 44
	local switchWidth = 56
	local switchHeight = 30
	local knobSize = 24
	local knobInset = 3

	local field = ctx.field(name, props.value)
	local isOn = field.value == true

	local function knobPosition(on: boolean): any
		local x = if on then switchWidth - knobSize - knobInset else knobInset
		return UDim2.fromOffset(x, knobInset)
	end

	local knobRef: any = nil
	local function animateKnob(on: boolean)
		local knob = knobRef
		if knob == nil then
			return
		end
		local position = knobPosition(on)
		local ok, tweenService = pcall(function()
			return game:GetService("TweenService")
		end)
		if ok and tweenService ~= nil then
			local okTween = pcall(function()
				local tween = tweenService:Create(knob, theme.motion.fast, { Position = position })
				tween:Play()
			end)
			if okTween then
				return
			end
		end
		local okSet = pcall(function()
			knob.Position = position
		end)
		if not okSet then
			return
		end
	end

	local labelText = P.text(theme, {
		name = "Label",
		text = label,
		role = "heading",
		size = "sm",
		color = theme.color.text,
	})
	labelText.props.Size = UDim2.new(1, -(switchWidth + theme.space.sm), 1, 0)
	labelText.props.AutomaticSize = Enum.AutomaticSize.None
	labelText.props.TextYAlignment = Enum.TextYAlignment.Center
	if disabled then
		labelText.props.TextTransparency = 0.45
	end

	local trackColor = if isOn then theme.tone.success.fill else theme.color.surfaceSunken
	local trackStroke = if isOn then theme.tone.success.stroke else theme.color.border
	local knobColor = if isOn then theme.tone.success.text else theme.color.text
	local knobStroke = if isOn then theme.tone.success.stroke else theme.color.border

	local switch = V.h("Frame", {
		Name = "Switch",
		Size = UDim2.fromOffset(switchWidth, switchHeight),
		BackgroundColor3 = trackColor,
		BackgroundTransparency = if disabled then 0.4 else 0,
		BorderSizePixel = 0,
		Active = false,
		ClipsDescendants = false,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
		V.h("UIStroke", {
			Color = trackStroke,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		V.h("Frame", {
			Name = "Knob",
			Size = UDim2.fromOffset(knobSize, knobSize),
			Position = knobPosition(isOn),
			BackgroundColor3 = knobColor,
			BackgroundTransparency = if disabled then 0.45 else 0,
			BorderSizePixel = 0,
			Active = false,
			Enter = {
				from = { Position = knobPosition(not isOn) },
				info = theme.motion.fast,
			},
			Ref = function(inst: any)
				knobRef = inst
			end,
		}, {
			V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
			V.h("UIStroke", {
				Color = knobStroke,
				Thickness = theme.stroke.thin,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		}),
	})

	local root = V.h("TextButton", {
		Name = "Toggle",
		Size = UDim2.new(1, 0, 0, hitHeight),
		BackgroundColor3 = theme.color.surfaceAlt,
		BackgroundTransparency = if disabled then 0.4 else 0,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		Active = not disabled,
		Selectable = not disabled,
		["@Activated"] = function()
			if disabled then
				return
			end
			local nextOn = not isOn
			field.setValue(nextOn)
			animateKnob(nextOn)
		end,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(0, theme.radius.md) }),
		V.h("UIStroke", {
			Color = theme.color.border,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		V.h("UIPadding", {
			PaddingLeft = UDim.new(0, theme.space.md),
			PaddingRight = UDim.new(0, theme.space.md),
			PaddingTop = UDim.new(0, 0),
			PaddingBottom = UDim.new(0, 0),
		}),
		V.h("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, theme.space.sm),
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		labelText,
		switch,
	})
	return focusRing(theme, root, disabled)
end

return {
	name = "Toggle",
	description = "Labelled on/off toggle switch; bind value to a $variable for two-way binding.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Field name used in form state.",
		},
		{
			"label",
			{ type = "string" },
			required = true,
			description = "Toggle label.",
		},
		{
			"value",
			{ type = "boolean" },
			reactive = true,
			description = "On/off state; pass a $variable to bind it two-way.",
		},
	},
	component = component,
}
