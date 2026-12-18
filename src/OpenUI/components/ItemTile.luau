--!strict
-- ItemTile: shop or inventory item tile with rarity colour, icon, price and buy action.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")
local TextUtil = require("./text-util")

local CURRENCY_GLYPHS: { [string]: string } = {
	coins = "🪙",
	gems = "💎",
	robux = "R$",
}

local GLOW_RARITIES = {
	epic = true,
	legendary = true,
	mythic = true,
}

local function initialOf(name: any): string
	local text = if not Js.isNullish(name) then tostring(name) else "?"
	if text == "" then
		return "?"
	end
	return TextUtil.firstChar(text)
end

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

local function priceLabel(amount: any, currency: any): string
	local glyph = currencyGlyph(currency)
	if glyph == "R$" then
		return "R$ " .. formatNumber(amount)
	end
	return glyph .. " " .. formatNumber(amount)
end

local function isAssetId(value: any): boolean
	return type(value) == "string" and string.match(value, "^rbxassetid://%d+") ~= nil
end

local function buildIconSlot(theme: any, props: any, tone: any, touch: boolean): any
	local side = theme.space.xl * 4 + (if touch then theme.space.sm else 0)
	local image = if type(props.image) == "string" then props.image else nil
	local icon = if type(props.icon) == "string" then props.icon else nil
	local content: any
	if image ~= nil and isAssetId(image) then
		content = V.h("ImageLabel", {
			Name = "ItemImage",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Image = image,
			Size = UDim2.fromScale(1, 1),
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 4,
		})
	else
		-- An image that failed to resolve falls back to the initial, not the emoji icon.
		local hasImage = image ~= nil and image ~= ""
		local glyph = if not hasImage and icon ~= nil and icon ~= "" then icon else initialOf(props.name)
		local glyphColor = P.ink(theme, tone, theme.color.surfaceSunken:Lerp(tone.fill, 0.18), true)
		local label: any
		if utf8.len(glyph) == 1 then
			label = P.text(theme, {
				name = "ItemInitial",
				text = glyph,
				role = "display",
				size = theme.text.xxl + theme.text.sm,
				color = glyphColor,
				align = "center",
				wrap = false,
				animated = false,
			})
		else
			label = P.icon(theme, {
				name = "ItemGlyph",
				glyph = glyph,
				size = theme.text.xxl + theme.text.sm,
				color = glyphColor,
				animated = false,
			})
		end
		content = P.stack(theme, {
			name = "ItemIconCenter",
			direction = "vertical",
			align = "center",
			justify = "center",
			size = UDim2.fromScale(1, 1),
			automaticSize = Enum.AutomaticSize.None,
			animated = false,
		}, label)
	end

	local tint = theme.color.surfaceSunken:Lerp(tone.fill, 0.18)
	return P.panel(theme, {
		name = "ItemIcon",
		fill = tint,
		stroke = tone.fill,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.md,
		padding = theme.space.sm,
		size = UDim2.fromOffset(side, side),
		automaticSize = Enum.AutomaticSize.None,
		gradient = false,
		shadow = false,
		clipsDescendants = true,
		zIndex = 2,
	}, content)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local touch = ctx.platform ~= nil and ctx.platform.touch == true
	local name = if not Js.isNullish(props.name) then tostring(props.name) else ""

	local rarity = if type(props.rarity) == "string" and props.rarity ~= "" then props.rarity else "common"
	local tone = theme.tone[rarity]
	if tone == nil then
		rarity = "common"
		tone = theme.tone.common or theme.tone.neutral
	end
	local epicPlus = GLOW_RARITIES[rarity] == true and tone.glow ~= nil

	local currency = props.currency
	if Js.isNullish(currency) then
		local scope = ctx.scope
		if type(scope) == "table" and not Js.isNullish(scope.currency) then
			currency = scope.currency
		end
	end
	if Js.isNullish(currency) then
		currency = "coins"
	end

	local stock: number? = nil
	if not Js.isNullish(props.stock) then
		stock = TextUtil.finiteNumber(props.stock)
	end

	local priceNode: any = nil
	if not Js.isNullish(props.price) then
		priceNode = P.text(theme, {
			name = "ItemPrice",
			text = priceLabel(props.price, currency),
			role = "display",
			size = "md",
			color = P.ink(theme, theme.tone.coins, nil, true),
			layoutSize = UDim2.new(1, 0, 0, 0),
			zIndex = 3,
		})
	end

	local badges: { any } = {
		P.badge(theme, {
			name = "RarityBadge",
			text = string.upper(rarity),
			tone = rarity,
			zIndex = 3,
		}),
	}
	if stock ~= nil then
		local stockText = if stock <= 0 then "Sold out" else "x" .. tostring(math.floor(stock)) .. " left"
		table.insert(
			badges,
			P.badge(theme, {
				name = "StockBadge",
				text = stockText,
				tone = if stock <= 3 then "warning" else "neutral",
				zIndex = 3,
			})
		)
	end

	local action = props.action
	if action == Js.null then
		action = nil
	end

	local actionNode: any
	if props.owned == true then
		actionNode = P.badge(theme, {
			name = "OwnedBadge",
			text = "Owned",
			tone = "success",
			zIndex = 3,
		})
	else
		local soldOut = stock ~= nil and stock <= 0
		actionNode = P.button(theme, ctx, {
			actionKey = "Buy " .. name,
			name = "BuyButton",
			label = "Buy",
			variant = "primary",
			disabled = ctx.isStreaming == true or soldOut,
			zIndex = 3,
			onPress = function()
				ctx.trigger("Buy " .. name, action)
			end,
		})
	end

	local gradient: any = nil
	if epicPlus then
		gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, tone.glow),
			ColorSequenceKeypoint.new(1, theme.color.surfaceAlt),
		})
	end

	local content: { any } = {
		P.stack(theme, {
			name = "IconRow",
			direction = "vertical",
			align = "center",
			gap = theme.space.xs,
			animated = false,
		}, buildIconSlot(theme, props, tone, touch)),
		P.stack(theme, {
			name = "BadgeRow",
			direction = "horizontal",
			gap = theme.space.xs,
			align = "center",
			wrap = true,
			animated = false,
		}, badges),
		P.text(theme, {
			name = "ItemName",
			text = name,
			role = "display",
			size = "lg",
			color = theme.color.text,
			zIndex = 3,
		}),
	}
	if priceNode ~= nil then
		table.insert(content, priceNode)
	end
	table.insert(content, actionNode)

	return P.panel(
		theme,
		{
			name = "ItemTile",
			fill = theme.color.surface,
			stroke = tone.fill,
			strokeThickness = if epicPlus then theme.stroke.thick else theme.stroke.thin,
			radius = theme.radius.md,
			padding = theme.space.md,
			gradient = gradient,
			zIndex = 1,
		},
		P.stack(theme, {
			name = "ItemTileContent",
			direction = "vertical",
			gap = theme.space.sm,
			animated = false,
		}, content)
	)
