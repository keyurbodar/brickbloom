--!strict
-- Panel: root titled game window with a header, tone accent bar and scrollable content.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local Contrast = require("../themes/contrast")
local Skeleton = require("../render/skeleton")

local CHILD_COMPONENTS = {
	"Panel",
	"Stack",
	"Card",
	"Grid",
	"Tabs",
	"Tab",
	"Divider",
	"Text",
	"Title",
	"Tag",
	"Callout",
	"Metric",
	"ItemTile",
	"Shop",
	"Dialogue",
	"Choice",
	"Quest",
	"Objective",
	"Reward",
	"StatBar",
	"Leaderboard",
	"Confirm",
	"Countdown",
	"Button",
	"Buttons",
	"Form",
	"Input",
	"Select",
	"SelectItem",
	"Toggle",
	"Slider",
	"Stepper",
	"Table",
	"Col",
	"BarChart",
	"LineChart",
	"Series",
	"Progress",
}

local COMPONENT_ENUM = {
	"neutral",
	"primary",
	"success",
	"warning",
	"danger",
	"info",
	"common",
	"uncommon",
	"rare",
	"epic",
	"legendary",
	"mythic",
}

local function childUnion(): any
	local options = {}
	for _, name in CHILD_COMPONENTS do
		table.insert(options, { ["$ref"] = "#/$defs/" .. name })
	end
	return options
end

local function readAxis(vp: any, axis: string): number?
	if vp == nil then
		return nil
	end
	local ok, value = pcall(function()
		return vp[axis]
	end)
	if ok and type(value) == "number" then
		return value
	end
	ok, value = pcall(function()
		return vp[string.lower(axis)]
	end)
	if ok and type(value) == "number" then
		return value
	end
	ok, value = pcall(function()
		return vp[string.lower(axis) == "x" and "width" or "height"]
	end)
	if ok and type(value) == "number" then
		return value
	end
	return nil
end

local function viewportSize(ctx: any): (number, number)
	local vp = if ctx ~= nil and ctx.platform ~= nil then ctx.platform.viewport else nil
	local width = readAxis(vp, "X")
	local height = readAxis(vp, "Y")
	if width == nil or width <= 0 then
		width = 1280
	end
	if height == nil or height <= 0 then
		height = 720
	end
	return width :: number, height :: number
end

