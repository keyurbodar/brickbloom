--!strict
-- LineChart: thin rotated line segments and dots with theme tones, axis ticks and a legend.

local ChartGeometry = require("./chart-geometry")
local Js = require("../lang/js")
local P = require("./primitives")
local V = require("../render/vnode")

local TONE_ORDER = { "primary", "success", "warning", "info", "danger" }

local function asList(value: any): { any }
	if value == nil or Js.isNullish(value) then
		return {}
	end
	if type(value) ~= "table" then
		return {}
	end
	return value
end

local function entryProps(entry: any, typeName: string): any
	if type(entry) ~= "table" or entry == Js.null then
		return nil
	end
	if entry.type == "element" and entry.props ~= nil then
		return entry.props
	end
	if entry.typeName == typeName and entry.props ~= nil then
		return entry.props
	end
	return entry
end

local function extractLabels(raw: any): { string }
	local list = asList(raw)
	local labels: { string } = {}
	for index = 1, #list do
		local label = list[index]
		if label == nil or Js.isNullish(label) then
			label = ""
		end
		labels[index] = tostring(label)
	end
	return labels
end

local function extractSeries(raw: any): ({ { name: string, values: { any } } }, boolean)
	local list = asList(raw)
	local series = {}
	local hasValue = false
	for index = 1, #list do
		local entry = entryProps(list[index], "Series")
		if type(entry) == "table" then
			local name = ""
			if entry.name ~= nil and not Js.isNullish(entry.name) then
				name = tostring(entry.name)
			end
			local values = asList(entry.values)
			if #values == 0 and entry[1] ~= nil then
				values = entry
			end
			local finite = false
			for vi = 1, #values do
				local value = values[vi]
				if
					type(value) == "number"
					and value == value
					and value ~= math.huge
					and value ~= -math.huge
				then
					finite = true
					break
				end
			end
			if finite then
				hasValue = true
			end
			if name == "" then
				name = "Series " .. tostring(#series + 1)
			end
			table.insert(series, { name = name, values = values })
		end
	end
	return series, hasValue
end

local function toneFor(theme: any, index: number): any
	local name = TONE_ORDER[((index - 1) % #TONE_ORDER) + 1]
	local tone = theme.tone[name]
	if tone ~= nil then
		return tone
	end
	return theme.tone.neutral or theme.tone.primary
end

local function viewportWidth(ctx: any): number
	local platform = if type(ctx) == "table" then ctx.platform else nil
	local viewport = if type(platform) == "table" then platform.viewport else nil
	if viewport ~= nil then
		local ok, width = pcall(function()
			return viewport.X
		end)
		if ok and type(width) == "number" and width > 0 then
			return width
		end
	end
	return 390
end

local function chartWidth(ctx: any, theme: any): number
	local available = viewportWidth(ctx) - theme.space.lg * 2 - theme.space.md * 2
	return math.max(theme.space.xl * 5, available)
end

local function plotHeightFor(theme: any): number
	return math.clamp(theme.space.xl * 8, 180, 220)
end

local function axisWidthFor(theme: any, axis: any, available: number): number
	local longest = 1
	for _, tick in axis.ticks do
		local text = ChartGeometry.formatTick(tick)
		if #text > longest then
			longest = #text
		end
	end
	local width = math.ceil(longest * theme.text.xs * 0.62) + theme.space.sm
	local minWidth = theme.space.xl * 2
	local maxWidth = math.max(minWidth, math.min(theme.space.xl * 4, math.floor(available * 0.35)))
	return math.min(math.max(width, minWidth), maxWidth)
end

local function truncate(text: string, maxChars: number): string
	if maxChars < 1 then
		maxChars = 1
	end
	if #text <= maxChars then
		return text
	end
	if maxChars == 1 then
		return "…"
	end
	return string.sub(text, 1, maxChars - 1) .. "…"
end

local function textAt(theme: any, opts: any, x: number, y: number): any
	local options = table.clone(opts)
	options.animated = false
	local node = P.text(theme, options)
	local enter = P.enter(theme).Enter
	node.props.Position = UDim2.fromOffset(x, y)
	node.props.Enter = {
		from = {
			TextTransparency = 1,
			Position = UDim2.fromOffset(x, y + theme.space.xs),
		},
		info = enter.info,
	}
	return node
end

local function positionedEnter(theme: any, fromProps: { [string]: any }): any
	local base = P.enter(theme).Enter
	local from: { [string]: any } = {}
	for key, value in base.from do
		from[key] = value
	end
	for key, value in fromProps do
		from[key] = value
	end
	return { from = from, info = base.info }
end

local function headerNodes(theme: any, props: any, series: any): { any }
	local children: { any } = {}
	if props.title ~= nil and not Js.isNullish(props.title) then
		local title = tostring(props.title)
		if title ~= "" then
			table.insert(
				children,
				P.text(theme, {
					name = "Title",
					text = title,
					role = "heading",
					size = "md",
					color = theme.color.text,
					align = "left",
					wrap = true,
				})
			)
		end
	end
	if #series > 1 then
		local chips: { any } = {}
		for index, item in ipairs(series) do
			table.insert(
				chips,
				P.badge(theme, {
					name = "LegendChip",
					text = item.name,
					tone = TONE_ORDER[((index - 1) % #TONE_ORDER) + 1],
				})
			)
		end
		table.insert(
			children,
			P.stack(theme, {
				name = "Legend",
				direction = "row",
				gap = theme.space.sm,
				wrap = true,
			}, chips)
		)
	end
	return children
end

local function emptyView(ctx: any, props: any): any
	local theme = ctx.theme
	local children = headerNodes(theme, props, {})
	table.insert(
		children,
		P.text(theme, {
			name = "Empty",
			text = "No data",
			role = "body",
			size = "md",
			color = theme.color.textMuted,
			align = "center",
		})
	)
	return P.panel(theme, {
		name = "LineChart",
		padding = theme.space.lg,
		radius = theme.radius.lg,
	}, P.stack(theme, { name = "LineChartBody", direction = "column", gap = theme.space.sm }, children))
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local labels = extractLabels(props.labels)
	local series, hasValue = extractSeries(props.series)

	if #labels == 0 or #series == 0 or not hasValue then
		return emptyView(ctx, props)
	end

	local available = chartWidth(ctx, theme)
	local plotHeight = plotHeightFor(theme)
	local maxTicks = 4

	local minValue: number? = nil
	local maxValue: number? = nil
	for _, item in ipairs(series) do
		for vi = 1, #item.values do
			local value = item.values[vi]
			if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
				if minValue == nil or value < minValue then
					minValue = value
				end
				if maxValue == nil or value > maxValue then
					maxValue = value
				end
			end
		end
	end

	local scale = ChartGeometry.niceScale(minValue, maxValue, maxTicks)
	local axisWidth = axisWidthFor(theme, scale, available)
	local plotWidth = math.max(theme.space.xl * 3, available - axisWidth - theme.space.xs)

	local plotChildren: { any } = {}
	local axisLabels: { any } = {}
	local gridThickness = math.max(1, theme.stroke.thin * 0.5)
	local tickHeight = theme.text.xs + theme.space.xs
	local span = scale.max - scale.min

	for _, tick in scale.ticks do
		local fraction = if span > 0 then (scale.max - tick) / span else 0
		local y = math.clamp(fraction * plotHeight, 0, plotHeight)
		table.insert(
			plotChildren,
			V.h("Frame", {
				Name = "GridLine",
				BackgroundColor3 = theme.color.border,
				BackgroundTransparency = 0.55,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(plotWidth, gridThickness),
				Position = UDim2.fromOffset(0, y - gridThickness / 2),
				ZIndex = 2,
				Active = false,
			})
		)
		table.insert(
			axisLabels,
			textAt(theme, {
				name = "AxisLabel",
				text = ChartGeometry.formatTick(tick),
				role = "mono",
				size = "xs",
				color = theme.color.textMuted,
				align = "right",
				wrap = false,
				layoutSize = UDim2.fromOffset(axisWidth - theme.space.xs, tickHeight),
				automaticSize = Enum.AutomaticSize.None,
				zIndex = 6,
			}, 0, y - tickHeight / 2)
		)
	end

	local lineThickness = math.max(2, theme.stroke.thin)
	local dotSize = theme.space.sm
	local dotStroke = math.max(1, theme.stroke.thin * 0.5)
	local segments: { any } = {}
	local dots: { any } = {}

	for seriesIndex, item in ipairs(series) do
		local tone = toneFor(theme, seriesIndex)
		local geometry = ChartGeometry.line(item.values, plotWidth, plotHeight, scale)
		for segIndex, segment in ipairs(geometry.segments) do
			local position = UDim2.fromOffset(segment.cx - segment.length / 2, segment.cy - lineThickness / 2)
			table.insert(
				segments,
				V.h("Frame", {
					Name = "Segment",
					Key = "seg:" .. tostring(seriesIndex) .. ":" .. tostring(segIndex),
					BackgroundColor3 = tone.fill,
					BackgroundTransparency = 0,
					BorderSizePixel = 0,
					Size = UDim2.fromOffset(segment.length, lineThickness),
					Position = position,
					Rotation = segment.rotationDegrees,
					ZIndex = 4,
					Active = false,
					Enter = positionedEnter(theme, { Position = position }),
				}, {
					V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
				})
			)
		end
		for pointIndex, point in ipairs(geometry.points) do
			local x = point.x - dotSize / 2
			local y = point.y - dotSize / 2
			local position = UDim2.fromOffset(x, y)
			table.insert(
				dots,
				V.h("Frame", {
					Name = "Dot",
					Key = "dot:" .. tostring(seriesIndex) .. ":" .. tostring(pointIndex),
					BackgroundColor3 = tone.fill,
					BackgroundTransparency = 0,
					BorderSizePixel = 0,
					Size = UDim2.fromOffset(dotSize, dotSize),
					Position = position,
					ZIndex = 5,
					Active = false,
					Enter = positionedEnter(theme, {
						Position = UDim2.fromOffset(x, y + theme.space.xs),
					}),
				}, {
					V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
					V.h("UIStroke", {
						Color = theme.color.surface,
						Thickness = dotStroke,
						ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
					}),
				})
			)
		end
	end

	local plot = V.h("Frame", {
		Name = "Plot",
		BackgroundColor3 = theme.color.surfaceSunken,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(axisWidth, 0),
		Size = UDim2.fromOffset(plotWidth, plotHeight),
		ClipsDescendants = false,
		ZIndex = 1,
		Active = false,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(0, theme.radius.sm) }),
		plotChildren,
		segments,
		dots,
	})

	local categoryHeight = theme.text.xs + theme.space.sm
	local categoryLabels: { any } = {}
	local count = #labels
	local labelWidth = math.max(theme.space.lg, plotWidth / math.max(count, 1))
	local phone = viewportWidth(ctx) <= 430
	local maxChars = math.max(1, math.floor((labelWidth - theme.space.xs) / (theme.text.xs * 0.58)))
	if phone then
		maxChars = math.min(maxChars, 8)
	end
	for index = 1, count do
		local fraction = if count <= 1 then 0.5 else (index - 1) / (count - 1)
		local centerX = axisWidth + fraction * plotWidth
		local left = math.clamp(centerX - labelWidth / 2, 0, math.max(0, available - labelWidth))
		table.insert(
			categoryLabels,
			textAt(theme, {
				name = "CategoryLabel",
				text = truncate(labels[index], maxChars),
				role = "body",
				size = "xs",
				color = theme.color.textMuted,
				align = "center",
				wrap = false,
				layoutSize = UDim2.fromOffset(labelWidth, categoryHeight),
				automaticSize = Enum.AutomaticSize.None,
				zIndex = 6,
			}, left, plotHeight + theme.space.xs)
		)
	end

	local chartArea = V.h("Frame", {
		Name = "ChartArea",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(available, plotHeight + theme.space.xs + categoryHeight),
		Active = false,
	}, {
		plot,
		axisLabels,
		categoryLabels,
	})

	local children = headerNodes(theme, props, series)
	table.insert(children, chartArea)

	return P.panel(theme, {
		name = "LineChart",
		padding = theme.space.md,
		radius = theme.radius.lg,
	}, P.stack(theme, { name = "LineChartBody", direction = "column", gap = theme.space.sm }, children))
end

return {
	name = "LineChart",
	description = "Line chart for showing trends over time or categories.",
	props = {
		{
			"labels",
			{
				type = "array",
				items = { type = "string" },
			},
			required = true,
			description = "X-axis labels.",
		},
		{
			"series",
			{
				type = "array",
				items = { ["$ref"] = "#/$defs/Series" },
			},
			required = true,
			description = "Data series to draw as lines.",
		},
		{
			"title",
			{ type = "string" },
			description = "Optional chart title.",
		},
	},
	component = component,
}
