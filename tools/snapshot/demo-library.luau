--!strict
-- Demo OpenUI component library for tools/snapshot.
-- Five simple components built on the shared primitives, so snapshot renders exercise
-- the real Session/Reconciler/themes/layout path without depending on a generated library.

local Js = require("../../src/OpenUI/lang/js")
local Library = require("../../src/OpenUI/lang/library")
local P = require("../../src/OpenUI/components/primitives")

local COMPONENT_NAMES = { "Panel", "Text", "Button", "ItemTile", "Stack" }

local function childUnion(): any
	local options: { any } = {}
	for _, name in COMPONENT_NAMES do
		table.insert(options, { ["$ref"] = "#/$defs/" .. name })
	end
	return options
end

local TONES = { "neutral", "primary", "success", "warning", "danger", "info" }
local RARITIES = { "common", "uncommon", "rare", "epic", "legendary", "mythic" }

local function textToneColor(theme: any, rawTone: any): any
	if type(rawTone) == "string" and rawTone ~= "" and rawTone ~= "neutral" then
		local tone = theme.tone[rawTone]
		if tone ~= nil then
			return tone.glow or tone.fill or theme.color.text
		end
	end
	return theme.color.text
end

local function formatNumber(value: any): string
	local amount = tonumber(value) or 0
	local rounded = math.floor(amount + 0.5)
	local sign = if rounded < 0 then "-" else ""
	local digits = tostring(math.abs(rounded))
	local formatted = string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")
	formatted = string.gsub(string.reverse(formatted), "^,", "")
	return sign .. formatted
end

local function currencyGlyph(currency: any): string
	if currency == "gems" then
		return "💎"
	elseif currency == "robux" then
		return "R$"
	end
	return "🪙"
end

-- Panel ---------------------------------------------------------------------

local function PanelComponent(props: any, ctx: any): any
	local theme = ctx.theme
	local title = if not Js.isNullish(props.title) then tostring(props.title) else ""
	local subtitle = if not Js.isNullish(props.subtitle) then tostring(props.subtitle) else ""
	local icon = if not Js.isNullish(props.icon) then tostring(props.icon) else ""
	local toneName: string? = nil
	if type(props.tone) == "string" and theme.tone[props.tone] ~= nil then
		toneName = props.tone
	end

	local heading = if icon ~= "" then icon .. "  " .. title else title
	local headerNodes: { any } = {
		P.text(theme, {
			name = "PanelTitle",
			text = heading,
			role = "display",
			size = "xl",
			color = theme.color.text,
		}),
	}
	if subtitle ~= "" then
		table.insert(
			headerNodes,
			P.text(theme, {
				name = "PanelSubtitle",
				text = subtitle,
				role = "body",
				size = "sm",
				color = theme.color.textMuted,
			})
		)
	end

	local children = ctx.renderList(props.children, ctx.scope)
	local header = P.stack(theme, {
		name = "PanelHeader",
		direction = "column",
		gap = theme.space.xs,
	}, headerNodes)
	local content = P.stack(theme, {
		name = "PanelContent",
		direction = "column",
		gap = theme.space.md,
	}, children)
	local body = P.stack(theme, {
		name = "PanelBody",
		direction = "column",
		gap = theme.space.md,
	}, { header, P.divider(theme), content })

	local node = P.panel(theme, {
		name = "Panel",
		fill = theme.color.surface,
		tone = toneName,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.lg,
		padding = theme.space.lg,
		automaticSize = Enum.AutomaticSize.Y,
		zIndex = 1,
	}, body)
	local margin = theme.space.md
	node.props.Position = UDim2.fromOffset(margin, margin)
	node.props.Size = UDim2.new(1, -margin * 2, 0, 0)
	return node
end

local panelDef = Library.defineComponent({
	name = "Panel",
	description = "Root window with a title, optional subtitle/icon and stacked content.",
	props = {
		{ "title", { type = "string" }, required = true },
		{
			"children",
			{ type = "array", items = { anyOf = Js.array(childUnion()) } },
			required = true,
		},
		{ "subtitle", { type = "string" } },
		{ "icon", { type = "string" } },
		{ "tone", Js.ordered({ type = "string", enum = Js.array(TONES) }, { "type", "enum" }) },
	},
	component = PanelComponent,
})

-- Text ----------------------------------------------------------------------

local function TextComponent(props: any, ctx: any): any
	local theme = ctx.theme
	local text = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local size = if type(props.size) == "string" then props.size else "md"
	return P.text(theme, {
		name = "Text",
		text = text,
		role = "body",
		size = size,
		color = textToneColor(theme, props.tone),
		wrap = true,
	})
end

local textDef = Library.defineComponent({
	name = "Text",
	description = "Body copy.",
	props = {
		{ "text", { type = "string" }, required = true },
		{
			"size",
			Js.ordered({ type = "string", enum = Js.array({ "sm", "md", "lg" }) }, { "type", "enum" }),
		},
		{ "tone", Js.ordered({ type = "string", enum = Js.array(TONES) }, { "type", "enum" }) },
	},
	component = TextComponent,
})

