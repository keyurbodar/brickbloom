--!nonstrict
-- Data components: Table/Col, BarChart, LineChart and Series render native vnode trees.

local T = require("../t")
local roblox: any = require("@lune/roblox")

local env: any = getfenv()
env.Color3 = roblox.Color3
env.Font = roblox.Font
env.Enum = roblox.Enum
env.UDim2 = roblox.UDim2
env.UDim = roblox.UDim
env.Vector2 = roblox.Vector2
env.ColorSequence = roblox.ColorSequence
env.ColorSequenceKeypoint = roblox.ColorSequenceKeypoint
env.Rect = roblox.Rect
env.TweenInfo = {
	new = function(
		time: number?,
		easingStyle: any?,
		easingDirection: any?,
		repeatCount: number?,
		reverses: boolean?,
		delayTime: number?
	): any
		return {
			Time = time or 0,
			EasingStyle = easingStyle,
			EasingDirection = easingDirection,
			RepeatCount = repeatCount or 0,
			Reverses = reverses or false,
			DelayTime = delayTime or 0,
		}
	end,
}

local Themes = require("../../src/OpenUI/themes")
local TableComponent = require("../../src/OpenUI/components/Table")
local ColComponent = require("../../src/OpenUI/components/Col")
local BarChartComponent = require("../../src/OpenUI/components/BarChart")
local LineChartComponent = require("../../src/OpenUI/components/LineChart")
local SeriesComponent = require("../../src/OpenUI/components/Series")

local theme = Themes.clean

local function makeCtx(overrides: any?): any
	local ctx = {
		theme = theme,
		platform = {
			viewport = roblox.Vector2.new(390, 844),
			touch = true,
			gamepad = false,
		},
		isStreaming = false,
		render = function()
			return nil
		end,
		renderList = function()
			return {}
		end,
		state = function(_name: string, initial: any)
			return initial, function() end
		end,
		field = function(name: string, binding: any)
			return { value = binding, setValue = function() end, isReactive = false }
		end,
		trigger = function() end,
	}
	for key, value in overrides or {} do
		ctx[key] = value
	end
	return ctx
end

local function seriesNode(name: string, values: { number })
	return {
		type = "element",
		typeName = "Series",
		props = { name = name, values = values },
		partial = false,
		hasDynamicProps = false,
	}
end

local function colNode(label: string, data: any?, key: string?)
	local props: any = { label = label }
	if data ~= nil then
		props.data = data
	end
	if key ~= nil then
		props.key = key
	end
	return {
		type = "element",
		typeName = "Col",
		props = props,
		partial = false,
		hasDynamicProps = false,
	}
end

local function walk(node: any, fn: (any) -> ())
	if type(node) ~= "table" or node.kind == nil then
		return
	end
	fn(node)
	for _, child in node.children or {} do
		walk(child, fn)
	end
end

local function findAll(node: any, predicate: (any) -> boolean): { any }
	local out = {}
	walk(node, function(item: any)
		if predicate(item) then
			table.insert(out, item)
		end
	end)
	return out
end

local function textLabels(node: any): { string }
	local out = {}
	walk(node, function(item: any)
		if item.kind == "host" and item.class == "TextLabel" then
			table.insert(out, tostring(item.props.Text))
		end
	end)
	return out
end

local function hasText(node: any, wanted: string): boolean
	for _, text in textLabels(node) do
		if text == wanted then
			return true
		end
	end
	return false
end

local function approx(actual: number, expected: number, label: string)
	local tolerance = math.max(0.01, math.abs(expected) * 0.001)
	if math.abs(actual - expected) > tolerance then
		error(string.format("%s: expected %.3f, got %.3f", label, expected, actual), 2)
	end
end

