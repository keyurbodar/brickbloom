--!nonstrict
--!nolint DeprecatedApi
-- Layout and Text component groups: vnode structure, theme tokens and interactions.

local Contrast = require("../../src/OpenUI/themes/contrast")
local T = require("../t")
local V = require("../../src/OpenUI/render/vnode")

-- Install Roblox datatypes in the shared module environment before loading themes/primitives.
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
install("UDim2", rb.UDim2)
install("UDim", rb.UDim)
install("Vector2", rb.Vector2)
install("Vector3", rb.Vector3)
install("ColorSequence", rb.ColorSequence)
install("ColorSequenceKeypoint", rb.ColorSequenceKeypoint)
install("Rect", rb.Rect)
install("TweenInfo", {
	new = function(time: number, easingStyle: any, easingDirection: any)
		return { Time = time, EasingStyle = easingStyle, EasingDirection = easingDirection }
	end,
})

local Theme = require("../../src/OpenUI/themes/clean")
local Panel = require("../../src/OpenUI/components/Panel")
local Stack = require("../../src/OpenUI/components/Stack")
local Card = require("../../src/OpenUI/components/Card")
local Grid = require("../../src/OpenUI/components/Grid")
local Tabs = require("../../src/OpenUI/components/Tabs")
local Tab = require("../../src/OpenUI/components/Tab")
local Divider = require("../../src/OpenUI/components/Divider")
local Text = require("../../src/OpenUI/components/Text")
local Title = require("../../src/OpenUI/components/Title")
local Tag = require("../../src/OpenUI/components/Tag")
local Callout = require("../../src/OpenUI/components/Callout")
local Metric = require("../../src/OpenUI/components/Metric")
local P = require("../../src/OpenUI/components/primitives")

local function element(typeName: string, props: any?): any
	return { type = "element", typeName = typeName, props = props or {} }
end

local function placeholder(name: string): any
	return V.h("Frame", {
		Name = name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
	})
end

local function makeCtx(overrides: any?): any
	local stateStore: { [string]: any } = {}
	local ctx: any = {
		theme = Theme,
		platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
		isStreaming = false,
		scope = {},
		_state = stateStore,
	}
	ctx.renderList = function(list: any, _scope: any?): { any }
		local out = {}
		if type(list) == "table" then
			for index, item in list do
				local name = if type(item) == "table" and type(item.typeName) == "string"
					then item.typeName
					else "Child"
				table.insert(out, placeholder(name .. "-" .. tostring(index)))
			end
		end
		return out
	end
	ctx.state = function(name: string, initial: any): (any, (any) -> ())
		if stateStore[name] == nil then
			stateStore[name] = initial
		end
		local function setValue(nextValue: any)
			stateStore[name] = nextValue
		end
		return stateStore[name], setValue
	end
	for key, value in overrides or {} do
		ctx[key] = value
	end
	return ctx
end

local function walk(node: any, fn: (any) -> ())
	if node == nil then
		return
	end
	fn(node)
	for _, child in node.children or {} do
		walk(child, fn)
	end
end

local function findHost(node: any, class: string?, name: string?): any
	local found: any = nil
	walk(node, function(item: any)
		if found ~= nil or item.kind ~= "host" then
			return
		end
		if class ~= nil and item.class ~= class then
			return
		end
		if name ~= nil and (item.props == nil or item.props.Name ~= name) then
			return
		end
		found = item
	end)
	return found
end

local function findAllHost(node: any, class: string?, name: string?): { any }
	local out = {}
	walk(node, function(item: any)
		if item.kind ~= "host" then
			return
		end
		if class ~= nil and item.class ~= class then
			return
		end
		if name ~= nil and (item.props == nil or item.props.Name ~= name) then
			return
		end
		table.insert(out, item)
	end)
	return out
end

local function containsValue(node: any, expected: any): boolean
	local found = false
	walk(node, function(item: any)
		if found or item.kind ~= "host" then
			return
		end
		for _, value in item.props or {} do
			if value == expected then
				found = true
				return
			end
		end
	end)
	return found
end

local function columnsOf(grid: any): number
	local layout = findHost(grid, "UIGridLayout", "GridLayout")
	return math.floor(1 / layout.props.CellSize.X.Scale + 0.5)
end

