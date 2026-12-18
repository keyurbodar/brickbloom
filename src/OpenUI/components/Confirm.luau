--!strict
-- Confirm: confirmation dialog with a primary or danger confirm button and a ghost cancel.

local Js = require("../lang/js")
local P = require("./primitives")

local DANGER_WORDS = {
	"delete",
	"remove",
	"discard",
	"destroy",
	"reset",
	"sell",
	"abandon",
	"wipe",
	"overwrite",
	"permanent",
	"final",
	"transfer",
	"disband",
}

local function viewportWidth(ctx: any): number
	local vp = if ctx ~= nil and ctx.platform ~= nil then ctx.platform.viewport else nil
	if vp == nil then
		return 960
	end
	local ok, value = pcall(function()
		return vp.X
	end)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	ok, value = pcall(function()
		return vp.x
	end)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	ok, value = pcall(function()
		return vp.width
	end)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	return 960
end

local function isDangerous(title: string, text: string): boolean
	local combined = string.lower(title .. " " .. text)
	for _, word in DANGER_WORDS do
		if string.find(combined, word, 1, true) ~= nil then
			return true
		end
	end
	return false
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local title = if not Js.isNullish(props.title) then tostring(props.title) else ""
	local text = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local confirmAction = props.confirm
	if confirmAction == Js.null then
		confirmAction = nil
	end
	local cancelAction = props.cancel
	if cancelAction == Js.null then
		cancelAction = nil
	end
	local disabled = ctx.isStreaming == true
	local variant = if isDangerous(title, text) then "danger" else "primary"
	local height = if touch then 48 else 44
	local gap = theme.space.md

	local confirmButton = P.button(theme, ctx, {
		actionKey = "Confirm",
		name = "ConfirmButton",
		label = "Confirm",
		variant = variant,
		disabled = disabled,
		onPress = function()
			ctx.trigger("Confirm", confirmAction)
		end,
	})
	local cancelButton = P.button(theme, ctx, {
		actionKey = "Cancel",
		name = "CancelButton",
		label = "Cancel",
		variant = "ghost",
		disabled = disabled,
		onPress = function()
			ctx.trigger("Cancel", cancelAction)
		end,
	})

	local width = viewportWidth(ctx)
	local buttons: any
	if width <= 480 then
		buttons = P.stack(theme, {
			name = "ConfirmButtons",
			direction = "vertical",
			gap = gap,
			animated = false,
		}, { confirmButton, cancelButton })
	else
		local half = UDim2.new(0.5, -gap / 2, 0, height)
		confirmButton.props.Size = half
		cancelButton.props.Size = half
		buttons = P.stack(theme, {
			name = "ConfirmButtons",
			direction = "horizontal",
			gap = gap,
			align = "center",
			animated = false,
		}, { confirmButton, cancelButton })
	end

	return P.panel(
		theme,
		{
			name = "Confirm",
			fill = theme.color.surface,
			stroke = theme.color.border,
			strokeThickness = theme.stroke.thin,
			radius = theme.radius.lg,
			padding = theme.space.lg,
		},
		P.stack(theme, {
			name = "ConfirmLayout",
			direction = "vertical",
			gap = theme.space.md,
		}, {
			P.text(theme, {
				name = "ConfirmTitle",
				text = title,
				role = "display",
				size = "xl",
				color = theme.color.text,
				zIndex = 3,
			}),
			P.text(theme, {
				name = "ConfirmText",
				text = text,
				role = "body",
				size = "md",
				color = theme.color.textMuted,
				zIndex = 3,
			}),
			buttons,
		})
	)
end

return {
	name = "Confirm",
	description = "Confirmation dialog with confirm and optional cancel actions.",
	props = {
		{
			"title",
			{ type = "string" },
			required = true,
			description = "Confirmation heading.",
		},
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Short question or consequence text.",
		},
		{
			"confirm",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			required = true,
			description = "Action run when the player confirms.",
		},
		{
			"cancel",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			description = "Optional action run when the player cancels.",
		},
	},
	component = component,
}
