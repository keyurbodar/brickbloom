--!strict
-- Input: labelled single-line TextBox bound to a state field, with validation message.

local Js = require("../lang/js")
local Validation = require("../lang/utils/validation")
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
	local placeholder = if props.placeholder ~= nil and props.placeholder ~= Js.null
		then tostring(props.placeholder)
		else ""
	local disabled = ctx.isStreaming == true
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local hitHeight = if touch then 48 else 44

	local field = ctx.field(name, props.value)
	local initialValue = field.value
	if Js.isNullish(initialValue) then
		initialValue = ""
	else
		initialValue = tostring(initialValue)
	end

	local rules = Validation.parseStructuredRules(props.rules)
	local validationMessage: string? = nil
	if #rules > 0 then
		validationMessage = Validation.validate(initialValue, rules)
	end

	local latestText = initialValue
	local textBoxRef: any = nil

	local function commitText(text: any)
		local value = if type(text) == "string" then text else tostring(text or "")
		latestText = value
		if not disabled then
			field.setValue(value)
		end
	end

	local textBox = V.h("TextBox", {
		Name = "InputBox",
		Key = "input:" .. name,
		Size = UDim2.new(1, 0, 0, hitHeight),
		BackgroundColor3 = theme.color.surfaceSunken,
		BackgroundTransparency = if disabled then 0.35 else 0,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Text = initialValue,
		PlaceholderText = placeholder,
		PlaceholderColor3 = theme.color.textMuted,
		FontFace = theme.font.body,
		TextSize = theme.text.md,
		TextColor3 = theme.color.text,
		TextWrapped = false,
		MultiLine = false,
		ClearTextOnFocus = false,
		TextEditable = not disabled,
		Active = not disabled,
		Selectable = not disabled,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Ref = function(inst: any)
			textBoxRef = inst
		end,
		["Changed:Text"] = function(text: any)
			commitText(text)
		end,
		["@FocusLost"] = function(arg: any)
			local text = latestText
			if type(arg) == "string" then
				text = arg
			elseif textBoxRef ~= nil and textBoxRef.Text ~= nil then
				text = textBoxRef.Text
			end
			commitText(text)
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
			PaddingTop = UDim.new(0, theme.space.xs),
			PaddingBottom = UDim.new(0, theme.space.xs),
		}),
	})
	focusRing(theme, textBox, disabled)

	local label = P.text(theme, {
		name = "Label",
		text = name,
		role = "heading",
		size = "sm",
		color = theme.color.text,
	})

	local message = P.text(theme, {
		name = "ValidationMessage",
		text = validationMessage or "",
		role = "body",
		size = "xs",
		color = theme.tone.danger.fill,
	})
	message.props.Visible = validationMessage ~= nil

	return P.stack(theme, {
		name = "Input",
		direction = "column",
		gap = theme.space.xs,
	}, { label, textBox, message })
end

return {
	name = "Input",
	description = "Single-line text field; bind value to a $variable for two-way binding or use inside Form.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Field name used in form state.",
		},
		{
			"placeholder",
			{ type = "string" },
			description = "Hint text shown when the field is empty.",
		},
		{
			"value",
			{ type = "string" },
			reactive = true,
			description = "Initial text; pass a $variable to bind it two-way.",
		},
		{
			"rules",
			{ type = "object" },
			description = "Validation rules object: required, email, url, numeric, minLength, maxLength, min, max, pattern.",
		},
	},
	component = component,
}
