--!strict
-- Tabs: chunky tab strip that switches between Tab pages using local UI state.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local Layout = require("./layout")

local MIN_TAB_WIDTH = 88
local SCROLL_TAB_WIDTH = 112

local function readTab(item: any): { label: string, children: any }?
	if type(item) ~= "table" or item == Js.null then
		return nil
	end
	local elProps = item.props
	if type(elProps) ~= "table" or elProps == Js.null then
		elProps = item
	end
	local label = if not Js.isNullish(elProps.label) then tostring(elProps.label) else ""
	return {
		label = label,
		children = elProps.children,
	}
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local tabs: { { label: string, children: any } } = {}
	local raw = props.tabs
	if type(raw) == "table" and raw ~= Js.null then
		for _, item in raw do
			local info = readTab(item)
			if info ~= nil then
				table.insert(tabs, info)
			end
		end
	end

	local selectedRaw, setSelected = ctx.state("tab", 1)
	local selected = math.floor(tonumber(selectedRaw) or 1)
	if selected < 1 then
		selected = 1
	end
	if #tabs > 0 and selected > #tabs then
		selected = #tabs
	end

	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local height = if touch then 48 else 44
	local count = math.max(1, #tabs)
	local gap = theme.space.sm
	-- Equal tabs while each keeps a readable width; past that the strip scrolls sideways.
	local available = Layout.contentWidth(ctx, theme)
	local scrolls = count * MIN_TAB_WIDTH + gap * (count - 1) > available
	local tabWidth = if scrolls
		then UDim2.fromOffset(SCROLL_TAB_WIDTH, height)
		else UDim2.new(1 / count, -(gap * (count - 1)) / count, 0, height)
	local buttons: { any } = {}
	local disabled = ctx.isStreaming == true
	for index, tab in tabs do
		local isSelected = index == selected
		table.insert(
			buttons,
			P.button(theme, ctx, {
				name = "TabButton" .. tostring(index),
				label = tab.label,
				variant = if isSelected then "primary" else "secondary",
				size = "md",
				width = tabWidth,
				disabled = disabled,
				layoutOrder = index,
				onPress = function()
					if disabled then
						return
					end
					setSelected(index)
				end,
			})
		)
	end
	local strip = P.stack(theme, {
		name = "TabStrip",
		direction = "horizontal",
		gap = gap,
		align = "center",
	}, buttons)
	if scrolls then
		strip.props.Size = UDim2.fromOffset(0, height)
		strip.props.AutomaticSize = Enum.AutomaticSize.X
		strip = V.h("ScrollingFrame", {
			Name = "TabScroller",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, height + theme.space.sm),
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.X,
			ScrollingDirection = Enum.ScrollingDirection.X,
			ScrollBarThickness = theme.space.xs,
			ScrollBarImageColor3 = theme.color.textMuted,
			ScrollBarImageTransparency = 0.35,
			ElasticBehavior = Enum.ElasticBehavior.Never,
			ClipsDescendants = true,
			Active = true,
		}, { strip })
	end

	local active = tabs[selected]
	local contentChildren = if active ~= nil then ctx.renderList(active.children, ctx.scope) else {}
	local content = P.stack(theme, {
		name = "TabContent",
		direction = "column",
		gap = theme.space.md,
	}, contentChildren)
	content.key = "tab-" .. tostring(selected)
	content.props.Enter = P.enter(theme).Enter

	return P.stack(theme, {
		name = "Tabs",
		direction = "column",
		gap = theme.space.md,
	}, {
		strip,
		content,
	})
end

return {
	name = "Tabs",
	description = "Tabbed sections for switching between related game views or categories.",
	props = {
		{
			"tabs",
			{
				type = "array",
				items = { ["$ref"] = "#/$defs/Tab" },
			},
			required = true,
			description = "Tab pages in display order.",
		},
	},
	component = component,
}
