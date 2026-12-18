--!strict
-- Pure chart geometry helpers for Brickbloom's native Roblox chart components.
-- No Roblox instances or types are referenced here so the module runs in Lune tests.
--
-- Coordinate convention: pixels with (0, 0) at the top-left, x grows right and
-- y grows down. Roblox Frame.Rotation is measured in degrees clockwise from a
-- horizontal frame pointing right. In this y-down coordinate system that is
-- exactly atan2(dy, dx): a segment rising to the right has dy < 0, so a 45°
-- rise reports -45 degrees (and a 45° fall reports +45 degrees).

export type Scale = {
	min: number,
	max: number,
	step: number,
	ticks: { number },
}

export type Bar = {
	x: number,
	y: number,
	w: number,
	h: number,
	value: number,
	seriesIndex: number,
	labelIndex: number,
}

export type BarOptions = {
	-- Fraction of each label slot reserved for the gap between groups.
	groupGap: number?,
	-- Fraction of each bar slot reserved for the gap between bars in a group.
	barGap: number?,
	maxTicks: number?,
}

export type BarsResult = {
	bars: { Bar },
	axis: Scale,
	baselineY: number,
}

export type Point = {
	x: number,
	y: number,
}

export type LineSegment = {
	cx: number,
	cy: number,
	length: number,
	rotationDegrees: number,
}

export type LineResult = {
	points: { Point },
	segments: { LineSegment },
}

local ChartGeometry = {}

local function isFinite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

-- Coerces an arbitrary value to a finite number, returning nil for nil, NaN,
-- infinities or non-number values.
local function finiteNumber(value: any): number?
	if type(value) ~= "number" then
		return nil
	end
	if not isFinite(value) then
		return nil
	end
	return value
end

local function roundSignificant(value: number, digits: number): number
	if value == 0 or not isFinite(value) then
		return value
	end
	local magnitude = math.floor(math.log10(math.abs(value)))
	local shift = digits - 1 - magnitude
	shift = math.max(-300, math.min(300, shift))
	local factor = 10 ^ shift
	local rounded
	if value > 0 then
		rounded = math.floor(value * factor + 0.5) / factor
	else
		rounded = -math.floor(-value * factor + 0.5) / factor
	end
	if rounded == 0 then
		return 0
	end
	return rounded
end

local function cleanNumber(value: number): number
	return roundSignificant(value, 12)
end

local function niceNum(range: number, round: boolean): number
	local exponent = math.floor(math.log10(range))
	local fraction = range / (10 ^ exponent)
	local niceFraction: number
	if round then
		if fraction < 1.5 - 1e-9 then
			niceFraction = 1
		elseif fraction < 2.5 - 1e-9 then
			niceFraction = 2
		elseif fraction < 3.5 - 1e-9 then
			niceFraction = 2.5
		elseif fraction < 7.5 - 1e-9 then
			niceFraction = 5
		else
			niceFraction = 10
		end
	else
		if fraction <= 1 + 1e-9 then
			niceFraction = 1
		elseif fraction <= 2 + 1e-9 then
			niceFraction = 2
		elseif fraction <= 2.5 + 1e-9 then
			niceFraction = 2.5
		elseif fraction <= 5 + 1e-9 then
			niceFraction = 5
		else
			niceFraction = 10
		end
	end
	return cleanNumber(niceFraction * (10 ^ exponent))
end

function ChartGeometry.niceScale(min: number?, max: number?, maxTicks: number?): Scale
	local lo = finiteNumber(min) or 0
	local hi = finiteNumber(max) or 0
	if lo > hi then
		lo, hi = hi, lo
	end

	-- All-equal data still needs a usable, non-degenerate axis. Extending a
	-- single non-zero value to zero gives bar charts a sensible baseline.
	if lo == hi then
		if lo == 0 then
			lo, hi = 0, 1
		elseif lo > 0 then
			lo, hi = 0, lo
		else
			lo, hi = lo, 0
		end
	end

	local tickCount = finiteNumber(maxTicks) or 5
	tickCount = math.max(2, math.floor(tickCount))
	local intervals = tickCount - 1

	local range = niceNum(hi - lo, false)
	local step = niceNum(range / intervals, true)
	local firstIndex = math.floor(lo / step + 1e-9)
	local lastIndex = math.ceil(hi / step - 1e-9)

	local ticks: { number } = {}
	for index = firstIndex, lastIndex do
		-- Multiplying the integer index by step keeps zero exact and avoids
		-- accumulated floating point drift along the axis.
		table.insert(ticks, cleanNumber(index * step))
	end

	return {
		min = cleanNumber(firstIndex * step),
		max = cleanNumber(lastIndex * step),
		step = cleanNumber(step),
		ticks = ticks,
	}