-- Button --------------------------------------------------------------------

local function ButtonComponent(props: any, ctx: any): any
	local label = if not Js.isNullish(props.label) then tostring(props.label) else ""
	local variant = if type(props.variant) == "string" then props.variant else "primary"
	local disabled = ctx.isStreaming == true
	local action = props.action
	if action == Js.null then
		action = nil
	end
	return P.button(ctx.theme, ctx, {
		name = "Button",
		label = label,
		variant = variant,
		disabled = disabled,
		onPress = function()
			if disabled then
				return
			end
			ctx.trigger(label, action)
		end,
	})
end

local buttonDef = Library.defineComponent({
	name = "Button",
	description = "Tall pressable button.",
	props = {
		{ "label", { type = "string" }, required = true },
		{ "action", { ["$ref"] = "#/$defs/ActionExpression" } },
		{
			"variant",
			Js.ordered({ type = "string", enum = Js.array({ "primary", "secondary", "ghost", "danger" }) }, {
				"type",
				"enum",
			}),
		},
	},
	component = ButtonComponent,
})

-- ItemTile ------------------------------------------------------------------

local function ItemTileComponent(props: any, ctx: any): any
	local theme = ctx.theme
	local name = if not Js.isNullish(props.name) then tostring(props.name) else ""
	local rarity = if type(props.rarity) == "string" and theme.tone[props.rarity] ~= nil
		then props.rarity
		else "common"
	local tone = theme.tone[rarity] or theme.tone.common or theme.tone.neutral
	local glyph = if type(props.icon) == "string" and props.icon ~= ""
		then props.icon
		elseif name ~= "" then string.upper(string.sub(name, 1, 1))
		else "?"

	local nodes: { any } = {
		P.icon(theme, {
			name = "ItemIcon",
			glyph = glyph,
			size = theme.text.xxl,
			color = tone.glow or tone.fill or theme.color.text,
		}),
		P.text(theme, {
			name = "ItemName",
			text = name,
			role = "display",
			size = "lg",
			color = theme.color.text,
		}),
		P.text(theme, {
			name = "ItemRarity",
			text = string.upper(rarity),
			role = "mono",
			size = "sm",
			color = tone.glow or tone.fill or theme.color.text,
		}),
	}
	if not Js.isNullish(props.price) then
		local currency = if type(props.currency) == "string" then props.currency else "coins"
		local priceText = if currency == "robux"
			then "R$ " .. formatNumber(props.price)
			else currencyGlyph(currency) .. " " .. formatNumber(props.price)
		table.insert(
			nodes,
			P.text(theme, {
				name = "ItemPrice",
				text = priceText,
				role = "display",
				size = "md",
				color = theme.tone.coins and theme.tone.coins.fill or theme.color.text,
			})
		)
	end

	local content = P.stack(theme, {
		name = "ItemTileContent",
		direction = "column",
		gap = theme.space.xs,
		animated = false,
	}, nodes)
	return P.panel(theme, {
		name = "ItemTile",
		fill = theme.color.surfaceAlt,
		stroke = tone.fill,
		strokeThickness = theme.stroke.thin,
		radius = theme.radius.md,
		padding = theme.space.md,
		gradient = false,
		shadow = false,
		zIndex = 1,
	}, content)
end

local itemTileDef = Library.defineComponent({
	name = "ItemTile",
	description = "Item card with rarity, icon and price.",
	props = {
		{ "name", { type = "string" }, required = true },
		{ "price", { type = "number" } },
		{
			"currency",
			Js.ordered(
				{ type = "string", enum = Js.array({ "coins", "gems", "robux" }) },
				{ "type", "enum" }
			),
		},
		{ "rarity", Js.ordered({ type = "string", enum = Js.array(RARITIES) }, { "type", "enum" }) },
		{ "icon", { type = "string" } },
	},
	component = ItemTileComponent,
})

-- Stack ---------------------------------------------------------------------

local function StackComponent(props: any, ctx: any): any
	local direction = if props.direction == "row" or props.direction == "horizontal" then "row" else "column"
	return P.stack(ctx.theme, {
		name = "Stack",
		direction = direction,
		gap = ctx.theme.space.md,
	}, ctx.renderList(props.children, ctx.scope))
end

local stackDef = Library.defineComponent({
	name = "Stack",
	description = "Vertical or horizontal flow container.",
	props = {
		{
			"children",
			{ type = "array", items = { anyOf = Js.array(childUnion()) } },
			required = true,
		},
		{
			"direction",
			Js.ordered({ type = "string", enum = Js.array({ "column", "row" }) }, { "type", "enum" }),
		},
	},
	component = StackComponent,
})

return Library.createLibrary({
	components = { panelDef, textDef, buttonDef, itemTileDef, stackDef },
	root = "Panel",
})