return function(it)
	it("Panel holds the place of content still streaming with at most two placeholders", function()
		local function content(v: any): any
			return findHost(v, "Frame", "PanelContent")
		end
		local function placeholders(v: any): number
			local count = 0
			for _, child in content(v).children do
				if
					type(child.props) == "table"
					and type(child.props.Key) == "string"
					and string.sub(child.props.Key, 1, 7) == "pending"
					and child.props.Visible ~= false
				then
					count += 1
				end
			end
			return count
		end
		local streaming = makeCtx()
		streaming.isStreaming = true
		streaming.pending = 5
		T.eq(placeholders(Panel.component({ title = "Shop", children = {} }, streaming)), 2)
		streaming.pending = 1
		T.eq(placeholders(Panel.component({ title = "Shop", children = {} }, streaming)), 1)
		-- Between statements the block stays up, so the panel never flickers empty mid-stream.
		streaming.pending = 0
		T.eq(placeholders(Panel.component({ title = "Shop", children = {} }, streaming)), 1)
		local done = makeCtx()
		done.pending = 3
		T.eq(placeholders(Panel.component({ title = "Shop", children = {} }, done)), 0, "none once complete")
	end)

	it("Panel builds a titled root window with header, accent, close space and scrolling content", function()
		local ctx = makeCtx()
		local v = Panel.component({
			title = "Ironforge Arms",
			children = { element("Text", { text = "Quality steel" }) },
			subtitle = "Quality steel for every adventurer",
			icon = "⚔️",
			tone = "legendary",
		}, ctx)

		T.ok(v ~= nil)
		T.eq(v.kind, "host")
		T.eq(v.class, "Frame")

		local title = findHost(v, "TextLabel", "PanelTitle")
		T.ok(title ~= nil)
		T.eq(title.props.Text, "Ironforge Arms")
		T.eq(title.props.FontFace, Theme.font.display)
		T.eq(title.props.TextColor3, Theme.color.text)
		T.eq(title.props.TextWrapped, true)
		T.ok(title.props.Enter ~= nil, "title enters")

		local subtitle = findHost(v, "TextLabel", "PanelSubtitle")
		T.ok(subtitle ~= nil)
		T.eq(subtitle.props.Text, "Quality steel for every adventurer")
		T.eq(subtitle.props.TextColor3, Theme.color.textMuted)

		local icon = findHost(v, "TextLabel", "PanelIcon")
		T.ok(icon ~= nil)
		T.eq(icon.props.Text, "⚔️")
		-- Tone glow, darkened when needed so it reads on the panel surface.
		T.eq(icon.props.TextColor3, P.ink(Theme, Theme.tone.legendary, nil, true))

		local accent = findHost(v, "Frame", "AccentBar")
		T.ok(accent ~= nil)
		T.eq(accent.props.BackgroundColor3, Theme.tone.legendary.fill)

		local close = findHost(v, "Frame", "CloseAffordance")
		T.ok(close ~= nil)
		T.ok(close.props.Size.X.Offset >= 44, "close affordance keeps tap-target room")

		local scroll = findHost(v, "ScrollingFrame", "PanelScroll")
		T.ok(scroll ~= nil)
		T.eq(scroll.props.AutomaticCanvasSize, Enum.AutomaticSize.Y)
		T.eq(scroll.props.AutomaticSize, Enum.AutomaticSize.Y)
		local constraint = findHost(scroll, "UISizeConstraint")
		T.ok(constraint ~= nil)
		T.ok(constraint.props.MaxSize.Y < 844, "scroll height is capped to viewport")
		T.ok(findHost(scroll, "Frame", "Text-1") ~= nil, "children render through ctx.renderList")
		T.ok(containsValue(v, Theme.color.surface), "panel uses theme surface")
		T.ok(containsValue(v, Theme.color.border), "panel uses theme stroke")

		local surface = findHost(v, "Frame", "Surface")
		T.ok(surface ~= nil)
		T.ok(surface.props.Enter ~= nil, "panel enters with a tween")
	end)

	it("Stack lays children out with a UIListLayout in the requested direction", function()
		local ctx = makeCtx()
		local row = Stack.component({
			children = { element("Text"), element("Tag") },
			direction = "row",
		}, ctx)
		local layout = findHost(row, "UIListLayout")
		T.ok(layout ~= nil)
		T.eq(layout.props.FillDirection, Enum.FillDirection.Horizontal)
		T.eq(layout.props.Padding, UDim.new(0, Theme.space.md))
		T.ok(findHost(row, "Frame", "Text-1") ~= nil)
		T.ok(findHost(row, "Frame", "Tag-2") ~= nil)

		local column = Stack.component({
			children = { element("Text") },
			direction = "column",
		}, ctx)
		local columnLayout = findHost(column, "UIListLayout")
		T.eq(columnLayout.props.FillDirection, Enum.FillDirection.Vertical)
	end)

	it("Card groups children in an inset titled panel using theme tokens", function()
		local ctx = makeCtx()
		local v = Card.component({
			title = "Equipment",
			children = { element("Metric", { label = "Attack", value = 12 }) },
		}, ctx)

		local title = findHost(v, "TextLabel", "CardTitle")
		T.ok(title ~= nil)
		T.eq(title.props.Text, "Equipment")
		T.eq(title.props.FontFace, Theme.font.heading)
		T.eq(title.props.TextSize, Theme.text.md)
		T.eq(title.props.TextColor3, Theme.color.text)

		T.ok(findHost(v, "Frame", "Divider") ~= nil)
		T.ok(findHost(v, "Frame", "Metric-1") ~= nil)
		T.ok(containsValue(v, Theme.color.surfaceAlt), "card uses surfaceAlt")
		T.ok(containsValue(v, Theme.color.border), "card stroke uses border")
		local corner = findHost(v, "UICorner")
		T.eq(corner.props.CornerRadius, UDim.new(0, Theme.radius.md))
	end)

	it("Grid uses UIGridLayout and adapts columns for phone vs desktop widths", function()
		local children = {}
		for i = 1, 6 do
			table.insert(children, element("ItemTile", { name = "Item " .. tostring(i) }))
		end

		local phoneCtx = makeCtx({
			platform = { viewport = Vector2.new(390, 844), touch = true, gamepad = false },
		})
		local phone = Grid.component({ children = children, columns = 4 }, phoneCtx)
		local phoneLayout = findHost(phone, "UIGridLayout", "GridLayout")
		T.ok(phoneLayout ~= nil)
		T.eq(columnsOf(phone), 2)
		T.eq(phoneLayout.props.CellPadding, UDim2.fromOffset(Theme.space.sm, Theme.space.sm))
		T.eq(findHost(phone, "Frame").props.AutomaticSize, Enum.AutomaticSize.Y)
		T.eq(#findAllHost(phone, "Frame", "ItemTile-1"), 1)

		local desktopCtx = makeCtx({
			platform = { viewport = Vector2.new(1280, 720), touch = false, gamepad = false },
		})
		local desktop = Grid.component({ children = children, columns = 4 }, desktopCtx)
		T.eq(columnsOf(desktop), 4)

		local desktopDefault = Grid.component({ children = children }, desktopCtx)
		T.eq(columnsOf(desktopDefault), 2)
		T.ok(containsValue(phone, Theme.space.sm) or columnsOf(phone) == 2)
	end)

	it("Tabs share the width while they fit and scroll sideways when there are many", function()
		local function tabsOf(count: number): any
			local list = {}
			for i = 1, count do
				table.insert(list, element("Tab", { label = "Tab " .. i, children = {} }))
			end
			return Tabs.component({ tabs = list }, makeCtx())
		end
		local few = tabsOf(3)
		T.eq(findHost(few, "ScrollingFrame", "TabScroller"), nil, "3 tabs share the strip")
		T.ok(findHost(few, "TextButton", "TabButton1").props.Size.X.Scale > 0)

		local many = tabsOf(60)
		local scroller = findHost(many, "ScrollingFrame", "TabScroller")
		T.ok(scroller ~= nil, "60 tabs scroll")
		T.eq(scroller.props.ScrollingDirection, Enum.ScrollingDirection.X)
		local last = findHost(many, "TextButton", "TabButton60")
		T.eq(last.props.Size.X.Scale, 0)
		T.eq(last.props.Size.X.Offset, 112)
	end)

	it("Tabs renders chunky tab buttons and switches content through ctx.state", function()
		local ctx = makeCtx()
		local tabsProp = {
			element("Tab", { label = "Weapons", children = { element("Text", { text = "Sword" }) } }),
			element("Tab", { label = "Potions", children = { element("Tag", { text = "Healing" }) } }),
		}
		local first = Tabs.component({ tabs = tabsProp }, ctx)

		local button1 = findHost(first, "TextButton", "TabButton1")
		local button2 = findHost(first, "TextButton", "TabButton2")
		T.ok(button1 ~= nil and button2 ~= nil)
		T.eq(button1.props.Text, "Weapons")
		T.eq(button2.props.Text, "Potions")
		T.eq(button1.props.BackgroundColor3, Theme.tone.primary.fill)
		T.eq(button2.props.BackgroundColor3, Theme.color.surfaceAlt)
		T.eq(button1.props.Size.Y.Offset, 48)
		T.ok(findHost(first, "Frame", "Text-1") ~= nil, "first tab content shown")
		T.eq(findHost(first, "Frame", "Tag-1"), nil, "second tab content hidden")

		local content = findHost(first, "Frame", "TabContent")
		T.ok(content ~= nil)
		T.ok(content.props.Enter ~= nil)

		button2.props["@Activated"]()
		T.eq(ctx._state.tab, 2)

		local second = Tabs.component({ tabs = tabsProp }, ctx)
		T.ok(findHost(second, "Frame", "Tag-1") ~= nil, "second tab content shown after switch")
		T.eq(findHost(second, "Frame", "Text-1"), nil, "first tab content hidden")
		local newButton1 = findHost(second, "TextButton", "TabButton1")
		local newButton2 = findHost(second, "TextButton", "TabButton2")
		T.eq(newButton1.props.BackgroundColor3, Theme.color.surfaceAlt)
		T.eq(newButton2.props.BackgroundColor3, Theme.tone.primary.fill)

		local streamingCtx = makeCtx({ isStreaming = true })
		local streaming = Tabs.component({ tabs = tabsProp }, streamingCtx)
		T.eq(findHost(streaming, "TextButton", "TabButton1").props.Active, false)
	end)

	it("Tab renders its children as a column", function()
		local ctx = makeCtx()
		local v = Tab.component({
			label = "Overview",
			children = { element("Text"), element("Divider") },
		}, ctx)
		local layout = findHost(v, "UIListLayout")
		T.eq(layout.props.FillDirection, Enum.FillDirection.Vertical)
		T.ok(findHost(v, "Frame", "Text-1") ~= nil)
		T.ok(findHost(v, "Frame", "Divider-2") ~= nil)
	end)

	it("Divider renders a thin theme-coloured line", function()
		local v = Divider.component({}, { theme = Theme })
		T.eq(v.kind, "host")
		T.eq(v.class, "Frame")
		T.eq(v.props.Name, "Divider")
		T.eq(v.props.BackgroundColor3, Theme.color.border)
		T.eq(v.props.Size, UDim2.new(1, 0, 0, Theme.stroke.thin))
		T.ok(v.props.Enter ~= nil)
		T.ok(findHost(v, "UICorner") ~= nil)
	end)

	it("Text renders markdown as RichText and applies semantic size and tone", function()
		local ctx = makeCtx()
		local v = Text.component({
			text = "**bold** and *soft*",
			size = "md",
			tone = "primary",
		}, ctx)
		local label = findHost(v, "TextLabel", "Text")
		T.ok(label ~= nil)
		T.eq(label.props.RichText, true)
		T.ok(string.find(label.props.Text, "<b>bold</b>", 1, true) ~= nil, "bold markdown rendered")
		T.ok(string.find(label.props.Text, "<i>soft</i>", 1, true) ~= nil, "italic markdown rendered")
		T.eq(label.props.TextSize, Theme.text.md)
		T.eq(label.props.FontFace, Theme.font.body)
		-- Primary blue, lightened just enough to read as body text on the surface.
		local ink = label.props.TextColor3
		T.ok(Contrast.ratio(ink, Theme.color.surface) >= 4.5, "tone text is readable")
		T.ok(ink.B > ink.R and ink.B > ink.G, "tone text keeps its blue hue")
		T.eq(label.props.TextWrapped, true)
		T.ok(label.props.Enter ~= nil)

		local heading = Text.component({
			text = "Heading",
			variant = "heading",
			size = "lg",
		}, ctx)
		local headingLabel = findHost(heading, "TextLabel", "Text")
		T.eq(headingLabel.props.FontFace, Theme.font.heading)
		T.eq(headingLabel.props.TextSize, Theme.text.lg)
		T.eq(headingLabel.props.TextColor3, Theme.color.text)
	end)

	it("Title renders a display heading with optional subtitle", function()
		local ctx = makeCtx()
		local v = Title.component({ text = "Forge", subtitle = "Upgrade your gear" }, ctx)
		local heading = findHost(v, "TextLabel", "Title")
		T.ok(heading ~= nil)
		T.eq(heading.props.Text, "Forge")
		T.eq(heading.props.FontFace, Theme.font.display)
		T.eq(heading.props.TextSize, Theme.text.xxl)
		T.eq(heading.props.TextColor3, Theme.color.text)
		local subtitle = findHost(v, "TextLabel", "TitleSubtitle")
		T.ok(subtitle ~= nil)
		T.eq(subtitle.props.Text, "Upgrade your gear")
		T.eq(subtitle.props.TextColor3, Theme.color.textMuted)
		T.eq(findHost(v, "UIListLayout").props.FillDirection, Enum.FillDirection.Vertical)

		local plain = Title.component({ text = "Only heading" }, ctx)
		T.eq(findHost(plain, "TextLabel", "TitleSubtitle"), nil)
	end)

	it("Tag uses semantic tones and falls back to legacy colours", function()
		local ctx = makeCtx()
		local v = Tag.component({ text = "Legendary", tone = "legendary" }, ctx)
		local root = findHost(v, "Frame", "Tag")
		T.ok(root ~= nil)
		T.eq(root.props.BackgroundColor3, Theme.tone.legendary.fill)
		local stroke = findHost(root, "UIStroke")
		T.eq(stroke.props.Color, Theme.tone.legendary.stroke)
		local label = findHost(root, "TextLabel", "Label")
		T.eq(label.props.Text, "Legendary")
		T.eq(label.props.FontFace, Theme.font.heading)
		T.eq(label.props.TextSize, Theme.text.sm)
		T.eq(label.props.TextColor3, Theme.tone.legendary.text)
		T.eq(findHost(root, "UICorner").props.CornerRadius, UDim.new(0, Theme.radius.pill))

		local legacy = Tag.component({ text = "Green", color = "green" }, ctx)
		local legacyRoot = findHost(legacy, "Frame", "Tag")
		T.eq(legacyRoot.props.BackgroundColor3, Theme.tone.success.fill)

		local precedence = Tag.component({ text = "Both", color = "red", tone = "info" }, ctx)
		T.eq(findHost(precedence, "Frame", "Tag").props.BackgroundColor3, Theme.tone.info.fill)
	end)

	it("Callout tints its box by tone and shows an icon, title and text", function()
		local ctx = makeCtx()
		local v = Callout.component({
			text = "Charms last for one expedition.",
			tone = "warning",
			title = "Note",
		}, ctx)
		local surface = findHost(v, "Frame", "Surface")
		T.ok(surface ~= nil)
		T.eq(surface.props.BackgroundColor3, Theme.tone.warning.fill)
		T.ok(surface.props.BackgroundTransparency > 0, "callout is tone-tinted")
		local stroke = findHost(surface, "UIStroke")
		T.eq(stroke.props.Color, Theme.tone.warning.stroke)
		local title = findHost(v, "TextLabel", "CalloutTitle")
		T.eq(title.props.Text, "Note")
		T.eq(title.props.FontFace, Theme.font.heading)
		local text = findHost(v, "TextLabel", "CalloutText")
		T.eq(text.props.Text, "Charms last for one expedition.")
		T.eq(text.props.TextWrapped, true)
		T.eq(text.props.TextColor3, Theme.color.text)
		-- Tone icons are vector paths (Frame of Path2D) in the tone's glow color.
		local icon = findHost(v, "Frame", "CalloutIcon")
		T.ok(icon ~= nil and #icon.children > 0)
		T.eq(icon.children[1].class, "Path2D")
		T.eq(
			icon.children[1].props.Color3,
			P.ink(
				Theme,
				Theme.tone.warning,
				Contrast.over(Theme.tone.warning.fill, 0.18, Theme.color.surface),
				true
			)
		)
		T.eq(findHost(v, "UIListLayout").props.FillDirection, Enum.FillDirection.Horizontal)

		local defaultTone = Callout.component({ text = "Just a tip" }, ctx)
		local defaultSurface = findHost(defaultTone, "Frame", "Surface")
		T.eq(defaultSurface.props.BackgroundColor3, Theme.tone.info.fill)
		T.eq(findHost(defaultTone, "TextLabel", "CalloutTitle"), nil)
	end)

	it("Metric shows a large formatted number and label using theme tokens", function()
		local ctx = makeCtx()
		local v = Metric.component({ label = "Coins", value = 1250, tone = "coins" }, ctx)
		local value = findHost(v, "TextLabel", "MetricValue")
		T.ok(value ~= nil)
		T.eq(value.props.Text, "1250")
		T.eq(value.props.FontFace, Theme.font.display)
		T.eq(value.props.TextSize, Theme.text.xxl)
		T.eq(value.props.TextColor3, P.ink(Theme, Theme.tone.coins, Theme.color.surfaceAlt, true))
		local label = findHost(v, "TextLabel", "MetricLabel")
		T.ok(label ~= nil)
		T.eq(label.props.Text, "Coins")
		T.eq(label.props.FontFace, Theme.font.body)
		T.eq(label.props.TextSize, Theme.text.sm)
		T.eq(label.props.TextColor3, Theme.color.textMuted)
		T.ok(containsValue(v, Theme.color.surfaceAlt), "metric uses inset surface")
		local corner = findHost(v, "UICorner")
		T.eq(corner.props.CornerRadius, UDim.new(0, Theme.radius.md))
	end)
end
