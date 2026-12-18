--!strict
-- Shop: titled shop panel with a balance pill and a responsive grid of ItemTiles.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local Layout = require("./layout")
local TextUtil = require("./text-util")
local ItemTile = require("./ItemTile")

local CURRENCY_GLYPHS: { [string]: string } = {
	coins = "🪙",
	gems = "💎",
	robux = "R$",
}

local function formatNumber(value: any): string
	local amount = TextUtil.finiteNumber(value) or 0
	local rounded = math.floor(amount + 0.5)
	local sign = if rounded < 0 then "-" else ""
	local digits = tostring(math.abs(rounded))
	local formatted = string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")
	formatted = string.gsub(string.reverse(formatted), "^,", "")
	return sign .. formatted
end

local function currencyGlyph(currency: any): string
	local key = if type(currency) == "string" and currency ~= "" then currency else "coins"
	return CURRENCY_GLYPHS[key] or CURRENCY_GLYPHS.coins
end

local function currencyTone(currency: any): string
	if currency == "gems" then
		return "gems"
	elseif currency == "robux" then
		return "legendary"
	end
	return "coins"
end

local function priceLabel(amount: any, currency: any): string
	local glyph = currencyGlyph(currency)
	if glyph == "R$" then
		return "R$ " .. formatNumber(amount)
	end
	return glyph .. " " .. formatNumber(amount)
end

-- Narrowest tile that still fits an icon, a two-line name, a price and a Buy button.
local MIN_TILE_WIDTH = 136

local function columnsFor(innerWidth: number, gap: number): number
	return math.clamp(math.floor((innerWidth + gap) / (MIN_TILE_WIDTH + gap)), 1, 4)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local gap = theme.space.md
	-- Inside this Shop's own padding.
	local innerWidth = Layout.contentWidth(ctx, theme) - theme.space.lg * 2
	local columns = columnsFor(innerWidth, gap)
	local tileWidth = (innerWidth - gap * (columns - 1)) / columns
	local title = if not Js.isNullish(props.title) then tostring(props.title) else ""
	local currency = if not Js.isNullish(props.currency) then tostring(props.currency) else "coins"

	local headerChildren: { any } = {}
	local titleNode = P.text(theme, {
		name = "ShopTitle",
		text = title,
		-- A section heading under the Panel's title, not a second page title.
		role = "display",
		size = "lg",
		color = theme.color.text,
	})
	local titleStack = P.stack(theme, {
		name = "ShopTitles",
		direction = "vertical",
		gap = theme.space.xs,
		size = UDim2.new(0, 0, 0, 0),
		automaticSize = Enum.AutomaticSize.Y,
	}, titleNode)
	table.insert(titleStack.children, V.h("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }))
	table.insert(headerChildren, titleStack)

	if not Js.isNullish(props.balance) then
		table.insert(
			headerChildren,
			P.badge(theme, {
				name = "BalancePill",
				text = if currencyGlyph(currency) == "R$"
					then priceLabel(props.balance, currency)
					else formatNumber(props.balance),
				glyph = if currencyGlyph(currency) == "R$" then nil else currencyGlyph(currency),
				tone = currencyTone(currency),
				zIndex = 3,
			})
		)
	end

	local header = P.stack(theme, {
		name = "ShopHeader",
		direction = "horizontal",
		gap = theme.space.md,
		align = "center",
	}, headerChildren)

	local rawItems = props.items
	if type(rawItems) == "table" then
		for _, item in rawItems do
			if
				type(item) == "table"
				and item.type == "element"
				and item.typeName == "ItemTile"
				and type(item.props) == "table"
				and Js.isNullish(item.props.currency)
			then
				item.props.currency = currency
			end
		end
	end
	local tileScope = Layout.scopeWithWidth(ctx, tileWidth)
	tileScope.currency = currency
	tileScope.gridCell = true
	local items = ctx.renderList(rawItems, tileScope)
	local tileHeight = ItemTile.heightFor(theme, touch)
	local gridProps: { [string]: any } = {
		Name = "ItemGrid",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ClipsDescendants = false,
		Active = false,
	}
	gridProps.Enter = P.enter(theme).Enter
	local grid = V.h("Frame", gridProps, {
		V.h("UIGridLayout", {
			Name = "GridLayout",
			CellSize = UDim2.new(1 / columns, -(gap * (columns - 1)) / columns, 0, tileHeight),
			CellPadding = UDim2.fromOffset(gap, gap),
			FillDirection = Enum.FillDirection.Horizontal,
			FillDirectionMaxCells = columns,
			StartCorner = Enum.StartCorner.TopLeft,
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Left,
			VerticalAlignment = Enum.VerticalAlignment.Top,
		}),
		items,
	})

	return P.panel(
		theme,
		{
			name = "Shop",
			fill = theme.color.surface,
			stroke = theme.color.border,
			strokeThickness = theme.stroke.thin,
			radius = theme.radius.lg,
			padding = theme.space.lg,
		},
		P.stack(theme, {
			name = "ShopLayout",
			direction = "vertical",
			gap = theme.space.md,
		}, {
			header,
			P.divider(theme),
			grid,
		})
	)
end

return {
	name = "Shop",
	description = "Shop section that wraps ItemTiles with a title, balance and currency; use for anything sold.",
	props = {
		{
			"title",
			{ type = "string" },
			required = true,
			description = "Shop or stall name.",
		},
		{
			"items",
			{ type = "array", items = { ["$ref"] = "#/$defs/ItemTile" } },
			required = true,
			description = "ItemTiles for sale in this shop (max 6 per Grid on mobile).",
		},
		{
			"balance",
			{ type = "number" },
			description = "Player's current balance in the shop currency.",
		},
		{
			"currency",
			Js.ordered(
				{ type = "string", enum = Js.array({ "coins", "gems", "robux" }) },
				{ "type", "enum" }
			),
			description = "Default currency for the shop and its ItemTiles.",
		},
	},
	component = component,
}