local function resolveTone(theme: any, raw: any): (string?, any)
	if type(raw) == "string" and raw ~= "" then
		local tone = theme.tone[raw]
		if tone ~= nil then
			return raw, tone
		end
	end
	return nil, nil
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local title = if not Js.isNullish(props.title) then tostring(props.title) else ""
	local subtitle = if not Js.isNullish(props.subtitle) then tostring(props.subtitle) else ""
	local icon = if not Js.isNullish(props.icon) then tostring(props.icon) else ""
	local toneName, tone = resolveTone(theme, props.tone)
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local closeSize = if touch then 48 else 44

	local headerChildren: { any } = {}
	if icon ~= "" then
		table.insert(
			headerChildren,
			P.icon(theme, {
				name = "PanelIcon",
				glyph = icon,
				size = "xl",
				color = if tone ~= nil then P.ink(theme, tone, nil, true) else theme.color.text,
			})
		)
	end
	local titleNodes: { any } = {
		P.text(theme, {
			name = "PanelTitle",
			text = title,
			role = "display",
			size = "xl",
			color = theme.color.text,
		}),
	}
	if subtitle ~= "" then
		table.insert(
			titleNodes,
			P.text(theme, {
				name = "PanelSubtitle",
				text = subtitle,
				role = "body",
				size = "sm",
				color = theme.color.textMuted,
			})
		)
	end
	local titleStack = P.stack(theme, {
		name = "PanelTitles",
		direction = "column",
		gap = theme.space.xs,
		size = UDim2.new(0, 0, 0, 0),
		automaticSize = Enum.AutomaticSize.Y,
	}, titleNodes)
	table.insert(titleStack.children, V.h("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }))
	table.insert(headerChildren, titleStack)
	table.insert(
		headerChildren,
		V.h("Frame", {
			Name = "CloseAffordance",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(closeSize, closeSize),
			Active = false,
			LayoutOrder = 99,
		})
	)
	local header = P.stack(theme, {
		name = "PanelHeader",
		direction = "horizontal",
		gap = theme.space.md,
		align = "center",
	}, headerChildren)

	local bodyNodes: { any } = {}
	if toneName ~= nil and tone ~= nil then
		local accentProps: { [string]: any } = {
			Name = "AccentBar",
			BackgroundColor3 = tone.fill,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, math.max(theme.stroke.thick, theme.space.xs)),
			Active = false,
		}
		accentProps.Enter = P.enter(theme).Enter
		table.insert(
			bodyNodes,
			V.h("Frame", accentProps, {
				V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
			})
		)
	end
	table.insert(bodyNodes, header)
	table.insert(bodyNodes, P.divider(theme))

	local _, viewportHeight = viewportSize(ctx)
	local maxScrollHeight = math.max(160, math.floor(viewportHeight * 0.68))
	local renderedChildren = ctx.renderList(props.children, ctx.scope)
	-- While the answer streams, a calm placeholder block sits under the content so the panel
	-- reads as "filling in"; a shorter line joins it when two or more named pieces are still
	-- missing. Both stay mounted for the whole stream and only toggle Visible (hidden children
	-- take no space in a list layout), so they never flicker in and out as statements land.
	if ctx.isStreaming then
		local pending = math.min(tonumber(ctx.pending) or 0, 2)
		for index = 1, 2 do
			local hint = if index == 1
				then { kind = "block", height = 56 }
				else { kind = "line", height = 14, width = UDim.new(0.6, 0) }
			local placeholder = Skeleton.vnode(theme, hint :: any)
			local placeholderProps = placeholder.props :: { [string]: any }
			placeholder.key = "pending" .. tostring(index)
			placeholderProps.Key = placeholder.key
			placeholderProps.LayoutOrder = 10000 + index
			placeholderProps.Visible = index == 1 or pending >= 2
			table.insert(renderedChildren, placeholder)
		end
	end
	local contentStack = P.stack(theme, {
		name = "PanelContent",
		direction = "column",
		gap = theme.space.md,
		size = UDim2.new(1, -theme.space.sm, 0, 0),
		padding = { bottom = theme.space.sm, right = theme.space.xs } :: any,
	}, renderedChildren)
	local scroll = V.h("ScrollingFrame", {
		Name = "PanelScroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = theme.space.sm,
		ScrollBarImageColor3 = theme.color.textMuted,
		ScrollBarImageTransparency = 0.35,
		ElasticBehavior = Enum.ElasticBehavior.Never,
		ClipsDescendants = true,
		Active = true,
	}, {
		V.h("UISizeConstraint", { MaxSize = Vector2.new(100000, maxScrollHeight) }),
		contentStack,
	})
	table.insert(bodyNodes, scroll)

	-- The server's full answer to the last game action, pinned under the content so it is
	-- visible even when the panel is scrolled. Same shape as a compact Callout.
	local getActionNote = ctx.actionNote
	local note = if type(getActionNote) == "function" then (getActionNote :: any)() else nil
	if note ~= nil then
		local ok = note.status == "ok"
		local noteTone = if ok then theme.tone.success else theme.tone.danger
		local row = P.stack(theme, {
			name = "ActionNoteRow",
			direction = "horizontal",
			gap = theme.space.sm,
			align = "center",
		}, {
			P.icon(theme, {
				name = "ActionNoteIcon",
				icon = if ok then "check" else "warning",
				size = "md",
				color = P.ink(theme, noteTone, Contrast.over(noteTone.fill, 0.18, theme.color.surface), true),
			}),
			(function()
				local text = P.text(theme, {
					name = "ActionNoteText",
					text = note.message :: string?,
					role = "body",
					size = "sm",
					color = theme.color.text,
					wrap = true,
					layoutSize = UDim2.new(0, 0, 0, 0),
				})
				text.children = { V.h("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }) }
				return text
			end)(),
		})
		local notePanel = P.panel(theme, {
			name = "ActionNote",
			fill = noteTone.fill,
			stroke = noteTone.stroke,
			strokeThickness = theme.stroke.thin,
			radius = theme.radius.sm,
			padding = theme.space.sm,
			transparency = 0.82,
			shadow = false,
			automaticSize = Enum.AutomaticSize.Y,
		}, row)
		-- Keyed by token so a new verdict replaces the old note with a fresh entrance.
		notePanel.key = "actionNote" .. tostring(note.token)
		notePanel.props.Key = notePanel.key
		notePanel.props.Enter = P.enter(theme).Enter
		table.insert(bodyNodes, notePanel)
	end

	local body = P.stack(theme, {
		name = "PanelLayout",
		direction = "column",
		gap = theme.space.md,
	}, bodyNodes)

	return P.panel(theme, {
		name = "Panel",
		fill = theme.color.surface,
		tone = toneName,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.lg,
		padding = theme.space.lg,
		automaticSize = Enum.AutomaticSize.Y,
	}, body)
end

return {
	name = "Panel",
	description = "Root game window with a title bar, optional icon and subtitle, and scrollable content.",
	props = {
		{
			"title",
			{ type = "string" },
			required = true,
			description = "Window title shown in the display font.",
		},
		{
			"children",
			{
				type = "array",
				items = { anyOf = Js.array(childUnion()) },
			},
			required = true,
			description = "Stacked panel content; every component in the answer lives inside the one root Panel.",
		},
		{
			"subtitle",
			{ type = "string" },
			description = "Short secondary line under the title.",
		},
		{
			"icon",
			{ type = "string" },
			description = "Emoji or glyph shown beside the title.",
		},
		{
			"tone",
			Js.ordered({ type = "string", enum = Js.array(COMPONENT_ENUM) }, { "type", "enum" }),
			description = "Accent tone for the title bar or frame highlight.",
		},
	},
	component = component,
}
