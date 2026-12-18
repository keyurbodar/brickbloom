--!strict
-- Select: game-style dropdown with a trigger button and a panel of SelectItem options.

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

local function readOptions(items: any): { { value: string, label: string } }
	local options: { { value: string, label: string } } = {}
	if type(items) ~= "table" or items == Js.null then
		return options
	end
	local list: { any } = {}
	if Js.isArray(items) or #items > 0 then
		for _, item in items do
			table.insert(list, item)
		end
	else
		table.insert(list, items)
	end
	for _, item in list do
		if type(item) == "table" and item ~= Js.null then
			local source = item.props
			if type(source) ~= "table" or source == Js.null then
				source = item
			end
			local value = source.value
			local label = source.label
			if (value == nil or value == Js.null) and label ~= nil and label ~= Js.null then
				value = label
			end
			if label == nil or label == Js.null then
				label = value
			end
			if value ~= nil and value ~= Js.null then
				table.insert(options, {
					value = tostring(value),
					label = tostring(if label ~= nil then label else value),
				})
			end
		end
	end
	return options
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local name = if props.name ~= nil and props.name ~= Js.null then tostring(props.name) else ""
	local disabled = ctx.isStreaming == true
	local field = ctx.field(name, props.value)
	local rawValue = field.value
	local selectedValue = if Js.isNullish(rawValue) then "" else tostring(rawValue)

	local options = readOptions(props.items)
	local selectedLabel: string? = nil
	for _, option in options do
		if option.value == selectedValue then
			selectedLabel = option.label
			break
		end
	end
	local currentLabel = if selectedLabel ~= nil
		then selectedLabel
		elseif selectedValue ~= "" then selectedValue
		else "Select..."

	local openState = ctx.state("open", false)
	local menuOpen = openState == true and not disabled

	local function isMenuOpen(): boolean
		local value = ctx.state("open", false)
		return value == true
	end

	local trigger = P.button(theme, ctx, {
		name = "SelectTrigger",
		label = currentLabel,
		variant = "secondary",
		disabled = disabled,
		onPress = function()
			if disabled then
				return
			end
			local _, setOpen = ctx.state("open", false)
			setOpen(not isMenuOpen())
		end,
	})
	focusRing(theme, trigger, disabled)

	local children: { any } = { trigger }

	if menuOpen then
		local optionButtons: { any } = {}
		for _, option in options do
			local optionValue = option.value
			local button = P.button(theme, ctx, {
				name = "SelectOption:" .. optionValue,
				label = option.label,
				variant = if optionValue == selectedValue then "primary" else "secondary",
				size = "sm",
				disabled = disabled,
				onPress = function()
					if disabled then
						return
					end
					field.setValue(optionValue)
					local _, setOpen = ctx.state("open", false)
					setOpen(false)
				end,
			})
			table.insert(optionButtons, focusRing(theme, button, disabled))
		end
		local listStack = P.stack(theme, {
			name = "SelectListStack",
			direction = "column",
			gap = theme.space.xs,
		}, optionButtons)
		local listPanel = P.panel(theme, {
			name = "SelectList",
			padding = theme.space.xs,
			radius = theme.radius.md,
			zIndex = 20,
			shadow = true,
		}, listStack)
		table.insert(children, listPanel)
	end

	return P.stack(theme, {
		name = "Select",
		direction = "column",
		gap = theme.space.xs,
	}, children)
end

return {
	name = "Select",
	description = "Dropdown picker with SelectItem options; bind value to a $variable for two-way binding.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Field name used in form state.",
		},
		{
			"items",
			Js.ordered({
				type = "array",
				items = { ["$ref"] = "#/$defs/SelectItem" },
			}, { "type", "items" }),
			required = true,
			description = "Selectable options.",
		},
		{
			"value",
			{ type = "string" },
			reactive = true,
			description = "Selected option value; pass a $variable to bind it two-way.",
		},
	},
	component = component,
}
