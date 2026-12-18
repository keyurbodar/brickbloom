--!strict
-- BarChart: grouped vertical bars with theme tones, axis ticks and a legend.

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

local function withDelay(enter: any, delay: number): any
	if delay <= 0 then
		return enter
	end
	local base = enter.info
	local ok, info = pcall(function()
		return TweenInfo.new(
			base.Time,
			base.EasingStyle,
			base.EasingDirection,
			base.RepeatCount,
			base.Reverses,
			delay
		)
	end)
	if not ok or info == nil then
		return enter
	end
	return { from = enter.from, info = info }
end

local function delayStep(theme: any): number
	local ok, value = pcall(function()
		return theme.motion.fast.Time * 0.5
	end)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	return 0.04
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
		name = "BarChart",
		padding = theme.space.lg,
		radius = theme.radius.lg,
	}, P.stack(theme, { name = "BarChartBody", direction = "column", gap = theme.space.sm }, children))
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

	local minValue, maxValue = 0, 0
	for _, item in ipairs(series) do
		for vi = 1, #item.values do
			local value = item.values[vi]
			if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
				if value < minValue then
					minValue = value
				end
				if value > maxValue then
					maxValue = value
				end
			end
		end
	end
	local scale = ChartGeometry.niceScale(minValue, maxValue, maxTicks)
	local axisWidth = axisWidthFor(theme, scale, available)
	local plotWidth = math.max(theme.space.xl * 3, available - axisWidth - theme.space.xs)
	local result = ChartGeometry.bars(labels, series, plotWidth, plotHeight, { maxTicks = maxTicks })
	local axis = result.axis

	local plotChildren: { any } = {}
	local axisLabels: { any } = {}
	local gridThickness = math.max(1, theme.stroke.thin * 0.5)
	local tickHeight = theme.text.xs + theme.space.xs
	local span = axis.max - axis.min

	for _, tick in axis.ticks do
		local fraction = if span > 0 then (axis.max - tick) / span else 0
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

	local step = delayStep(theme)
	for barIndex, bar in ipairs(result.bars) do
		local tone = toneFor(theme, bar.seriesIndex)
		local radius = math.max(0, math.min(theme.radius.sm, bar.w / 2, bar.h / 2))
		local startY = if bar.value >= 0 then bar.y + bar.h else bar.y
		local enter = withDelay(
			positionedEnter(theme, {
				Size = UDim2.fromOffset(bar.w, 0),
				Position = UDim2.fromOffset(bar.x, startY),
			}),
			(barIndex - 1) * step
		)
		table.insert(
			plotChildren,
			V.h("Frame", {
				Name = "Bar",
				Key = "bar:" .. tostring(bar.seriesIndex) .. ":" .. tostring(bar.labelIndex),
				BackgroundColor3 = tone.fill,
				BackgroundTransparency = 0,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(bar.w, bar.h),
				Position = UDim2.fromOffset(bar.x, bar.y),
				ZIndex = 3,
				Active = false,
				Enter = enter,
			}, {
				V.h("UICorner", { CornerRadius = UDim.new(0, radius) }),
			})
		)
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
	})

	local categoryHeight = theme.text.xs + theme.space.sm
	local categoryLabels: { any } = {}
	local count = #labels
	local slotWidth = if count > 0 then plotWidth / count else plotWidth
	local phone = viewportWidth(ctx) <= 430
	local maxChars = math.max(1, math.floor((slotWidth - theme.space.xs) / (theme.text.xs * 0.58)))
	if phone then
		maxChars = math.min(maxChars, 8)
	end
	for index = 1, count do
		local labelWidth = math.max(theme.space.xs, slotWidth - theme.space.xs)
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
			}, axisWidth + (index - 1) * slotWidth + theme.space.xs / 2, plotHeight + theme.space.xs)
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
		name = "BarChart",
		padding = theme.space.md,
		radius = theme.radius.lg,
	}, P.stack(theme, { name = "BarChartBody", direction = "column", gap = theme.space.sm }, children))
end

return {
	name = "BarChart",
	description = "Vertical bar chart for comparing values across categories.",
	props = {
		{
			"labels",
			{
				type = "array",
				items = { type = "string" },
			},
			required = true,
			description = "X-axis category labels.",
		},
		{
			"series",
			{
				type = "array",
				items = { ["$ref"] = "#/$defs/Series" },
			},
			required = true,
			description = "Data series to draw as bars.",
		},
		{
			"title",
			{ type = "string" },
			description = "Optional chart title.",
		},
	},
	component = component,
}