end

return {
	name = "ItemTile",
	description = "Shop or inventory item tile with name, price, rarity colour, icon or image, and buy action.",
	props = {
		{
			"name",
			{ type = "string" },
			required = true,
			description = "Item display name.",
		},
		{
			"price",
			{ type = "number" },
			description = "Price in the shop currency; omit if the game did not give a price.",
		},
		{
			"currency",
			Js.ordered(
				{ type = "string", enum = Js.array({ "coins", "gems", "robux" }) },
				{ "type", "enum" }
			),
			description = "Currency for the price; omit inside a Shop that sets it.",
		},
		{
			"rarity",
			Js.ordered({
				type = "string",
				enum = Js.array({ "common", "uncommon", "rare", "epic", "legendary", "mythic" }),
			}, { "type", "enum" }),
			description = "Rarity tier that sets the tile border and glow.",
		},
		{
			"image",
			{ type = "string" },
			description = "Roblox image asset id (rbxassetid://...); non-asset values show a placeholder.",
		},
		{
			"icon",
			{ type = "string" },
			description = "Emoji or glyph shown when there is no image.",
		},
		{
			"action",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			description = "Action run when the tile is bought or pressed, usually @ToAssistant.",
		},
		{
			"owned",
			{ type = "boolean" },
			description = "True when the player already owns the item.",
		},
		{
			"stock",
			{ type = "number" },
			description = "Remaining stock count; omit when stock is unlimited.",
		},
	},
	component = component,
}