end

local function formatPlain(value: number): string
	local rounded = roundSignificant(value, 4)
	if rounded == 0 then
		return "0"
	end
	local magnitude = math.floor(math.log10(math.abs(rounded)))
	local decimals = 4 - 1 - magnitude
	if decimals < 0 then
		decimals = 0
	elseif decimals > 10 then
		decimals = 10
	end
	local text = string.format("%." .. tostring(decimals) .. "f", rounded)
	if string.find(text, ".", 1, true) then
		text = string.gsub(text, "0+$", "")
		text = string.gsub(text, "%.$", "")
	end
	if text == "-0" then
		return "0"
	end
	if text == "0" and rounded ~= 0 then
		return string.format("%g", rounded)
	end
	return text
end

function ChartGeometry.formatTick(n: number): string
	if type(n) ~= "number" then
		return ""
	end
	if n ~= n then
		return "NaN"
	end
	if n == math.huge then
		return "∞"
	end
	if n == -math.huge then
		return "-∞"
	end
	if n == 0 then
		return "0"
	end

	local absValue = math.abs(n)
	local scaled = n
	local suffix = ""
	if absValue >= 1e12 then
		suffix = "T"
		scaled = n / 1e12
	elseif absValue >= 1e9 then
		suffix = "B"
		scaled = n / 1e9
	elseif absValue >= 1e6 then
		suffix = "M"
		scaled = n / 1e6
	elseif absValue >= 1e3 then
		suffix = "K"
		scaled = n / 1e3
	end

	-- Rounding can push 999.999K to 1000K; promote it to the next unit.
	if suffix ~= "" and math.abs(roundSignificant(scaled, 4)) >= 1000 then
		if suffix == "K" then
			suffix = "M"
			scaled = n / 1e6
		elseif suffix == "M" then
			suffix = "B"
			scaled = n / 1e9
		elseif suffix == "B" then
			suffix = "T"
			scaled = n / 1e12
		end
	end

	return formatPlain(scaled) .. suffix
end

local function clampRatio(value: any, fallback: number): number
	local numberValue = finiteNumber(value)
	if numberValue == nil then
		return fallback
	end
	return math.max(0, math.min(1, numberValue))
end

-- Accepts either a single flat array of values or an array of series where each
-- series is `{ values = { ... }, name = ... }` or a plain array of values.
local function extractSeries(rawSeries: any): { { any } }
	local result: { { any } } = {}
	if type(rawSeries) ~= "table" then
		return result
	end
	if #rawSeries > 0 and type(rawSeries[1]) == "number" then
		table.insert(result, rawSeries)
		return result
	end
	for _, entry in ipairs(rawSeries) do
		if type(entry) == "table" then
			local entryAny: any = entry
			local values: any = entryAny.values
			if type(values) ~= "table" then
				values = entryAny
			end
			table.insert(result, values)
		end
	end
	return result
end

