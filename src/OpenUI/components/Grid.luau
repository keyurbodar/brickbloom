--!strict
-- Grid: responsive tile grid built with UIGridLayout.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local ItemTile = require("./ItemTile")
local TextUtil = require("./text-util")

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

local function childUnion(): any
	local options = {}
	for _, name in CHILD_COMPONENTS do
		table.insert(options, { ["$ref"] = "#/$defs/" .. name })
	end
	return options
end

local function viewportWidth(ctx: any): number
	local vp = if ctx ~= nil and ctx.platform ~= nil then ctx.platform.viewport else nil
	if vp == nil then
		return 1280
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
	return 1280
end

local function resolveColumns(props: any, width: number): number
	local requested = 2
	local raw = props.columns
	local numeric = TextUtil.finiteNumber(raw)
	if numeric ~= nil and numeric >= 1 then
		requested = math.floor(numeric)
	end
	local columns = math.clamp(requested, 1, 8)
	if width <= 480 then
		columns = math.min(columns, 2)
	elseif width <= 720 then
		columns = math.min(columns, 3)
	end
	return math.max(1, columns)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local width = viewportWidth(ctx)
	local columns = resolveColumns(props, width)
	local gap = theme.space.sm
	local usableWidth = math.max(120, width - theme.space.lg * 2)
	local cellHeight = math.clamp(math.floor(usableWidth / columns * 0.8), 96, 168)
	-- ItemTiles need their full height or the Buy button falls out of the cell.
	-- Tiles without a Buy button or Owned badge (an inventory) drop that row.
	if type(props.children) == "table" then
		-- The tallest footer in the grid sets every cell, so rows line up.
		local tiles, footer = false, false :: string | boolean
		for _, child in props.children do
			if type(child) == "table" and child.typeName == "ItemTile" then
				tiles = true
				local own = ItemTile.footerOf(child.props)
				if own == "button" or (own == "badge" and footer ~= "button") then
					footer = own
				end
			end
		end
		if tiles then
			local touch = ctx.platform ~= nil and ctx.platform.touch == true
			cellHeight = math.max(cellHeight, ItemTile.heightFor(theme, touch, footer))
		end
	end
	-- Children fill fixed grid cells; tiles use this to pin their button to the bottom.
	local cellScope: { [string]: any } = {}
	if type(ctx.scope) == "table" then
		for key, value in ctx.scope do
			cellScope[key] = value
		end
	end
	cellScope.gridCell = true
	local children = ctx.renderList(props.children, cellScope)

	local propsHost: { [string]: any } = {
		Name = "Grid",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ClipsDescendants = false,
		Active = false,
	}
	propsHost.Enter = P.enter(theme).Enter

	return V.h("Frame", propsHost, {
		V.h("UIGridLayout", {
			Name = "GridLayout",
			CellSize = UDim2.new(1 / columns, -(gap * (columns - 1)) / columns, 0, cellHeight),
			CellPadding = UDim2.fromOffset(gap, gap),
			FillDirection = Enum.FillDirection.Horizontal,
			FillDirectionMaxCells = 0,
			StartCorner = Enum.StartCorner.TopLeft,
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Left,
			VerticalAlignment = Enum.VerticalAlignment.Top,
		}),
		children,
	})
end

return {
	name = "Grid",
	description = "Tile grid for shops, inventories and rewards; keep to six tiles or fewer on mobile.",
	props = {
		{
			"children",
			{
				type = "array",
				items = { anyOf = Js.array(childUnion()) },
			},
			required = true,
			description = "Components to place in grid cells.",
		},
		{
			"columns",
			{ type = "number" },
			description = "Number of tile columns per row (default 2; use 2-3 on phones).",
		},
	},
	component = component,
}
