--!nonstrict
-- Motion unit tests: in-file fake services, signals and buttons.

local T = require("../t")

local rb = require("@lune/roblox")
Enum = Enum or rb.Enum
UDim2 = UDim2 or rb.UDim2

local Motion = require("../../src/OpenUI/render/motion")

local function approx(actual: number, expected: number, label: string?)
	T.ok(
		math.abs(actual - expected) <= 1e-9,
		string.format("%s expected %.12g, got %.12g", label or "approx", expected, actual)
	)
end

local function newSignal()
	local handlers: { any } = {}
	local signal: any = {}

	function signal:Connect(handler: any): any
		local entry = { handler = handler, connected = true }
		table.insert(handlers, entry)
		return {
			Disconnect = function()
				if not entry.connected then
					return
				end
				entry.connected = false
				for i, existing in handlers do
					if existing == entry then
						table.remove(handlers, i)
						break
					end
				end
			end,
		}
	end

	function signal:Fire(...: any)
		local snapshot: { any } = {}
		for _, entry in handlers do
			if entry.connected then
				table.insert(snapshot, entry)
			end
		end
		for _, entry in snapshot do
			entry.handler(...)
		end
	end

	return signal
end

local function newTweenInfo(
	time: number,
	easingStyle: any,
	easingDirection: any,
	repeatCount: number?,
	reverses: boolean?,
	delayTime: number?
): any
	return {
		Time = time,
		EasingStyle = easingStyle,
		EasingDirection = easingDirection,
		RepeatCount = repeatCount or 0,
		Reverses = reverses or false,
		DelayTime = delayTime or 0,
	}
end

local function newFakeTweenService()
	local service: any = { created = {} }

	function service:Create(instance: any, info: any, goals: any): any
		local tween: any = {
			instance = instance,
			info = info,
			goals = goals,
			Played = 0,
			Cancelled = 0,
			Completed = newSignal(),
			finished = false,
		}

		function tween:Play()
			self.Played += 1
		end

		function tween:Cancel()
			self.Cancelled += 1
		end

		function tween:Finish()
			if self.finished then
				return
			end
			self.finished = true
			for key, value in self.goals do
				self.instance[key] = value
			end
			self.Completed:Fire()
		end

		table.insert(service.created, tween)
		return tween
	end

	return service
end

local function newFakeButton()
	local button: any = {
		Active = true,
		children = {},
		signals = {},
	}
	for _, name in { "InputBegan", "InputEnded", "Activated" } do
		local signal = newSignal()
		button.signals[name] = signal
		button[name] = signal
	end

	function button:FindFirstChildOfClass(className: string): any
		for _, child in self.children do
			if child.ClassName == className then
				return child
			end
		end
		return nil
	end

	function button:FindFirstChild(name: string): any
		for _, child in self.children do
			if child.Name == name then
				return child
			end
		end
		return nil
	end

	function button:AddChild(child: any)
		table.insert(self.children, child)
	end

	function button:GetChildren()
		return self.children
	end

	return button
end

local function makeHost(options: any?)
	local opts = options or {}
	local gui = opts.gui or { ReducedMotionEnabled = false }
	local tweens = opts.tweens or newFakeTweenService()
	local clock = opts.clock or function()
		return 0
	end
	return {
		TweenService = tweens,
		GuiService = gui,
		TweenInfo = newTweenInfo,
		clock = clock,
		theme = opts.theme,
		task = opts.task,
	}
end

