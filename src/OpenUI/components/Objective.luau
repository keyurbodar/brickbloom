--!strict
-- Objective: a quest checklist item with optional numeric progress.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local TextUtil = require("./text-util")

local function stringProp(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

local function optionalNumber(value: any): number?
	if value == nil or value == Js.null then
		return nil
	end
	return TextUtil.finiteNumber(value)
end

local function formatNumber(value: number): string
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return tostring(value)
end

local function escapeRich(text: string): string
	local escaped = string.gsub(text, "[<>&]", {
		["<"] = "&lt;",
		[">"] = "&gt;",
		["&"] = "&amp;",
	})
	return escaped
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local text = stringProp(props.text)
	local progress = optionalNumber(props.progress)
	local goal = optionalNumber(props.goal)

	local done = props.done == true
	if progress ~= nil and goal ~= nil and goal > 0 and progress >= goal then
		done = true
	end

	local successTone = theme.tone.success or theme.tone.primary or theme.tone.neutral
	local primaryTone = theme.tone.primary or theme.tone.success or theme.tone.neutral
	local activeTone = if done then successTone else primaryTone

	-- Done: a check in the success tone. Open: an empty ring the same size, so text never shifts.
	local markSize = theme.text.lg
	local check = if done
		then P.icon(theme, {
			name = "Check",
			icon = "check",
			size = markSize,
			color = P.ink(theme, successTone, nil, true),
		})
		else V.h("Frame", {
			Name = "Check",
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(markSize, markSize),
		}, {
			V.h("Frame", {
				Name = "Ring",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.72, 0.72),
				BackgroundTransparency = 1,
			}, {
				V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
				V.h("UIStroke", {
					Color = theme.color.textMuted,
					Thickness = math.max(1.5, markSize / 12),
				}),
			}),
		})

	local textNode = P.text(theme, {
		name = "Text",
		text = if done then "<s>" .. escapeRich(text) .. "</s>" else text,
		rich = done,
		role = "body",
		size = "md",
		color = if done then theme.color.textMuted else theme.color.text,
		wrap = true,
		layoutSize = UDim2.new(1, 0, 0, 0),
	})

	local bodyChildren: { any } = { textNode }
	if progress ~= nil and goal ~= nil then
		local current = progress
		local target = goal
		local fraction = 0
		if target > 0 then
			local ratio = current / target
			if ratio == ratio then
				fraction = math.clamp(ratio, 0, 1)
			end
		end
		local barHeight = theme.stroke.thick + theme.stroke.thin

		local progressText = P.text(theme, {
			name = "ProgressText",
			text = formatNumber(current) .. "/" .. formatNumber(target),
			role = "body",
			size = "xs",
			color = theme.color.textMuted,
			wrap = false,
			layoutSize = UDim2.new(1, 0, 0, 0),
		})

		local fill = V.h("Frame", {
			Name = "ProgressFill",
			BackgroundColor3 = activeTone.fill,
			BackgroundTransparency = 0,
			BorderSizePixel = 0,
			Size = UDim2.new(fraction, 0, 1, 0),
			Active = false,
			ZIndex = 2,
		}, {
			V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
		})

		local track = V.h("Frame", {
			Name = "ProgressTrack",
			BackgroundColor3 = theme.color.surfaceSunken,
			BackgroundTransparency = 0,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, barHeight),
			Active = false,
			ClipsDescendants = true,
			Enter = P.enter(theme).Enter,
		}, {
			V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
			V.h("UIStroke", {
				Color = theme.color.border,
				Thickness = theme.stroke.thin,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
			fill,
		})

		local progressStack = P.stack(theme, {
			name = "Progress",
			direction = "column",
			gap = theme.space.xs,
			size = UDim2.new(1, 0, 0, 0),
		}, {
			progressText,
			track,
		})
		table.insert(bodyChildren, progressStack)
	end

	local body = P.stack(theme, {
		name = "Body",
		direction = "column",
		gap = theme.space.xs,
		size = UDim2.new(1, -(theme.text.lg + theme.space.sm), 0, 0),
	}, bodyChildren)

	local root = P.stack(theme, {
		name = "Objective",
		direction = "horizontal",
		gap = theme.space.sm,
		align = "top",
		size = UDim2.new(1, 0, 0, 0),
	}, {
		check,
		body,
	})
	root.props = root.props or {}
	root.props.Enter = P.enter(theme).Enter
	return root
end

return {
	name = "Objective",
	description = "One quest objective with an optional done flag or numeric progress.",
	props = {
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Objective text.",
		},
		{
			"done",
			{ type = "boolean" },
			description = "True when this objective is already complete.",
		},
		{
			"progress",
			{ type = "number" },
			description = "Current progress amount toward goal.",
		},
		{
			"goal",
			{ type = "number" },
			description = "Target amount needed for this objective.",
		},
	},
	component = component,
}