function ChartGeometry.bars(
	labels: { any },
	series: { any },
	width: number,
	height: number,
	opts: BarOptions?
): BarsResult
	local extracted = extractSeries(series)
	local labelCount = if type(labels) == "table" then #labels else 0
	for _, values in ipairs(extracted) do
		if #values > labelCount then
			labelCount = #values
		end
	end

	local options: any = if type(opts) == "table" then opts else {}
	local groupGap = clampRatio(options.groupGap, 0.2)
	local barGap = clampRatio(options.barGap, 0.1)
	local maxTicks = options.maxTicks

	-- Bars are measured from zero, so zero is always part of the domain.
	local dataMin = 0
	local dataMax = 0
	for _, values in ipairs(extracted) do
		for index = 1, labelCount do
			local value = finiteNumber(values[index])
			if value ~= nil then
				if value < dataMin then
					dataMin = value
				end
				if value > dataMax then
					dataMax = value
				end
			end
		end
	end

	local axis = ChartGeometry.niceScale(dataMin, dataMax, maxTicks)
	local span = axis.max - axis.min
	if span <= 0 then
		span = 1
	end
	local baselineY = math.max(0, math.min(height, height * (axis.max / span)))

	local bars: { Bar } = {}
	local seriesCount = #extracted
	if labelCount <= 0 or seriesCount <= 0 then
		return { bars = bars, axis = axis, baselineY = baselineY }
	end

	local slotWidth = width / labelCount
	local groupWidth = slotWidth * (1 - groupGap)
	local groupLeft = slotWidth * groupGap / 2
	local barSlotWidth = groupWidth / seriesCount
	local barWidth = barSlotWidth * (1 - barGap)
	local barInset = barSlotWidth * barGap / 2

	for labelIndex = 1, labelCount do
		local groupBaseX = (labelIndex - 1) * slotWidth + groupLeft + barInset
		for seriesIndex = 1, seriesCount do
			local values = extracted[seriesIndex]
			local value = finiteNumber(values[labelIndex])
			if value ~= nil then
				local x = groupBaseX + (seriesIndex - 1) * barSlotWidth
				local valueY = height * (axis.max - value) / span
				valueY = math.max(0, math.min(height, valueY))

				local y: number
				local h: number
				if value >= 0 then
					y = valueY
					h = math.max(0, baselineY - valueY)
				else
					-- Negative values grow downward from the zero line.
					y = baselineY
					h = math.max(0, valueY - baselineY)
				end

				table.insert(bars, {
					x = x,
					y = y,
					w = barWidth,
					h = h,
					value = value,
					seriesIndex = seriesIndex,
					labelIndex = labelIndex,
				})
			end
		end
	end

	return {
		bars = bars,
		axis = axis,
		baselineY = baselineY,
	}
end

function ChartGeometry.line(values: { any }, width: number, height: number, scale: Scale?): LineResult
	local cleanValues: { number } = {}
	if type(values) == "table" then
		-- Walk numeric keys via pairs so nil holes and NaN entries are skipped
		-- without ipairs stopping early.
		local indexed: { { number } } = {}
		for key, raw in pairs(values) do
			if type(key) == "number" then
				local value = finiteNumber(raw)
				if value ~= nil then
					table.insert(indexed, { key, value })
				end
			end
		end
		table.sort(indexed, function(a: { number }, b: { number }): boolean
			return a[1] < b[1]
		end)
		for _, entry in ipairs(indexed) do
			table.insert(cleanValues, entry[2])
		end
	end

	local points: { Point } = {}
	local segments: { LineSegment } = {}
	local count = #cleanValues
	if count == 0 then
		return { points = points, segments = segments }
	end

	local axis: Scale
	if scale ~= nil then
		axis = scale
	else
		local dataMin = cleanValues[1]
		local dataMax = cleanValues[1]
		for _, value in ipairs(cleanValues) do
			if value < dataMin then
				dataMin = value
			end
			if value > dataMax then
				dataMax = value
			end
		end
		axis = ChartGeometry.niceScale(dataMin, dataMax)
	end

	local span = axis.max - axis.min
	if span <= 0 then
		span = 1
	end

	for index, value in ipairs(cleanValues) do
		local x = if count == 1 then width / 2 else ((index - 1) / (count - 1)) * width
		local y = height * (axis.max - value) / span
		y = math.max(0, math.min(height, y))
		table.insert(points, { x = x, y = y })
	end

	for index = 1, count - 1 do
		local a = points[index]
		local b = points[index + 1]
		local dx = b.x - a.x
		local dy = b.y - a.y
		local length = math.sqrt(dx * dx + dy * dy)
		local rotationDegrees = if length == 0 then 0 else math.deg(math.atan2(dy, dx))
		table.insert(segments, {
			cx = (a.x + b.x) / 2,
			cy = (a.y + b.y) / 2,
			length = length,
			rotationDegrees = rotationDegrees,
		})
	end

	return { points = points, segments = segments }
end

function ChartGeometry.progress(value: number?, max: number?): number
	if type(value) ~= "number" or type(max) ~= "number" then
		return 0
	end
	if value ~= value or max ~= max then
		return 0
	end
	if max <= 0 then
		return 0
	end
	if value <= 0 then
		return 0
	end
	if value >= max then
		return 1
	end
	return value / max
end

return ChartGeometry
