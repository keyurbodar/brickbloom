--!nonstrict
-- Safety tests for UTF-8 text slicing and non-finite numeric props.

local T = require("../t")
local rb = require("@lune/roblox")

local env: any = getfenv()
env.Color3 = rb.Color3
env.Font = rb.Font
env.Enum = rb.Enum
env.UDim2 = rb.UDim2
env.UDim = rb.UDim
env.Vector2 = rb.Vector2
env.ColorSequence = rb.ColorSequence
env.ColorSequenceKeypoint = rb.ColorSequenceKeypoint
env.Rect = rb.Rect
if rb.TweenInfo ~= nil then
	env.TweenInfo = rb.TweenInfo
else
	env.TweenInfo = {
		new = function(
			time: number?,
			easingStyle: any?,
			easingDirection: any?,
			repeatCount: number?,
			reverses: boolean?,
			delayTime: number?
		)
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
end

local Themes = require("../../src/OpenUI/themes")
local TextUtil = require("../../src/OpenUI/components/text-util")
local Progress = require("../../src/OpenUI/components/Progress")
local StatBar = require("../../src/OpenUI/components/StatBar")
local Objective = require("../../src/OpenUI/components/Objective")
local Grid = require("../../src/OpenUI/components/Grid")

local theme = Themes.clean

local function makeCtx(viewportWidth: number?): any
	local states: { [string]: any } = {}
	return {
		theme = theme,
		platform = {
			viewport = Vector2.new(viewportWidth or 1280, 720),
			touch = false,
			gamepad = false,
		},
		isStreaming = false,
		scope = {},
		trigger = function() end,
		render = function()
			return nil
		end,
		renderList = function(): { any }
			return {}
		end,
		state = function(name: string, initial: any): (any, (any) -> ())
			if states[name] == nil then
				states[name] = initial
			end
			return states[name], function(nextValue: any)
				states[name] = nextValue
			end
		end,
		field = function(_name: string, binding: any)
			return { value = binding, setValue = function() end, isReactive = false }
		end,
	}
end

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function checkFiniteNumber(value: any, label: string)
	T.ok(isFinite(value), label .. " must be finite (got " .. tostring(value) .. ")")
end

local function checkUdim2(value: any, label: string)
	if value == nil or (type(value) ~= "userdata" and type(value) ~= "table") then
		return
	end
	local ok, err = pcall(function()
		checkFiniteNumber(value.X.Scale, label .. ".X.Scale")
		checkFiniteNumber(value.X.Offset, label .. ".X.Offset")
		checkFiniteNumber(value.Y.Scale, label .. ".Y.Scale")
		checkFiniteNumber(value.Y.Offset, label .. ".Y.Offset")
	end)
	if not ok then
		error(label .. ": " .. tostring(err), 2)
	end
end

local function checkFiniteTree(node: any, label: string)
	if type(node) ~= "table" then
		return
	end
	if node.kind == "host" then
		local props = node.props or {}
		checkUdim2(props.Size, label .. ".Size")
		checkUdim2(props.Position, label .. ".Position")
		checkUdim2(props.CellSize, label .. ".CellSize")
	end
	for _, child in ipairs(node.children or {}) do
		checkFiniteTree(child, label)
	end
end

local function findNamed(node: any, name: string): any
	if type(node) ~= "table" then
		return nil
	end
	if node.kind == "host" and node.props ~= nil and node.props.Name == name then
		return node
	end
	for _, child in ipairs(node.children or {}) do
		local found = findNamed(child, name)
		if found ~= nil then
			return found
		end
	end
	return nil
end

local function checkFillFraction(node: any, label: string)
	local fill = findNamed(node, "Fill")
	if fill == nil then
		return
	end
	local scale = fill.props.Size.X.Scale
	checkFiniteNumber(scale, label .. ".Fill.Size.X.Scale")
	T.ok(scale >= 0 and scale <= 1, label .. " fill fraction must be clamped to 0..1")
end

return function(it)
	it("firstChar returns the first UTF-8 codepoint and uppercases only ASCII", function()
		T.eq(TextUtil.firstChar("abc"), "A")
		T.eq(TextUtil.firstChar("1abc"), "1")
		T.eq(TextUtil.firstChar(""), "?")
		T.eq(TextUtil.firstChar("!abc"), "!")
		T.eq(TextUtil.firstChar("⚔️"), "⚔")
		T.eq(TextUtil.firstChar("🔥"), "🔥")
		T.eq(TextUtil.firstChar("鍛冶屋"), "鍛")
		T.eq(TextUtil.firstChar("حداد"), "ح")
		T.eq(utf8.len(TextUtil.firstChar("⚔️")), 1)
		T.eq(utf8.len(TextUtil.firstChar("鍛冶屋")), 1)
		T.eq(utf8.len(TextUtil.firstChar("حداد")), 1)
	end)

	it("firstChar falls back to the first ASCII letter or digit for invalid UTF-8", function()
		T.eq(TextUtil.firstChar(string.char(0xFF, 0xFE)), "?")
		T.eq(TextUtil.firstChar(string.char(0xFF) .. "abc"), "A")
		T.eq(TextUtil.firstChar(string.char(0xC3) .. "7x"), "7")
		T.eq(TextUtil.firstChar(string.char(0xFF) .. "!z"), "Z")
	end)

	it("truncate slices codepoints and preserves ellipsis behavior", function()
		T.eq(TextUtil.truncate("abcdef", 4, "…"), "abc…")
		T.eq(TextUtil.truncate("abcdef", 4, ""), "abcd")
		T.eq(TextUtil.truncate("abc", 4, "…"), "abc")
		T.eq(TextUtil.truncate("abcdef", 1, "…"), "…")
		T.eq(TextUtil.truncate("abcdef", 0, "…"), "")
		T.eq(TextUtil.truncate("🔥🔥🔥", 2, "…"), "🔥…")
		T.eq(TextUtil.truncate("⚔️abc", 2, ""), "⚔️")
		T.eq(utf8.len(TextUtil.truncate("⚔️abc", 2, "")), 2)
		T.eq(TextUtil.truncate("鍛冶屋", 2, "…"), "鍛…")
		T.eq(utf8.len(TextUtil.truncate("鍛冶屋", 2, "…")), 2)
		T.eq(TextUtil.truncate("鍛冶屋", 3, ""), "鍛冶屋")
		T.eq(TextUtil.truncate("حداد", 3, "…"), "حد…")
		T.eq(utf8.len(TextUtil.truncate("حداد", 3, "…")), 3)
		local invalid = string.char(0xFF) .. "abcdef"
		T.eq(TextUtil.truncate(invalid, 4, ""), string.char(0xFF) .. "abc")
	end)

	it("finiteNumber rejects non-finite values and parses finite strings", function()
		T.eq(TextUtil.finiteNumber(12), 12)
		T.eq(TextUtil.finiteNumber("12"), 12)
		T.eq(TextUtil.finiteNumber("-3.5"), -3.5)
		T.eq(TextUtil.finiteNumber("Infinity"), nil)
		T.eq(TextUtil.finiteNumber("inf"), nil)
		T.eq(TextUtil.finiteNumber("-inf"), nil)
		T.eq(TextUtil.finiteNumber("nan"), nil)
		T.eq(TextUtil.finiteNumber("NaN"), nil)
		T.eq(TextUtil.finiteNumber(1e309), nil)
		T.eq(TextUtil.finiteNumber(math.huge), nil)
		T.eq(TextUtil.finiteNumber(-math.huge), nil)
		T.eq(TextUtil.finiteNumber(nil), nil)
		T.eq(TextUtil.finiteNumber(true), nil)
		T.eq(TextUtil.finiteNumber({}), nil)
	end)

	it("Progress and StatBar keep ratios and sizes finite for non-finite values", function()
		local progressCases = {
			{ value = math.huge, max = 100 },
			{ value = 50, max = math.huge },
			{ value = 50, max = -math.huge },
			{ value = 50, max = 0 },
			{ value = "Infinity", max = 100 },
			{ value = 50, max = "Infinity" },
			{ value = 50, max = "NaN" },
			{ value = 50, max = 100 },
		}
		for index, case in ipairs(progressCases) do
			local progress = Progress.component({ value = case.value, max = case.max }, makeCtx())
			checkFiniteTree(progress, "Progress case " .. tostring(index))
			checkFillFraction(progress, "Progress case " .. tostring(index))

			local statBar = StatBar.component({
				label = "Health",
				value = case.value,
				max = case.max,
			}, makeCtx())
			checkFiniteTree(statBar, "StatBar case " .. tostring(index))
			checkFillFraction(statBar, "StatBar case " .. tostring(index))
		end
	end)

	it("Objective keeps progress ratio and sizes finite for non-finite values", function()
		local objectiveCases = {
			{ progress = math.huge, goal = 10 },
			{ progress = 5, goal = math.huge },
			{ progress = 5, goal = 0 },
			{ progress = "Infinity", goal = 10 },
			{ progress = 5, goal = "Infinity" },
			{ progress = 5, goal = "NaN" },
			{ progress = 5, goal = 10 },
		}
		for index, case in ipairs(objectiveCases) do
			local objective = Objective.component({
				text = "Defeat slimes",
				progress = case.progress,
				goal = case.goal,
			}, makeCtx())
			checkFiniteTree(objective, "Objective case " .. tostring(index))
			checkFillFraction(objective, "Objective case " .. tostring(index))
		end
	end)

	it("Grid clamps columns to an integer 1..8 and keeps the default for non-finite values", function()
		local function columnsFor(raw: any): number
			local ctx = makeCtx(1280)
			local node = Grid.component({ columns = raw, children = {} }, ctx)
			checkFiniteTree(node, "Grid columns=" .. tostring(raw))
			local layout = findNamed(node, "GridLayout")
			T.ok(layout ~= nil, "GridLayout exists")
			local cellSize = layout.props.CellSize
			local scale = cellSize.X.Scale
			checkFiniteNumber(scale, "Grid CellSize.X.Scale")
			checkFiniteNumber(cellSize.X.Offset, "Grid CellSize.X.Offset")
			T.ok(scale > 0 and scale <= 1, "Grid column scale must be in (0, 1]")
			local columns = math.floor(1 / scale + 0.5)
			T.ok(columns >= 1 and columns <= 8, "Grid columns must be clamped to 1..8")
			return columns
		end

		T.eq(columnsFor(1e12), 8)
		T.eq(columnsFor(0), 2)
		T.eq(columnsFor(-3), 2)
		T.eq(columnsFor(math.huge), 2)
		T.eq(columnsFor("Infinity"), 2)
		T.eq(columnsFor("NaN"), 2)
		T.eq(columnsFor(3), 3)
		T.eq(columnsFor("4"), 4)
	end)
end