return function(it)
	it("enterProps fades in from transparency 1 and rises 6px over 0.18s Quint Out", function()
		local host = makeHost()
		local enter = Motion.enterProps({}, host, 0)
		T.eq(enter.from.BackgroundTransparency, 1)
		T.ok(enter.from.Position ~= nil)
		T.eq(enter.from.Position.X.Offset, 0)
		T.eq(enter.from.Position.Y.Offset, 6)
		T.eq(enter.info.Time, 0.18)
		T.eq(enter.info.EasingStyle, Enum.EasingStyle.Quint)
		T.eq(enter.info.EasingDirection, Enum.EasingDirection.Out)
		T.eq(enter.info.DelayTime, 0)
	end)

	it("enterProps staggers siblings by 0.03s and caps the delay at 0.15s", function()
		local host = makeHost()
		local theme = {}

		local first = Motion.enterProps(theme, host, 0)
		T.eq(first.info.DelayTime, 0)

		local second = Motion.enterProps(theme, host, 1)
		T.eq(second.info.DelayTime, 0.03)

		local fourth = Motion.enterProps(theme, host, 3)
		approx(fourth.info.DelayTime, 0.09, "fourth sibling delay")

		local sixth = Motion.enterProps(theme, host, 5)
		T.eq(sixth.info.DelayTime, 0.15)

		local far = Motion.enterProps(theme, host, 50)
		T.eq(far.info.DelayTime, 0.15)

		local negative = Motion.enterProps(theme, host, -2)
		T.eq(negative.info.DelayTime, 0)
	end)

	it("enterProps reads durations from theme.motion when present", function()
		local host = makeHost()
		local theme = {
			motion = {
				base = { Time = 0.3 },
				fast = { Time = 0.05 },
			},
		}
		local enter = Motion.enterProps(theme, host, 0)
		T.eq(enter.info.Time, 0.3)
		T.eq(enter.info.EasingStyle, Enum.EasingStyle.Quint)
		T.eq(enter.info.EasingDirection, Enum.EasingDirection.Out)
	end)

	it("reduced enter is a 0.12s fade with no movement", function()
		local gui = { ReducedMotionEnabled = false }
		local host = makeHost({ gui = gui })
		T.eq(Motion.reduced(host), false)

		gui.ReducedMotionEnabled = true
		T.eq(Motion.reduced(host), true)

		local enter = Motion.enterProps({}, host, 0)
		T.eq(enter.from.BackgroundTransparency, 1)
		T.eq(enter.from.Position, nil)
		T.eq(enter.info.Time, 0.12)
		T.eq(enter.info.EasingStyle, Enum.EasingStyle.Quad)
		T.eq(enter.info.EasingDirection, Enum.EasingDirection.Out)
	end)

	it("press creates one UIScale, animates down/up and cancels a running tween on re-press", function()
		local button = newFakeButton()
		local host = makeHost()
		local disconnect = Motion.press(button, host)

		T.eq(#button.children, 1)
		local scale = button.children[1]
		T.eq(scale.ClassName, "UIScale")
		T.eq(scale.Scale, 1)

		local created = host.TweenService.created
		local mouse = { UserInputType = Enum.UserInputType.MouseButton1 }

		button.InputBegan:Fire(mouse)
		T.eq(#created, 1)
		local down = created[1]
		T.ok(down.instance == scale)
		T.eq(down.goals.Scale, 0.96)
		T.eq(down.info.Time, 0.08)
		T.eq(down.info.EasingStyle, Enum.EasingStyle.Quad)
		T.eq(down.info.EasingDirection, Enum.EasingDirection.Out)
		T.eq(down.Played, 1)

		-- A new press cancels the running down tween and starts another.
		button.InputBegan:Fire(mouse)
		T.eq(#created, 2)
		T.eq(down.Cancelled, 1)
		T.eq(created[2].goals.Scale, 0.96)
		T.eq(created[2].Played, 1)

		-- Release interrupts the down tween and springs back in 0.14s Quint Out.
		button.InputEnded:Fire(mouse)
		T.eq(#created, 3)
		T.eq(created[2].Cancelled, 1)
		local up = created[3]
		T.ok(up.instance == scale)
		T.eq(up.goals.Scale, 1)
		T.eq(up.info.Time, 0.14)
		T.eq(up.info.EasingStyle, Enum.EasingStyle.Quint)
		T.eq(up.info.EasingDirection, Enum.EasingDirection.Out)
		T.eq(up.Played, 1)

		-- Activated after InputEnded does not add a duplicate tween.
		button.Activated:Fire(mouse)
		T.eq(#created, 3)

		-- Activated without InputEnded still returns to scale 1.
		button.InputBegan:Fire(mouse)
		T.eq(#created, 4)
		button.Activated:Fire(mouse)
		T.eq(#created, 5)
		T.eq(created[4].Cancelled, 1)
		T.eq(created[5].goals.Scale, 1)
		T.eq(#button.children, 1)

		-- Wiring again reuses the same UIScale rather than creating a second one.
		local disconnect2 = Motion.press(button, host)
		T.eq(#button.children, 1)
		disconnect2()

		disconnect()
		local before = #created
		button.InputBegan:Fire(mouse)
		T.eq(#created, before)
	end)

	it("press reads theme.motion durations when host.theme is provided", function()
		local button = newFakeButton()
		local host = makeHost({
			theme = {
				motion = {
					fast = { Time = 0.04 },
					pressUp = { Time = 0.2 },
				},
			},
		})
		local disconnect = Motion.press(button, host)
		local touch = { UserInputType = Enum.UserInputType.Touch }
		button.InputBegan:Fire(touch)
		button.InputEnded:Fire(touch)
		local created = host.TweenService.created
		T.eq(#created, 2)
		T.eq(created[1].info.Time, 0.04)
		T.eq(created[2].info.Time, 0.2)
		T.eq(created[2].info.EasingStyle, Enum.EasingStyle.Quint)
		disconnect()
	end)

	it("press ignores keyboard/gamepad navigation and is disabled by Reduced Motion", function()
		local button = newFakeButton()
		local host = makeHost()
		local disconnect = Motion.press(button, host)
		local created = host.TweenService.created

		local keyboard = { UserInputType = Enum.UserInputType.Keyboard }
		local gamepad = { UserInputType = Enum.UserInputType.Gamepad1 }
		button.InputBegan:Fire(keyboard)
		button.InputEnded:Fire(keyboard)
		button.Activated:Fire(keyboard)
		button.InputBegan:Fire(gamepad)
		button.InputEnded:Fire(gamepad)
		button.Activated:Fire(gamepad)
		T.eq(#created, 0)
		disconnect()

		local reducedGui = { ReducedMotionEnabled = true }
		local reducedHost = makeHost({ gui = reducedGui })
		local reducedButton = newFakeButton()
		local disconnectReduced = Motion.press(reducedButton, reducedHost)
		local mouse = { UserInputType = Enum.UserInputType.MouseButton1 }
		reducedButton.InputBegan:Fire(mouse)
		reducedButton.InputEnded:Fire(mouse)
		reducedButton.Activated:Fire(mouse)
		T.eq(#reducedHost.TweenService.created, 0)
		disconnectReduced()
	end)

	it("countUp steps with Quad Out easing and lands on the exact formatted final value", function()
		local now = 0
		local host = makeHost({
			task = false,
			clock = function()
				now += 0.1
				return now
			end,
		})
		local label = { Text = "" }
		local seen: { number } = {}
		local cancel = Motion.countUp(label, 12, 123.456, function(value: number): string
			table.insert(seen, value)
			return string.format("%.2f", value)
		end, host)

		T.eq(type(cancel), "function")
		T.ok(#seen >= 3, "count-up produced intermediate steps")
		T.eq(seen[1], 12)
		T.eq(seen[#seen], 123.456)
		T.eq(label.Text, "123.46")
		for i = 2, #seen do
			T.ok(seen[i] >= seen[i - 1], "count-up values are monotonic")
		end
		T.ok(seen[2] > 12 and seen[2] < 123.456, "second step is between from and to")
		cancel()
	end)

	it("countUp reads duration from host.theme.motion when present", function()
		local now = 0
		local host = makeHost({
			theme = { motion = { countUp = { Time = 0.2 } } },
			task = false,
			clock = function()
				now += 0.1
				return now
			end,
		})
		local label = { Text = "" }
		local seen: { number } = {}
		Motion.countUp(label, 0, 100, function(value: number): string
			table.insert(seen, value)
			return string.format("%.0f", value)
		end, host)
		-- 0.2s with a 0.1s-per-read clock: 0, midpoint at 50%, exact final.
		T.eq(#seen, 3)
		approx(seen[2], 75, "Quad Out midpoint")
		T.eq(seen[3], 100)
		T.eq(label.Text, "100")
	end)

	it("reduced countUp jumps straight to the exact final formatted value", function()
		local now = 0
		local half = makeHost({
			gui = { ReducedMotionEnabled = true },
			clock = function()
				now += 0.1
				return now
			end,
		})
		local label = { Text = "" }
		local seen: { number } = {}
		local cancel = Motion.countUp(label, 10, 80, function(value: number): string
			table.insert(seen, value)
			return string.format("%.0f", value)
		end, half)

		T.eq(#seen, 1)
		T.eq(seen[1], 80)
		T.eq(label.Text, "80")
		cancel()
	end)
end
