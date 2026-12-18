--!nonstrict
--!nolint DeprecatedApi
-- Game components: ItemTile, Shop, Dialogue, Choice and Confirm.

local T = require("../t")
local rb = require("@lune/roblox")

local env = getfenv(0)
local function install(name: string, value: any)
	if rawget(env, name) == nil then
		rawset(env, name, value)
	end
end
install("Color3", rb.Color3)
install("Font", rb.Font)
install("Enum", rb.Enum)
install("UDim", rb.UDim)
install("UDim2", rb.UDim2)
install("Vector2", rb.Vector2)
install("ColorSequence", rb.ColorSequence)
install("ColorSequenceKeypoint", rb.ColorSequenceKeypoint)
install("Rect", rb.Rect)
install("TweenInfo", {
	new = function(time: number, easingStyle: any, easingDirection: any)
		return { Time = time, EasingStyle = easingStyle, EasingDirection = easingDirection }
	end,
})

local Themes = require("../../src/OpenUI/themes")
local ItemTile = require("../../src/OpenUI/components/ItemTile")
local Shop = require("../../src/OpenUI/components/Shop")
local Dialogue = require("../../src/OpenUI/components/Dialogue")
local Choice = require("../../src/OpenUI/components/Choice")
local Confirm = require("../../src/OpenUI/components/Confirm")

local theme = Themes.clean

local function makeCtx(opts)
	opts = opts or {}
	local triggers = {}
	local ctx = {
		theme = theme,
		platform = {
			viewport = opts.viewport or Vector2.new(1280, 720),
			touch = opts.touch == true,
			gamepad = false,
		},
		isStreaming = opts.isStreaming == true,
		scope = opts.scope or {},
		trigger = function(label, action)
			table.insert(triggers, { label = label, action = action })
		end,
	}
	ctx.renderList = function(list: any, childScope: any)
		local out = {}
		if type(list) ~= "table" then
			return out
		end
		for _, item in list do
			if type(item) == "table" and item.kind ~= nil then
				table.insert(out, item)
			end
		end
		if opts.onRenderList ~= nil then
			opts.onRenderList(childScope)
		end
		return out
	end
	return ctx, triggers
end

local function walk(node: any, out: { any })
	if type(node) ~= "table" then
		return
	end
	if node.kind == "host" then
		table.insert(out, node)
	elseif node.kind == "element" then
		return
	end
	for _, child in node.children or {} do
		walk(child, out)
	end
end

local function all(node: any): { any }
	local out = {}
	walk(node, out)
	return out
end

local function findNamed(node: any, class: string, name: string): any
	for _, child in all(node) do
		if child.class == class and child.props.Name == name then
			return child
		end
	end
	return nil
end

local function findAll(node: any, class: string): { any }
	local out = {}
	for _, child in all(node) do
		if child.class == class then
			table.insert(out, child)
		end
	end
	return out
end

local function collectText(node: any): { string }
	local out = {}
	for _, child in all(node) do
		local text = child.props.Text
		if type(text) == "string" then
			table.insert(out, text)
		end
	end
	return out
end

local function hasText(node: any, needle: string): boolean
	for _, text in collectText(node) do
		if string.find(text, needle, 1, true) ~= nil then
			return true
		end
	end
	return false
end

local function hasColor(node: any, class: string, prop: string, color: any): boolean
	for _, child in all(node) do
		if child.class == class and child.props[prop] == color then
			return true
		end
	end
	return false
end