return function(it)
	it("keeps the spec prop names and order", function()
		T.eq(TableComponent.props[1][1], "columns")
		T.eq(TableComponent.props[2][1], "rows")
		T.eq(#TableComponent.props, 2)
		T.eq(ColComponent.props[1][1], "label")
		T.eq(ColComponent.props[2][1], "data")
		T.eq(ColComponent.props[3][1], "key")
		T.eq(BarChartComponent.props[1][1], "labels")
		T.eq(BarChartComponent.props[2][1], "series")
		T.eq(BarChartComponent.props[3][1], "title")
		T.eq(LineChartComponent.props[1][1], "labels")
		T.eq(LineChartComponent.props[2][1], "series")
		T.eq(LineChartComponent.props[3][1], "title")
		T.eq(SeriesComponent.props[1][1], "name")
		T.eq(SeriesComponent.props[2][1], "values")
	end)

	it("Table renders headers and cells for object rows, array rows, and inline column data", function()
		local objectTable = TableComponent.component({
			columns = {
				colNode("Item", nil, "name"),
				colNode("Qty", nil, "qty"),
			},
			rows = {
				{ name = "Iron Sword", qty = 1 },
				{ name = "Health Potion", qty = 12 },
			},
		}, makeCtx())

		T.ok(objectTable ~= nil, "object table rendered")
		local objectTexts = textLabels(objectTable)
		T.eq(objectTexts[1], "Item")
		T.eq(objectTexts[2], "Qty")
		T.ok(hasText(objectTable, "Iron Sword"), "object cell name")
		T.ok(hasText(objectTable, "Health Potion"), "second object cell name")
		T.ok(hasText(objectTable, "1"), "object number cell")
		T.ok(hasText(objectTable, "12"), "second object number cell")

		local header = findAll(objectTable, function(item)
			return item.kind == "host" and item.props.Name == "Header"
		end)[1]
		T.ok(header ~= nil, "header row exists")
		T.eq(header.props.BackgroundColor3, theme.color.surfaceAlt)
		local headerLabel = findAll(objectTable, function(item)
			return item.kind == "host" and item.class == "TextLabel" and item.props.Text == "Item"
		end)[1]
		T.eq(headerLabel.props.FontFace, theme.font.heading, "header uses heading font")

		local rows = findAll(objectTable, function(item)
			return item.kind == "host" and item.props.Name == "Row"
		end)
		T.eq(#rows, 2)
		T.ok(rows[1].props.BackgroundColor3 ~= rows[2].props.BackgroundColor3, "alternating row tint")

		local numberLabel = findAll(objectTable, function(item)
			return item.kind == "host" and item.class == "TextLabel" and item.props.Text == "12"
		end)[1]
		T.eq(numberLabel.props.TextXAlignment, roblox.Enum.TextXAlignment.Right, "numbers right-aligned")
		local nameLabel = findAll(objectTable, function(item)
			return item.kind == "host" and item.class == "TextLabel" and item.props.Text == "Iron Sword"
		end)[1]
		T.eq(nameLabel.props.TextXAlignment, roblox.Enum.TextXAlignment.Left)

		local arrayTable = TableComponent.component({
			columns = {
				colNode("A", nil, "a"),
				colNode("B", nil, "b"),
			},
			rows = {
				{ "alpha", 10 },
				{ "beta", 20 },
			},
		}, makeCtx())
		T.ok(hasText(arrayTable, "alpha"), "array row cell A")
		T.ok(hasText(arrayTable, "beta"), "array row cell B")
		T.ok(hasText(arrayTable, "10"), "array row numeric cell")
		T.ok(hasText(arrayTable, "20"), "array row second numeric cell")
		T.eq(#findAll(arrayTable, function(item)
			return item.kind == "host" and item.props.Name == "Row"
		end), 2)

		local inlineTable = TableComponent.component({
			columns = {
				colNode("Name", { "Sword", "Potion" }),
				colNode("Price", { 100, 25 }),
			},
		}, makeCtx())
		T.ok(hasText(inlineTable, "Sword"), "inline data cell 1")
		T.ok(hasText(inlineTable, "Potion"), "inline data cell 2")
		T.ok(hasText(inlineTable, "100"), "inline data number")
		T.ok(hasText(inlineTable, "25"), "inline data second number")
		T.eq(#findAll(inlineTable, function(item)
			return item.kind == "host" and item.props.Name == "Row"
		end), 2)
	end)

	it("Table scrolls wide columns horizontally and caps visible rows at eight", function()
		local columns = {
			colNode("Column One"),
			colNode("Column Two"),
			colNode("Column Three"),
			colNode("Column Four"),
			colNode("Column Five"),
			colNode("Column Six"),
		}
		local rows = {}
		for index = 1, 12 do
			rows[index] = { "a" .. tostring(index), "b", "c", "d", "e", "f" }
		end
		local node = TableComponent.component({ columns = columns, rows = rows }, makeCtx())
		local scroll = findAll(node, function(item)
			return item.kind == "host" and item.class == "ScrollingFrame"
		end)[1]
		T.ok(scroll ~= nil, "scrolling frame exists")
		T.eq(scroll.props.AutomaticCanvasSize, roblox.Enum.AutomaticSize.Y)
		T.ok(scroll.props.CanvasSize.X.Offset > 358, "canvas is wider than the phone panel")
		T.ok(scroll.props.CanvasSize.Y.Offset > node.props.Size.Y.Offset, "content taller than visible rows")
		T.eq(#findAll(node, function(item)
			return item.kind == "host" and item.props.Name == "Row"
		end), 12)
		T.ok(node.props.Size.Y.Offset > 0, "table has a fixed visible height")
	end)

	it("Table, BarChart, LineChart show No data when empty", function()
		local emptyTable = TableComponent.component({ columns = { colNode("Name", {}) } }, makeCtx())
		T.ok(hasText(emptyTable, "No data"), "empty table label")

		local emptyBar = BarChartComponent.component({ labels = {}, series = {} }, makeCtx())
		T.ok(hasText(emptyBar, "No data"), "empty bar chart label")
		local emptyBarValues =
			BarChartComponent.component({ labels = { "A" }, series = { seriesNode("One", {}) } }, makeCtx())
		T.ok(hasText(emptyBarValues, "No data"), "bar chart without values label")

		local emptyLine = LineChartComponent.component({ labels = {}, series = {} }, makeCtx())
		T.ok(hasText(emptyLine, "No data"), "empty line chart label")
		local emptyLineValues =
			LineChartComponent.component({ labels = { "A" }, series = { seriesNode("One", {}) } }, makeCtx())
		T.ok(hasText(emptyLineValues, "No data"), "line chart without values label")
	end)

	it(
		"BarChart draws proportional bars, series tones, rounded tops, ticks, legend, and staggered grow tweens",
		function()
			local node = BarChartComponent.component({
				labels = { "A", "B", "C" },
				series = { seriesNode("Damage", { 10, 20, 30 }) },
				title = "Damage",
			}, makeCtx())
			T.ok(node ~= nil, "bar chart rendered")
			local bars = findAll(node, function(item)
				return item.kind == "host" and item.props.Name == "Bar"
			end)
			T.eq(#bars, 3, "one Frame per bar")

			local h1 = bars[1].props.Size.Y.Offset
			local h2 = bars[2].props.Size.Y.Offset
			local h3 = bars[3].props.Size.Y.Offset
			T.ok(h1 > 0 and h2 > h1 and h3 > h2, "bar heights grow with values")
			approx(h2 / h1, 2, "bar 2 proportional to bar 1")
			approx(h3 / h1, 3, "bar 3 proportional to bar 1")

			for _, bar in bars do
				T.eq(bar.props.BackgroundColor3, theme.tone.primary.fill, "single series primary tone")
				local corner = findAll(bar, function(item)
					return item.kind == "host" and item.class == "UICorner"
				end)[1]
				T.ok(corner ~= nil, "bar has UICorner")
				T.ok(bar.props.Enter ~= nil, "bar has grow tween")
				T.eq(bar.props.Enter.from.Size.Y.Offset, 0, "bars grow from zero height")
			end
			T.ok(bars[2].props.Enter.info.DelayTime > bars[1].props.Enter.info.DelayTime, "staggered delay")
			T.ok(
				bars[3].props.Enter.info.DelayTime > bars[2].props.Enter.info.DelayTime,
				"staggered delay increases"
			)

			T.eq(#findAll(node, function(item)
				return item.kind == "host" and item.props.Name == "AxisLabel"
			end) > 0, true, "axis tick labels")
			T.ok(hasText(node, "Damage"), "title shown")

			local grouped = BarChartComponent.component({
				labels = { "A", "B" },
				series = {
					seriesNode("Dealt", { 10, 20 }),
					seriesNode("Taken", { 5, 15 }),
				},
			}, makeCtx())
			local groupedBars = findAll(grouped, function(item)
				return item.kind == "host" and item.props.Name == "Bar"
			end)
			T.eq(#groupedBars, 4, "grouped bars for two series")
			T.eq(groupedBars[1].props.BackgroundColor3, theme.tone.primary.fill)
			T.eq(groupedBars[2].props.BackgroundColor3, theme.tone.success.fill)
			T.eq(groupedBars[3].props.BackgroundColor3, theme.tone.primary.fill)
			T.eq(groupedBars[4].props.BackgroundColor3, theme.tone.success.fill)
			approx(
				groupedBars[1].props.Size.Y.Offset / groupedBars[2].props.Size.Y.Offset,
				2,
				"series groups share scale"
			)
			approx(
				groupedBars[2].props.Size.Y.Offset / groupedBars[1].props.Size.Y.Offset,
				0.5,
				"series 2 proportional"
			)
			T.ok(hasText(grouped, "Dealt") and hasText(grouped, "Taken"), "legend chips present")
		end
	)

	it("LineChart draws n-1 rotated segments and n dots with series tones and legend", function()
		local node = LineChartComponent.component({
			labels = { "A", "B", "C", "D" },
			series = { seriesNode("Trend", { 1, 3, 2, 4 }) },
		}, makeCtx())
		T.ok(node ~= nil, "line chart rendered")
		local segments = findAll(node, function(item)
			return item.kind == "host" and item.props.Name == "Segment"
		end)
		local dots = findAll(node, function(item)
			return item.kind == "host" and item.props.Name == "Dot"
		end)
		T.eq(#segments, 3, "n-1 segments")
		T.eq(#dots, 4, "one dot per point")
		for _, segment in segments do
			T.eq(segment.props.BackgroundColor3, theme.tone.primary.fill, "segment primary tone")
			T.ok(segment.props.Rotation ~= nil, "segment rotated")
			T.ok(segment.props.Size.X.Offset > 0, "segment has length")
			T.ok(segment.props.Size.Y.Offset > 0, "segment has thickness")
		end
		for _, dot in dots do
			T.eq(dot.props.BackgroundColor3, theme.tone.primary.fill, "dot primary tone")
		end

		local grouped = LineChartComponent.component({
			labels = { "A", "B", "C" },
			series = {
				seriesNode("Dealt", { 1, 2, 3 }),
				seriesNode("Taken", { 3, 2, 1 }),
			},
		}, makeCtx())
		local groupedSegments = findAll(grouped, function(item)
			return item.kind == "host" and item.props.Name == "Segment"
		end)
		local groupedDots = findAll(grouped, function(item)
			return item.kind == "host" and item.props.Name == "Dot"
		end)
		T.eq(#groupedSegments, 4, "two series of three points make 4 segments")
		T.eq(#groupedDots, 6, "two series of three points make 6 dots")
		local primary, success = 0, 0
		for _, segment in groupedSegments do
			if segment.props.BackgroundColor3 == theme.tone.primary.fill then
				primary += 1
			elseif segment.props.BackgroundColor3 == theme.tone.success.fill then
				success += 1
			end
		end
		T.eq(primary, 2, "first series primary tone")
		T.eq(success, 2, "second series success tone")
		T.ok(hasText(grouped, "Dealt") and hasText(grouped, "Taken"), "line legend chips present")
	end)

	it("Series and Col render nothing on their own", function()
		T.eq(SeriesComponent.component({ name = "One", values = { 1, 2 } }, makeCtx()), nil)
		T.eq(ColComponent.component({ label = "Name", data = { "a" } }, makeCtx()), nil)
	end)
end
