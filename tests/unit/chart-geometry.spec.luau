--!strict
-- Pure chart geometry tests. All coordinates are pixels with (0, 0) top-left
-- and y growing downward; Roblox Frame.Rotation is degrees clockwise from a
-- right-pointing frame, so atan2(dy, dx) gives negative angles for rising lines.
local T = require("../t")
local Chart = require("../../src/OpenUI/components/chart-geometry")

local EPS = 1e-6

local function close(actual: number, expected: number, label: string?, eps: number?)
	local tolerance = eps or EPS
	if math.abs(actual - expected) > tolerance then
		error(
			string.format(
				"%sexpected %s, got %s (diff %s)",
				if label then label .. ": " else "",
				tostring(expected),
				tostring(actual),
				tostring(math.abs(actual - expected))
			),
			2
		)
	end
end

local function tickText(ticks: { number }): string
	local parts: { string } = {}
	for _, tick in ipairs(ticks) do
		table.insert(parts, tostring(tick))
	end
	return table.concat(parts, ",")
end

local function assertScaleInvariants(axis: { min: number, max: number, step: number, ticks: { number } })
	T.ok(axis.step > 0, "step must be positive")
	T.ok(axis.max > axis.min, "max must exceed min")
	T.ok(#axis.ticks >= 2, "at least two ticks")
	close(axis.ticks[1], axis.min, "first tick equals min")
	close(axis.ticks[#axis.ticks], axis.max, "last tick equals max")
	for index = 1, #axis.ticks do
		local tick = axis.ticks[index]
		T.ok(tick == tick and tick ~= math.huge and tick ~= -math.huge, "tick must be finite")
		if index > 1 then
			close(tick - axis.ticks[index - 1], axis.step, "tick spacing at " .. tostring(index))
		end
	end
end

local function overlaps(a: any, b: any): boolean
	return a.x < b.x + b.w - EPS and b.x < a.x + a.w - EPS and a.y < b.y + b.h - EPS and b.y < a.y + a.h - EPS
end

return function(it)
	it("niceScale rounds (0, 97) to 0..100 with step 20 or 25", function()
		local axis = Chart.niceScale(0, 97)
		assertScaleInvariants(axis)
		close(axis.min, 0, "min")
		close(axis.max, 100, "max")
		T.ok(
			math.abs(axis.step - 20) <= EPS or math.abs(axis.step - 25) <= EPS,
			"expected step 20 or 25, got " .. tostring(axis.step)
		)
		T.ok(#axis.ticks >= 5 and #axis.ticks <= 6, "tick count")
		close(axis.ticks[1], 0, "first tick")
		close(axis.ticks[#axis.ticks], 100, "last tick")
	end)

	it("niceScale handles negative data spanning zero (-30, 70)", function()
		local axis = Chart.niceScale(-30, 70)
		assertScaleInvariants(axis)
		T.ok(axis.min <= -30, "min covers data")
		T.ok(axis.max >= 70, "max covers data")
		local hasZero = false
		for _, tick in ipairs(axis.ticks) do
			if math.abs(tick) <= EPS then
				hasZero = true
			end
		end
		T.ok(hasZero, "ticks must include 0 when data spans it: " .. tickText(axis.ticks))
		close(axis.min, -50, "min")
		close(axis.max, 75, "max")
		close(axis.step, 25, "step")
	end)

	it("niceScale handles a single value and all zeros", function()
		local single = Chart.niceScale(42, 42)
		assertScaleInvariants(single)
		T.ok(single.min <= 42 and single.max >= 42, "single value covered")
		close(single.min, 0, "single min")
		close(single.max, 50, "single max")

		local negative = Chart.niceScale(-7, -7)
		assertScaleInvariants(negative)
		T.ok(negative.min <= -7 and negative.max >= -7, "single negative covered")

		local zeros = Chart.niceScale(0, 0)
		assertScaleInvariants(zeros)
		close(zeros.min, 0, "zeros min")
		close(zeros.max, 1, "zeros max")
		close(zeros.step, 0.25, "zeros step")
		T.eq(zeros.ticks, { 0, 0.25, 0.5, 0.75, 1 })
	end)

	it("niceScale skips NaN and nil inputs", function()
		local fromNil = Chart.niceScale(nil, 50)
		assertScaleInvariants(fromNil)
		close(fromNil.min, 0, "nil min")
		close(fromNil.max, 50, "nil max")

		local fromNaN = Chart.niceScale(0 / 0, 100)
		assertScaleInvariants(fromNaN)
		close(fromNaN.min, 0, "NaN min")
		close(fromNaN.max, 100, "NaN max")

		local bothBad = Chart.niceScale(0 / 0, nil)
		assertScaleInvariants(bothBad)
		close(bothBad.min, 0, "both bad min")
		close(bothBad.max, 1, "both bad max")
	end)

	it("formatTick produces compact labels without float noise", function()
		local cases: { { any } } = {
			{ 950, "950" },
			{ 1200, "1.2K" },
			{ 3400000, "3.4M" },
			{ 0.25, "0.25" },
			{ 0.1 + 0.2, "0.3" },
			{ -1200000, "-1.2M" },
			{ 0, "0" },
			{ -0, "0" },
			{ 1000, "1K" },
			{ 1000000000, "1B" },
			{ 999999, "1M" },
			{ 0.0002, "0.0002" },
		}
		for _, case in ipairs(cases) do
			T.eq(Chart.formatTick(case[1]), case[2], "formatTick(" .. tostring(case[1]) .. ")")
		end
	end)

	it("bars lays out 3 series x 4 labels without overlap inside the box", function()
		local labels = { "Q1", "Q2", "Q3", "Q4" }
		local series = {
			{ name = "A", values = { 10, 20, 15, 25 } },
			{ name = "B", values = { 12, 18, 22, 16 } },
			{ name = "C", values = { 8, 14, 19, 21 } },
		}
		local width, height = 400, 200
		local result = Chart.bars(labels, series, width, height, { groupGap = 0.2, barGap = 0.1 })
		assertScaleInvariants(result.axis)
		T.ok(result.baselineY >= 0 and result.baselineY <= height, "baseline inside box")
		close(result.baselineY, height, "all-positive baseline at bottom")
		T.eq(#result.bars, 12, "bar count")

		for _, bar in ipairs(result.bars) do
			T.ok(bar.x >= -EPS, "bar x left edge inside")
			T.ok(bar.x + bar.w <= width + EPS, "bar right edge inside")
			T.ok(bar.y >= -EPS, "bar top edge inside")
			T.ok(bar.y + bar.h <= height + EPS, "bar bottom edge inside")
			T.ok(bar.h > 0, "positive bar has height")
			-- Slot width 100 * (1 - 0.2) / 3 * (1 - 0.1) = 24.
			close(bar.w, 24, "bar width from gap ratios")
			close(bar.y + bar.h, result.baselineY, "bars rest on zero baseline")
		end

		for i = 1, #result.bars do
			for j = i + 1, #result.bars do
				T.ok(not overlaps(result.bars[i], result.bars[j]), "bars must not overlap")
			end
		end

		for labelIndex = 1, 4 do
			local group: { any } = {}
			for _, bar in ipairs(result.bars) do
				if bar.labelIndex == labelIndex then
					table.insert(group, bar)
				end
			end
			T.eq(#group, 3, "three bars per label")
			for seriesIndex = 1, 3 do
				T.eq(group[seriesIndex].seriesIndex, seriesIndex, "series index order")
				if seriesIndex > 1 then
					T.ok(group[seriesIndex].x > group[seriesIndex - 1].x, "series bars advance right")
				end
			end
		end
	end)

	it("negative bars sit below the baseline", function()
		local labels = { "Up", "Down", "Up2" }
		local series = { { 10, -20, 5 } }
		local width, height = 300, 100
		local result = Chart.bars(labels, series, width, height)
		assertScaleInvariants(result.axis)
		T.ok(result.baselineY > 0 and result.baselineY < height, "mixed sign baseline inside")
		T.eq(#result.bars, 3, "bar count")

		local negativeBar = result.bars[2]
		close(negativeBar.value, -20, "negative value")
		close(negativeBar.y, result.baselineY, "negative bar starts on baseline")
		T.ok(negativeBar.h > 0, "negative bar has height")
		T.ok(negativeBar.y > 0, "negative bar top below y=0")
		T.ok(negativeBar.y + negativeBar.h > result.baselineY + EPS, "negative bar extends down")
		T.ok(negativeBar.y + negativeBar.h <= height + EPS, "negative bar inside box")

		local positiveBar = result.bars[1]
		close(positiveBar.y + positiveBar.h, result.baselineY, "positive bar meets baseline")
		T.ok(positiveBar.y < result.baselineY, "positive bar rises above baseline")
	end)

	it("line spreads points evenly and reports a rising 45 degree segment as -45", function()
		local result = Chart.line({ 0, 10 }, 100, 100, {
			min = 0,
			max = 10,
			step = 5,
			ticks = { 0, 5, 10 },
		})
		T.eq(#result.points, 2, "point count")
		close(result.points[1].x, 0, "p1.x")
		close(result.points[1].y, 100, "p1.y")
		close(result.points[2].x, 100, "p2.x")
		close(result.points[2].y, 0, "p2.y")

		T.eq(#result.segments, 1, "segment count")
		local segment = result.segments[1]
		close(segment.cx, 50, "segment.cx")
		close(segment.cy, 50, "segment.cy")
		close(segment.length, math.sqrt(20000), "segment.length")
		-- Screen y grows downward, so rising dy < 0 and clockwise rotation is -45.
		close(segment.rotationDegrees, -45, "rising segment rotation")
	end)

	it("line handles multiple points, single points, and skips NaN/nil", function()
		local multi = Chart.line({ 0, 5, 10, 15 }, 300, 150, {
			min = 0,
			max = 15,
			step = 5,
			ticks = { 0, 5, 10, 15 },
		})
		T.eq(#multi.points, 4, "point count")
		T.eq(#multi.segments, 3, "segment count")
		for index, point in ipairs(multi.points) do
			close(point.x, (index - 1) * 100, "even x spacing")
			close(point.y, 150 - (index - 1) * 50, "scaled y")
		end
		local first = multi.segments[1]
		close(first.cx, 50, "first segment cx")
		close(first.cy, 125, "first segment cy")
		close(first.length, math.sqrt(100 * 100 + 50 * 50), "first segment length")
		close(first.rotationDegrees, math.deg(math.atan2(-50, 100)), "first segment rotation")

		local single = Chart.line({ 5 }, 100, 100, {
			min = 0,
			max = 10,
			step = 5,
			ticks = { 0, 5, 10 },
		})
		T.eq(#single.points, 1, "single point count")
		T.eq(#single.segments, 0, "single point has no segments")
		close(single.points[1].x, 50, "single point centered x")
		close(single.points[1].y, 50, "single point y")

		local withHoles = Chart.line({ 0, 0 / 0, nil, 10 }, 100, 100, {
			min = 0,
			max = 10,
			step = 5,
			ticks = { 0, 5, 10 },
		})
		T.eq(#withHoles.points, 2, "NaN/nil values skipped")
		T.eq(#withHoles.segments, 1, "remaining points connected")
	end)

	it("progress clamps to 0..1 and is safe for max = 0", function()
		close(Chart.progress(50, 100), 0.5, "half")
		close(Chart.progress(-5, 100), 0, "negative value")
		close(Chart.progress(150, 100), 1, "over max")
		close(Chart.progress(10, 10), 1, "at max")
		close(Chart.progress(5, 0), 0, "zero max")
		close(Chart.progress(0, 0), 0, "zero over zero")
		close(Chart.progress(0 / 0, 10), 0, "NaN value")
	end)
end
