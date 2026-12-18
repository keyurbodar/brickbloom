--!nonstrict
-- Game quest/data components: Quest, Objective, Reward, StatBar, Leaderboard, Countdown, Progress.

local T = require("../t")
local rb = require("@lune/roblox")
local V = require("../../src/OpenUI/render/vnode")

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
local Quest = require("../../src/OpenUI/components/Quest")
local Objective = require("../../src/OpenUI/components/Objective")
local Reward = require("../../src/OpenUI/components/Reward")
local StatBar = require("../../src/OpenUI/components/StatBar")
local Leaderboard = require("../../src/OpenUI/components/Leaderboard")
local Countdown = require("../../src/OpenUI/components/Countdown")
local Progress = require("../../src/OpenUI/components/Progress")

local theme = Themes.clean

local function makeCtx(opts: any?): (any, { any })
	opts = opts or {}
	local triggers: { any } = {}
	local states: { [string]: any } = {}
	local ctx: any = {
		theme = theme,
		platform = {
			viewport = Vector2.new(390, 844),
			touch = opts.touch == true,
			gamepad = false,
		},
		isStreaming = opts.isStreaming == true,
		scope = {},
		trigger = function(label: string, action: any)
			table.insert(triggers, { label = label, action = action })
		end,
		render = function()
			return nil
		end,
		state = function(name: string, initial: any)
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
	ctx.renderList = function(list: any)
		local out = {}
		if type(list) ~= "table" then
			return out
		end
		for _, item in ipairs(list) do
			if type(item) == "table" and item.kind ~= nil then
				table.insert(out, item)
			elseif type(item) == "table" and item.type == "element" then
				if item.typeName == "Objective" then
					table.insert(out, Objective.component(item.props, ctx))
				elseif item.typeName == "Reward" then
					table.insert(out, Reward.component(item.props, ctx))
				else
					table.insert(out, V.h("Frame", { Name = "Child" }))
				end
			end
		end
		return out
	end
	return ctx, triggers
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

local function findNamed(node: any, name: string): any
	return findAll(node, function(item: any)
		return item.kind == "host" and item.props ~= nil and item.props.Name == name
	end)[1]
end

local function findNamedIn(node: any, name: string): any
	return findAll(node, function(item: any)
		return item.kind == "host" and item.props ~= nil and item.props.Name == name
	end)[1]
end

local function approx(actual: number, expected: number, label: string)
	if math.abs(actual - expected) > 0.0001 then
		error(string.format("%s: expected %.4f, got %.4f", label, expected, actual), 2)
	end
end

local function element(typeName: string, props: any): any
	return {
		type = "element",
		typeName = typeName,
		props = props,
		partial = false,
		hasDynamicProps = false,
	}
end

return function(it)
	it("keeps the spec prop names and order", function()
		local questNames = {}
		for i, prop in ipairs(Quest.props) do
			questNames[i] = prop[1]
		end
		T.eq(questNames, { "title", "description", "objectives", "rewards", "action" })
		T.eq(Quest.name, "Quest")
		T.eq(
			Quest.description,
			"Quest offer or tracker with description, objectives, rewards and an optional accept button."
		)

		local objectiveNames = {}
		for i, prop in ipairs(Objective.props) do
			objectiveNames[i] = prop[1]
		end
		T.eq(objectiveNames, { "text", "done", "progress", "goal" })

		local rewardNames = {}
		for i, prop in ipairs(Reward.props) do
			rewardNames[i] = prop[1]
		end
		T.eq(rewardNames, { "icon", "amount", "label" })

		local statBarNames = {}
		for i, prop in ipairs(StatBar.props) do
			statBarNames[i] = prop[1]
		end
		T.eq(statBarNames, { "label", "value", "max", "tone", "icon" })

		local leaderboardNames = {}
		for i, prop in ipairs(Leaderboard.props) do
			leaderboardNames[i] = prop[1]
		end
		T.eq(leaderboardNames, { "rows", "title" })

		local countdownNames = {}
		for i, prop in ipairs(Countdown.props) do
			countdownNames[i] = prop[1]
		end
		T.eq(countdownNames, { "seconds", "label" })

		local progressNames = {}
		for i, prop in ipairs(Progress.props) do
			progressNames[i] = prop[1]
		end
		T.eq(progressNames, { "value", "max", "label" })
	end)

	it("Quest renders a native card with display title, lists and enter tween", function()
		local action = { type = "assistant", name = "AcceptQuest" }
		local ctx, triggers = makeCtx()
		local node = Quest.component({
			title = "The Lost Crystal",
			description = "Recover the shard from the hollow mine.",
			objectives = {
				element("Objective", { text = "Find the mine entrance", done = true }),
				element("Objective", { text = "Collect 3 shards", progress = 1, goal = 3 }),
			},
			rewards = {
				element("Reward", { icon = "🪙", amount = 500, label = "Coins" }),
				element("Reward", { icon = "💎", amount = 10, label = "Gems" }),
			},
			action = action,
		}, ctx)

		T.ok(node.kind == "host" and node.class == "Frame", "root is a frame")
		local root = findNamed(node, "Quest")
		T.ok(root ~= nil, "Quest panel exists")
		local surface = findNamed(node, "Surface")
		T.ok(surface ~= nil and surface.props.Enter ~= nil, "panel has enter tween")
		T.eq(surface.props.Enter.from.BackgroundTransparency, 1)
		T.eq(surface.props.Enter.info, theme.motion.base)

		local title = findNamed(node, "Title")
		T.eq(title.props.Text, "The Lost Crystal")
		T.eq(title.props.FontFace, theme.font.display)
		T.eq(title.props.TextWrapped, true)

		local description = findNamed(node, "Description")
		T.eq(description.props.Text, "Recover the shard from the hollow mine.")
		T.eq(description.props.TextWrapped, true)

		local objectives = findAll(node, function(item: any)
			return item.kind == "host" and item.props ~= nil and item.props.Name == "Objective"
		end)
		T.eq(#objectives, 2)
		local objectiveTexts = findAll(node, function(item: any)
			return item.kind == "host"
				and item.class == "TextLabel"
				and item.props ~= nil
				and item.props.Name == "Text"
		end)
		T.eq(#objectiveTexts, 2)
		T.eq(objectiveTexts[1].props.Text, "<s>Find the mine entrance</s>")
		T.eq(objectiveTexts[2].props.Text, "Collect 3 shards")

		local rewards = findAll(node, function(item: any)
			return item.kind == "host" and item.props ~= nil and item.props.Name == "Reward"
		end)
		T.eq(#rewards, 2)
		T.eq(rewards[1].props.BackgroundColor3, theme.tone.coins.fill)
		T.eq(rewards[2].props.BackgroundColor3, theme.tone.gems.fill)

		local accept = findNamed(node, "AcceptButton")
		T.ok(accept ~= nil and accept.class == "TextButton", "accept button exists")
		T.eq(accept.props.Text, "Accept Quest")
		T.eq(accept.props.Active, true)
		T.eq(#triggers, 0)

		accept.props["@Activated"]()
		T.eq(#triggers, 1)
		T.eq(triggers[1].label, "Accept quest")
		T.eq(triggers[1].action, action)
	end)

	it("Quest hides Accept without an action and disables it while streaming", function()
		local ctx = makeCtx()
		local plain = Quest.component({
			title = "Tracker",
			description = "No action here.",
			objectives = {},
			rewards = {},
		}, ctx)
		T.eq(findNamed(plain, "AcceptButton"), nil, "no accept button without an action")

		local action = { type = "assistant", name = "AcceptQuest" }
		local streamingCtx, triggers = makeCtx({ isStreaming = true })
		local streaming = Quest.component({
			title = "Tracker",
			description = "Streaming.",
			objectives = {},
			rewards = {},
			action = action,
		}, streamingCtx)
		local button = findNamed(streaming, "AcceptButton")
		T.ok(button ~= nil, "button exists while streaming")
		T.eq(button.props.Active, false)
		T.eq(button.props.TextTransparency, 0.35)
		button.props["@Activated"]()
		T.eq(#triggers, 0, "streaming button does not trigger")
	end)

	it("Objective strikes through done text and shows the checkbox glyph", function()
		local done = Objective.component({ text = "Talk to the elder", done = true }, makeCtx())
		local doneText = findNamed(done, "Text")
		T.eq(doneText.props.Text, "<s>Talk to the elder</s>")
		T.eq(doneText.props.RichText, true)
		T.eq(doneText.props.TextColor3, theme.color.textMuted)
		-- Done shows the vector check; open shows an empty ring of the same size.
		T.eq(findNamed(done, "Check").children[1].class, "Path2D")

		local open = Objective.component({ text = "Gather herbs" }, makeCtx())
		local openText = findNamed(open, "Text")
		T.eq(openText.props.Text, "Gather herbs")
		T.eq(openText.props.RichText, false)
		T.ok(findNamed(open, "Ring") ~= nil, "open objective shows a ring")
		T.eq(findNamed(open, "Progress"), nil)
	end)

	it("Objective renders progress text and a clamped thin bar", function()
		local node = Objective.component({ text = "Collect shards", progress = 3, goal = 5 }, makeCtx())
		T.eq(findNamed(node, "ProgressText").props.Text, "3/5")
		local fill = findNamed(node, "ProgressFill")
		approx(fill.props.Size.X.Scale, 0.6, "progress fill")
		T.eq(fill.props.BackgroundColor3, theme.tone.primary.fill)
		local track = findNamed(node, "ProgressTrack")
		T.ok(track.props.Size.Y.Offset < 10, "progress bar is thin")

		local over = Objective.component({ text = "Over", progress = 9, goal = 5 }, makeCtx())
		approx(findNamed(over, "ProgressFill").props.Size.X.Scale, 1, "clamped progress fill")
		T.eq(findNamed(over, "Check").children[1].class, "Path2D", "completed by progress")
	end)

	it("Reward builds tinted chips with icon, bold amount and optional label", function()
		local coin = Reward.component({ icon = "🪙", amount = 500, label = "Coins" }, makeCtx())
		T.eq(findNamed(coin, "Reward").props.BackgroundColor3, theme.tone.coins.fill)
		T.eq(findNamed(coin, "Icon").props.Text, "🪙")
		local amount = findNamed(coin, "Amount")
		T.eq(amount.props.Text, "500")
		T.eq(amount.props.TextColor3, theme.tone.coins.text)
		T.eq(
			amount.props.FontFace,
			Font.new(theme.font.heading.Family, Enum.FontWeight.Bold, theme.font.heading.Style)
		)
		T.eq(findNamed(coin, "Label").props.Text, "Coins")

		local gem = Reward.component({ icon = "💎", amount = 25 }, makeCtx())
		T.eq(findNamed(gem, "Reward").props.BackgroundColor3, theme.tone.gems.fill)
		T.eq(findNamed(gem, "Label"), nil)

		local star = Reward.component({ icon = "⭐", amount = 3, label = "XP" }, makeCtx())
		T.eq(findNamed(star, "Reward").props.BackgroundColor3, theme.tone.neutral.fill)
	end)

	it("StatBar renders value/max text and a clamped tone fill", function()
		local node = StatBar.component({
			label = "Health",
			value = 75,
			max = 100,
			tone = "danger",
			icon = "❤️",
		}, makeCtx())
		T.eq(findNamed(node, "Label").props.Text, "Health")
		T.eq(findNamed(node, "Value").props.Text, "75/100")
		T.eq(findNamed(node, "Icon").props.Text, "❤️")
		local fill = findNamed(node, "Fill")
		approx(fill.props.Size.X.Scale, 0.75, "stat bar fill")
		T.eq(fill.props.BackgroundColor3, theme.tone.danger.fill)
		local gradient = findAll(fill, function(item: any)
			return item.kind == "host" and item.class == "UIGradient"
		end)[1]
		T.ok(gradient ~= nil, "fill has a sheen gradient")
		T.ok(gradient.props.Color.Keypoints[1].Value ~= fill.props.BackgroundColor3, "gradient is lighter")

		local over = StatBar.component({ label = "Mana", value = 120, max = 100 }, makeCtx())
		approx(findNamed(over, "Fill").props.Size.X.Scale, 1, "clamped high")
		T.eq(findNamed(over, "Fill").props.BackgroundColor3, theme.tone.primary.fill)

		local under = StatBar.component({ label = "Rage", value = -5, max = 100 }, makeCtx())
		approx(findNamed(under, "Fill").props.Size.X.Scale, 0, "clamped low")

		local zero = StatBar.component({ label = "Empty", value = 5, max = 0 }, makeCtx())
		approx(findNamed(zero, "Fill").props.Size.X.Scale, 0, "zero max")
	end)

	it("Leaderboard shows medals, preserves row order and right-aligns scores", function()
		local node = Leaderboard.component({
			title = "Top Players",
			rows = {
				{ rank = 1, name = "Ava", score = 900 },
				{ rank = 2, name = "Ben", score = 800 },
				{ rank = 3, name = "Cleo", score = 700 },
				{ rank = 4, name = "Dax", score = 600 },
			},
		}, makeCtx())
		T.eq(findNamed(node, "Title").props.Text, "Top Players")
		local rows = findAll(node, function(item: any)
			return item.kind == "host" and item.props ~= nil and item.props.Name == "Row"
		end)
		T.eq(#rows, 4)
		local expected = {
			{ "🥇", "Ava", "900" },
			{ "🥈", "Ben", "800" },
			{ "🥉", "Cleo", "700" },
			{ "#4", "Dax", "600" },
		}
		for index, row in ipairs(rows) do
			T.eq(findNamedIn(row, "Rank").props.Text, expected[index][1])
			T.eq(findNamedIn(row, "Name").props.Text, expected[index][2])
			local score = findNamedIn(row, "Score")
			T.eq(score.props.Text, expected[index][3])
			T.eq(score.props.TextXAlignment, Enum.TextXAlignment.Right)
		end
		T.ok(
			rows[1].props.BackgroundTransparency > rows[2].props.BackgroundTransparency,
			"alternating row tint"
		)
		T.eq(rows[1].props.BackgroundColor3, theme.color.surfaceAlt)
		T.eq(rows[2].props.BackgroundColor3, theme.color.surfaceAlt)

		local arrayNode = Leaderboard.component({
			rows = {
				{ "Zoe", 500 },
				{ "Max", 400 },
			},
		}, makeCtx())
		local arrayRows = findAll(arrayNode, function(item: any)
			return item.kind == "host" and item.props ~= nil and item.props.Name == "Row"
		end)
		T.eq(#arrayRows, 2)
		T.eq(findNamedIn(arrayRows[1], "Rank").props.Text, "🥇")
		T.eq(findNamedIn(arrayRows[2], "Name").props.Text, "Max")
		T.eq(findNamedIn(arrayRows[2], "Score").props.Text, "400")
	end)

	it("Leaderboard caps visible rows at ten and scrolls the rest", function()
		local function many(count: number): any
			local rows = {}
			for index = 1, count do
				rows[index] = { rank = index, name = "Player " .. tostring(index), score = 1000 - index }
			end
			return Leaderboard.component({ rows = rows }, makeCtx())
		end
		local ten = many(10)
		local twelve = many(12)
		local tenScroll = findNamed(ten, "Rows")
		local twelveScroll = findNamed(twelve, "Rows")
		T.ok(tenScroll ~= nil and tenScroll.class == "ScrollingFrame")
		T.ok(twelveScroll ~= nil and twelveScroll.class == "ScrollingFrame")
		T.eq(tenScroll.props.Size.Y.Offset, twelveScroll.props.Size.Y.Offset, "visible height capped")
		T.eq(twelveScroll.props.AutomaticCanvasSize, Enum.AutomaticSize.Y)
		local twelveRows = findAll(twelve, function(item: any)
			return item.kind == "host" and item.props ~= nil and item.props.Name == "Row"
		end)
		T.eq(#twelveRows, 12)
	end)

	it("Countdown formats mm:ss, hh:mm:ss, zero and negative seconds", function()
		local function textAt(seconds: number, label: string?): string
			local props: any = { seconds = seconds }
			if label ~= nil then
				props.label = label
			end
			local node = Countdown.component(props, makeCtx())
			return findNamed(node, "Timer").props.Text
		end
		T.eq(textAt(59), "00:59")
		T.eq(textAt(61), "01:01")
		T.eq(textAt(3599), "59:59")
		T.eq(textAt(3600), "01:00:00")
		T.eq(textAt(0), "Ended")
		T.eq(textAt(-5), "Ended")

		local node = Countdown.component({ seconds = 59, label = "Sale ends in" }, makeCtx())
		local timer = findNamed(node, "Timer")
		T.eq(timer.props.FontFace, theme.font.display)
		T.ok(type(timer.props.Ref) == "function", "timer loop starts from a Ref")
		local label = findNamed(node, "Label")
		T.eq(label.props.Text, "Sale ends in")
		T.eq(label.props.Visible, true)

		local ended = Countdown.component({ seconds = 0 }, makeCtx())
		T.eq(findNamed(ended, "Timer").props.Text, "Ended")
		T.eq(findNamed(ended, "Label").props.Visible, false)
	end)

	it("Progress renders label, percent and a clamped fill", function()
		local node = Progress.component({ value = 3, max = 4, label = "Crafting" }, makeCtx())
		T.eq(findNamed(node, "Label").props.Text, "Crafting")
		local percent = findNamed(node, "Percent")
		T.eq(percent.props.Text, "75%")
		T.eq(percent.props.TextXAlignment, Enum.TextXAlignment.Right)
		approx(findNamed(node, "Fill").props.Size.X.Scale, 0.75, "progress fill")

		local maxed = Progress.component({ value = 10, max = 4 }, makeCtx())
		T.eq(findNamed(maxed, "Percent").props.Text, "100%")
		T.eq(findNamed(maxed, "Label"), nil)
		approx(findNamed(maxed, "Fill").props.Size.X.Scale, 1, "clamped high")

		local empty = Progress.component({ value = 0, max = 0 }, makeCtx())
		T.eq(findNamed(empty, "Percent").props.Text, "0%")
		approx(findNamed(empty, "Fill").props.Size.X.Scale, 0, "zero max")
	end)
end