return function(it)
	it("ItemTile uses rarity colours from the theme and formats the price", function()
		local ctx = makeCtx()
		local node = ItemTile.component({
			name = "Comet Blade",
			price = 1450,
			currency = "robux",
			rarity = "legendary",
			icon = "⚔️",
			action = { type = "assistant" },
			owned = false,
			stock = 3,
		}, ctx)

		local tone = theme.tone.legendary
		T.ok(hasColor(node, "UIStroke", "Color", tone.fill), "rarity stroke is theme.tone.legendary.fill")
		local badge = findNamed(node, "Frame", "RarityBadge")
		T.eq(badge.props.BackgroundColor3, tone.fill, "rarity badge fill")
		T.ok(hasText(node, "LEGENDARY"), "rarity label")
		T.ok(hasText(node, "Comet Blade"), "item name")
		T.ok(hasText(node, "R$ 1,450"), "robux price")
		T.ok(hasText(node, "3 left"), "stock note beside the price")
		T.ok(findNamed(node, "TextLabel", "StockNote") ~= nil, "stock is a note, not a badge")
		T.ok(findNamed(node, "TextLabel", "ItemGlyph") ~= nil, "emoji icon shown")

		for _, rarity in { "common", "rare", "epic", "mythic" } do
			local item = ItemTile.component({
				name = "Test",
				rarity = rarity,
				price = 100,
				currency = "coins",
				icon = "🛡️",
			}, makeCtx())
			T.ok(
				hasColor(item, "UIStroke", "Color", theme.tone[rarity].fill),
				rarity .. " stroke uses theme tone"
			)
			if theme.tone[rarity].glow ~= nil and (rarity == "epic" or rarity == "mythic") then
				local surface = findNamed(item, "Frame", "Surface")
				local grad = nil
				for _, child in surface.children do
					if child.class == "UIGradient" then
						grad = child
					end
				end
				T.ok(grad ~= nil, rarity .. " has glow gradient")
				T.eq(grad.props.Color.Keypoints[1].Value, theme.tone[rarity].glow, rarity .. " glow colour")
			end
		end

		local coinItem =
			ItemTile.component({ name = "Coins", price = 250, currency = "coins", icon = "x" }, makeCtx())
		T.ok(hasText(coinItem, "🪙") and hasText(coinItem, "250"), "coin glyph beside the amount")
		local gemItem =
			ItemTile.component({ name = "Gems", price = 40, currency = "gems", icon = "x" }, makeCtx())
		T.ok(hasText(gemItem, "💎") and hasText(gemItem, "40"), "gems glyph")
	end)

	it("ItemTile Buy fires trigger with the action", function()
		local action = { type = "assistant", name = "Buy" }
		local ctx, triggers = makeCtx()
		local node = ItemTile.component({
			name = "Iron Shortsword",
			price = 35,
			currency = "coins",
			rarity = "common",
			icon = "⚔️",
			action = action,
		}, ctx)
		local button = findNamed(node, "TextButton", "BuyButton")
		T.ok(button ~= nil, "buy button exists")
		T.eq(button.props.Active, true, "enabled while idle")
		button.props["@Activated"]()
		T.eq(#triggers, 1, "one trigger")
		T.eq(triggers[1].label, "Buy Iron Shortsword")
		T.eq(triggers[1].action, action)
	end)

	it("ItemTile owned hides Buy and streaming disables it", function()
		local ownedCtx = makeCtx()
		local owned = ItemTile.component({
			name = "Gilded Sabre",
			price = 68,
			currency = "coins",
			rarity = "rare",
			icon = "⚔️",
			owned = true,
		}, ownedCtx)
		T.eq(#findAll(owned, "TextButton"), 0, "no buttons when owned")
		T.ok(hasText(owned, "Owned"), "owned label shown")

		local streamCtx, triggers = makeCtx({ isStreaming = true })
		local streaming = ItemTile.component({
			name = "Nebula Cloak",
			price = 980,
			currency = "coins",
			rarity = "epic",
			icon = "🧥",
			action = { type = "assistant" },
		}, streamCtx)
		local buy = findNamed(streaming, "TextButton", "BuyButton")
		T.eq(buy.props.Active, false, "disabled while streaming")
		buy.props["@Activated"]()
		T.eq(#triggers, 0, "streaming click does nothing")
	end)

	it("Shop fits as many tile columns as its panel width allows", function()
		local function shopAt(width: number, contentWidth: number?)
			local children = {}
			for i = 1, 3 do
				table.insert(
					children,
					ItemTile.component({
						name = "Sword " .. i,
						price = 10 * i,
						rarity = "common",
						icon = "⚔️",
					}, makeCtx())
				)
			end
			local seenScope = nil
			local ctx = makeCtx({
				viewport = Vector2.new(width, if width < 520 then 844 else 720),
				onRenderList = function(childScope)
					seenScope = childScope
				end,
			})
			ctx.platform.contentWidth = contentWidth
			local node = Shop.component({
				title = "Ironforge Arms",
				items = children,
				balance = 245,
				currency = "coins",
			}, ctx)
			local grid = findNamed(node, "Frame", "ItemGrid")
			local layout = findNamed(grid, "UIGridLayout", "GridLayout")
			local columns = layout.props.FillDirectionMaxCells
			if type(columns) ~= "number" or columns < 1 then
				columns = math.floor(1 / layout.props.CellSize.X.Scale + 0.5)
			end
			return node, columns, layout, seenScope
		end

		local phone, phoneColumns, _, phoneScope = shopAt(390)
		T.eq(phoneColumns, 2, "2 columns at 390px")
		T.ok(phoneScope ~= nil and phoneScope.currency == "coins", "shop passes currency to tiles")
		T.ok(hasText(phone, "Ironforge Arms"), "shop title")
		T.ok(hasText(phone, "🪙") and hasText(phone, "245"), "balance pill")

		-- Desktop answers live in a ~360-440px side sheet: still two tiles per row.
		local desktop, desktopColumns, _, desktopScope = shopAt(1280)
		T.eq(desktopColumns, 2, "the side sheet fits 2 columns")
		T.ok(desktopScope.contentWidth >= 136, "tiles learn their own width")
		-- A host that gives the answer a wide area gets more columns, capped at 4.
		local _, wideColumns, wideLayout = shopAt(1280, 900)
		T.eq(wideColumns, 4, "a 900px content area fits 4 columns")
		T.ok(wideLayout.props.CellSize.X.Scale <= 1 / 4 + 0.001, "cell width scales for columns")
		T.ok(findNamed(desktop, "Frame", "BalancePill") ~= nil, "balance pill present")
	end)

	it("Dialogue renders one button per Choice and choices trigger", function()
		local actions = {
			{ type = "assistant", name = "Accept" },
			{ type = "assistant", name = "Ask" },
			{ type = "assistant", name = "Decline" },
		}
		local choiceVnodes = {}
		for i, text in { "I'll investigate the mist", "What caused the mist?", "Not right now" } do
			local choiceCtx = makeCtx()
			local v = Choice.component({ text = text, action = actions[i] }, choiceCtx)
			table.insert(choiceVnodes, v)
		end

		local ctx, triggers = makeCtx()
		local node = Dialogue.component({
			speaker = "Elder Maren",
			text = "The mist crept into the valley last night. Will you help us?",
			choices = choiceVnodes,
			portrait = nil,
		}, ctx)
		local buttons = findAll(node, "TextButton")
		T.eq(#buttons, 3, "one button per choice")
		T.ok(hasText(node, "Elder Maren"), "speaker plate")
		T.ok(hasText(node, "E"), "portrait initial")
		T.ok(hasText(node, "The mist crept into the valley"), "dialogue line")
		T.ok(hasText(node, "I'll investigate the mist"), "choice label")

		local choiceCtx, choiceTriggers = makeCtx()
		local choice = Choice.component({ text = "Pick me", action = actions[1] }, choiceCtx)
		local choiceButton = findNamed(choice, "TextButton", "ChoiceButton")
		T.ok(choiceButton ~= nil, "choice button")
		choiceButton.props["@Activated"]()
		T.eq(choiceTriggers[1].label, "Pick me")
		T.eq(choiceTriggers[1].action, actions[1])

		local streamCtx, streamTriggers = makeCtx({ isStreaming = true })
		local streamChoice = Choice.component({ text = "Locked", action = actions[2] }, streamCtx)
		local locked = findNamed(streamChoice, "TextButton", "ChoiceButton")
		T.eq(locked.props.Active, false, "choice disabled while streaming")
		locked.props["@Activated"]()
		T.eq(#streamTriggers, 0, "streaming choice does not trigger")
		T.eq(#triggers, 0, "rendering dialogue does not trigger")
	end)

	it("Confirm renders confirm danger/primary and ghost cancel, disabled while streaming", function()
		local confirmAction = { type = "assistant", name = "Confirm" }
		local cancelAction = { type = "assistant", name = "Cancel" }
		local ctx, triggers = makeCtx()
		local dangerous = Confirm.component({
			title = "Delete save?",
			text = "This permanent action cannot be undone.",
			confirm = confirmAction,
			cancel = cancelAction,
		}, ctx)
		T.ok(hasText(dangerous, "Delete save?"), "confirm title")
		T.ok(hasText(dangerous, "This permanent action"), "confirm text")
		local confirmButton = findNamed(dangerous, "TextButton", "ConfirmButton")
		local cancelButton = findNamed(dangerous, "TextButton", "CancelButton")
		T.ok(confirmButton ~= nil and cancelButton ~= nil, "both buttons")
		T.eq(confirmButton.props.BackgroundColor3, theme.tone.danger.fill, "danger tone")
		T.eq(confirmButton.props.Text, "Confirm")
		T.eq(cancelButton.props.Text, "Cancel")
		confirmButton.props["@Activated"]()
		cancelButton.props["@Activated"]()
		T.eq(#triggers, 2, "confirm and cancel triggers")
		T.eq(triggers[1].label, "Confirm")
		T.eq(triggers[1].action, confirmAction)
		T.eq(triggers[2].label, "Cancel")
		T.eq(triggers[2].action, cancelAction)

		local primary = Confirm.component({
			title = "Ready to travel?",
			text = "Head to the next village.",
			confirm = confirmAction,
		}, makeCtx())
		local primaryButton = findNamed(primary, "TextButton", "ConfirmButton")
		T.eq(primaryButton.props.BackgroundColor3, theme.tone.primary.fill, "primary tone")

		local streamCtx, streamTriggers = makeCtx({ isStreaming = true })
		local streaming = Confirm.component({
			title = "Delete save?",
			text = "This permanent action cannot be undone.",
			confirm = confirmAction,
			cancel = cancelAction,
		}, streamCtx)
		for _, button in findAll(streaming, "TextButton") do
			T.eq(button.props.Active, false, "confirm buttons disabled while streaming")
			button.props["@Activated"]()
		end
		T.eq(#streamTriggers, 0, "streaming confirm does not trigger")
	end)

	it("Dialogue typewriter reveals streamed text gradually", function()
		local state = {}
		local ctx = {
			theme = theme,
			platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
			isStreaming = true,
			scope = {},
			trigger = function() end,
			state = function(name: string, initial: any)
				if state[name] == nil then
					state[name] = initial
				end
				return state[name], function(value: any)
					state[name] = value
				end
			end,
			renderList = function()
				return {}
			end,
		}
		local node = Dialogue.component({
			speaker = "Merchant",
			text = "Fresh steel, forged this morning!",
			choices = {},
		}, ctx)
		local line = findNamed(node, "TextLabel", "DialogueLine")
		T.ok(line ~= nil, "dialogue line label")
		T.ok(#line.props.Text < #"Fresh steel, forged this morning!", "starts partially revealed")
		T.ok(
			string.sub("Fresh steel, forged this morning!", 1, #line.props.Text) == line.props.Text,
			"prefix"
		)
	end)
end
