local T = require("../t")
local R = require("../mock/roblox")
local Engine = require("../support/engine")

local Enum = R.Enum
local UDim = R.UDim
local UDim2 = R.UDim2
local Vector2 = R.Vector2

local function approx(actual: number, expected: number, label: string?)
	if math.abs(actual - expected) > 0.001 then
		error(
			string.format("%sexpected %.3f, got %.3f", if label then label .. ": " else "", expected, actual),
			2
		)
	end
end

local function near(actual: any, expected: any, label: string?)
	approx(actual.X, expected.X, (label or "value") .. ".X")
	approx(actual.Y, expected.Y, (label or "value") .. ".Y")
end

local function newScreenGui()
	local gui = R.Instance.new("ScreenGui")
	gui.Name = "Gui"
	return gui
end

return function(it)
	it("creates instances with real Lune property checks, hierarchy and attributes", function()
		T.ok(R.game ~= nil, "game")
		T.ok(R.workspace ~= nil, "workspace")
		T.ok(R.Instance.new ~= nil, "Instance.new")
		local frame = R.Instance.new("Frame")
		T.eq(frame.ClassName, "Frame")
		frame.Name = "Panel"
		frame.Size = UDim2.fromOffset(100, 50)
		T.eq(frame.Size, UDim2.fromOffset(100, 50))
		T.throws(function()
			(frame :: any).Size = "nope"
		end, "UDim2")
		T.throws(function()
			(frame :: any).Bogus = 1
		end)
		T.ok(frame:IsA("GuiObject"))
		T.ok(frame:IsA("Frame"))
		T.ok(not frame:IsA("TextLabel"))

		local child = R.Instance.new("TextLabel")
		child.Name = "Label"
		child.Parent = frame
		local group = R.Instance.new("Frame")
		group.Name = "Group"
		group.Parent = frame
		local deep = R.Instance.new("TextButton")
		deep.Name = "Button"
		deep.Parent = group
		T.eq(child.Parent, frame)
		T.eq(frame:GetChildren()[1], child)
		T.eq(#frame:GetChildren(), 2)
		T.eq(#frame:GetDescendants(), 3)
		T.eq(frame:FindFirstChild("Label"), child)
		T.eq(frame:FindFirstChild("Button"), nil)
		T.eq(frame:FindFirstChild("Button", true), deep)
		T.eq(frame:FindFirstChildOfClass("TextLabel"), child)
		T.eq(frame:FindFirstChildWhichIsA("GuiObject"), child)
		T.eq(deep:GetFullName(), "Panel.Group.Button")

		frame:SetAttribute("Role", "card")
		frame:SetAttribute("Count", 2)
		T.eq(frame:GetAttribute("Role"), "card")
		T.eq(frame:GetAttributes().Count, 2)
		frame:SetAttribute("Role", nil)
		T.eq(frame:GetAttribute("Role"), nil)

		local clone = frame:Clone()
		T.eq(clone.Name, "Panel")
		T.eq(#clone:GetChildren(), 2)
		T.eq(clone:GetAttribute("Count"), 2)
		T.ok(clone ~= frame)
		clone:Destroy()
		T.eq(clone.Parent, nil)
		T.eq(frame:FindFirstChild("Panel"), nil)
	end)

	it("fires property, child, ancestry and attribute changed signals", function()
		local frame = R.Instance.new("Frame")
		local sizeHits = 0
		local sizeValues = {}
		local conn = frame:GetPropertyChangedSignal("Size"):Connect(function(value: any)
			sizeHits += 1
			table.insert(sizeValues, value)
		end)
		local changedHits = 0
		local changedProps = {}
		frame.Changed:Connect(function(prop: string)
			changedHits += 1
			table.insert(changedProps, prop)
		end)
		frame.Size = UDim2.fromOffset(10, 20)
		frame.Size = UDim2.fromOffset(10, 20)
		frame.Name = "Box"
		T.eq(sizeHits, 1)
		T.eq(sizeValues[1], UDim2.fromOffset(10, 20))
		T.eq(changedHits, 2)
		T.eq(changedProps[1], "Size")
		T.eq(changedProps[2], "Name")
		T.ok(conn.Connected)
		conn:Disconnect()
		T.ok(not conn.Connected)
		frame.Size = UDim2.fromOffset(30, 40)
		T.eq(sizeHits, 1)

		local added, removed = {}, {}
		frame.ChildAdded:Connect(function(child: any)
			table.insert(added, child.Name)
		end)
		frame.ChildRemoved:Connect(function(child: any)
			table.insert(removed, child.Name)
		end)
		local child = R.Instance.new("TextLabel")
		child.Name = "A"
		child.Parent = frame
		child.Parent = nil
		T.eq(table.concat(added, ","), "A")
		T.eq(table.concat(removed, ","), "A")
		child.Parent = frame
		frame:ClearAllChildren()
		T.eq(#frame:GetChildren(), 0)
		T.eq(table.concat(removed, ","), "A,A")

		local attrHits = 0
		local attrNames = {}
		frame:GetAttributeChangedSignal("X"):Connect(function()
			attrHits += 1
		end)
		frame.AttributeChanged:Connect(function(name: string)
			table.insert(attrNames, name)
		end)
		frame:SetAttribute("X", 1)
		frame:SetAttribute("X", 2)
		frame:SetAttribute("Y", true)
		frame:SetAttribute("X", nil)
		T.eq(attrHits, 3)
		T.eq(table.concat(attrNames, ","), "X,X,Y,X")
	end)

	it("supports Signal Connect, Once, Wait, Disconnect and Fire", function()
		local signal = R.Signal.new("test")
		local calls = {}
		local conn = signal:Connect(function(a: any, b: any)
			table.insert(calls, tostring(a) .. ":" .. tostring(b))
		end)
		local onceCalls = 0
		signal:Once(function()
			onceCalls += 1
		end)
		signal:Fire("a", 1)
		signal:Fire("b", 2)
		T.eq(table.concat(calls, ","), "a:1,b:2")
		T.eq(onceCalls, 1)
		conn:Disconnect()
		signal:Fire("c", 3)
		T.eq(#calls, 2)

		local waited: any = nil
		local co = coroutine.create(function()
			waited = { signal:Wait() }
		end)
		coroutine.resume(co)
		signal:Fire("wake", 7)
		T.eq(waited[1], "wake")
		T.eq(waited[2], 7)
	end)

	it("provides TweenService with instant Play and Completed", function()
		local frame = R.Instance.new("Frame")
		frame.Position = UDim2.fromOffset(0, 0)
		frame.BackgroundTransparency = 0
		local info = R.TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 1, true, 0)
		approx(info.Time, 0.25)
		T.eq(info.RepeatCount, 1)
		T.eq(info.Reverses, true)
		local completed = nil
		local tween = R.TweenService:Create(frame, info, {
			Position = UDim2.fromOffset(10, 20),
			BackgroundTransparency = 0.5,
		})
		tween.Completed:Connect(function(state: any)
			completed = state
		end)
		T.eq(tween.PlaybackState, Enum.PlaybackState.Begin)
		tween:Play()
		T.eq(completed, Enum.PlaybackState.Completed)
		T.eq(tween.PlaybackState, Enum.PlaybackState.Completed)
		T.eq(frame.Position, UDim2.fromOffset(10, 20))
		approx(frame.BackgroundTransparency, 0.5)
	end)

	it("provides deterministic TextService:GetTextSize", function()
		Engine.unlessEngine(function()
			local single = R.TextService:GetTextSize("Hello", 20, Enum.Font.Gotham, 0)
			T.eq(single, Vector2.new(50, 20))
			local multiline = R.TextService:GetTextSize("a\nbb", 10, Enum.Font.Gotham, 0)
			-- #text = 4 -> width 4 * 10 * 0.5 = 20; 2 lines -> height 20
			T.eq(multiline, Vector2.new(20, 20))
			local wrapped = R.TextService:GetTextSize("abcdefgh", 10, Enum.Font.Gotham, 20)
			-- width = 8 * 10 * 0.5 = 40; 40 / 20 = 2 lines -> height 20
			T.eq(wrapped, Vector2.new(40, 20))
			local empty = R.TextService:GetTextSize("", 12, Enum.Font.Gotham, 0)
			T.eq(empty, Vector2.new(0, 12))
		end)
	end)

	it("provides UserInputService, GuiService and RunService", function()
		-- Exercises the Lune mock itself; the engine has real, mostly read-only services.
		Engine.unlessEngine(function()
			local uis = R.UserInputService
			-- These defaults describe the Lune mock, not the real server engine.
			do
				T.eq(uis.TouchEnabled, false)
				T.eq(uis.GamepadEnabled, false)
				T.eq(uis.KeyboardEnabled, true)
			end
			uis.TouchEnabled = true
			uis.GamepadEnabled = true
			uis.KeyboardEnabled = false
			T.eq(uis.TouchEnabled, true)
			T.eq(uis.GamepadEnabled, true)
			T.eq(uis.KeyboardEnabled, false)
			local inputName = nil
			local inputConn = uis.InputBegan:Connect(function(input: any)
				inputName = input.KeyCode.Name
			end)
			R.Mock.fire(uis, "InputBegan", { KeyCode = Enum.KeyCode.A })
			T.eq(inputName, "A")
			inputConn:Disconnect()
			-- restore defaults for other specs
			uis.TouchEnabled = false
			uis.GamepadEnabled = false
			uis.KeyboardEnabled = true

			local frame = R.Instance.new("Frame")
			R.GuiService.SelectedObject = frame
			T.eq(R.GuiService.SelectedObject, frame)
			local selectedHits = 0
			R.GuiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
				selectedHits += 1
			end)
			R.GuiService.SelectedObject = nil
			T.eq(R.GuiService.SelectedObject, nil)
			T.eq(selectedHits, 1)

			do
				T.eq(R.RunService.IsStudio, false)
				T.eq(R.RunService.IsServer, false)
				T.eq(R.RunService.IsClient, true)
			end
			local beats = {}
			R.RunService.Heartbeat:Connect(function(dt: number)
				table.insert(beats, dt)
			end)
			R.Mock.step(0.5)
			T.eq(#beats, 1)
			approx(beats[1], 0.5)
			R.RunService.IsStudio = true
			T.eq(R.RunService.IsStudio, true)
			R.RunService.IsStudio = false
		end)
	end)

	it("provides Players.LocalPlayer with PlayerGui", function()
		local player = R.Players.LocalPlayer
		T.ok(player ~= nil)
		T.eq(player.Name, "LocalPlayer")
		T.eq(player.Parent, R.Players)
		local playerGui = player:FindFirstChild("PlayerGui")
		T.ok(playerGui ~= nil)
		T.eq(playerGui.ClassName, "PlayerGui")
		T.eq(player.PlayerGui, playerGui)
		local found = player:WaitForChild("PlayerGui", 0)
		T.eq(found, playerGui)
		local players = R.Players:GetPlayers()
		T.eq(#players, 1)
		T.eq(players[1], player)
		local gui = newScreenGui()
		gui.Parent = playerGui
		T.eq(gui.Parent, playerGui)
		T.eq(playerGui:FindFirstChild("Gui"), gui)
	end)

	it("provides HttpService JSON, GUID and injectable fakes", function()
		local http = R.HttpService
		local encoded = http:JSONEncode({ a = 1, b = { true, "x" }, c = {} })
		T.eq(encoded, '{"a":1,"b":[true,"x"],"c":[]}')
		local decoded = http:JSONDecode('{"a":1,"b":[true,"x"]}')
		T.eq(decoded.a, 1)
		T.eq(decoded.b[1], true)
		T.eq(decoded.b[2], "x")

		local g1 = http:GenerateGUID()
		local g2 = http:GenerateGUID()
		T.ok(g1 ~= g2)
		T.ok(
			string.match(g1, "^{%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x}$")
				~= nil
		)
		local g3 = http:GenerateGUID(false)
		T.ok(string.match(g3, "^%x%x%x%x%x%x%x%x%-") ~= nil)

		local defaultResponse = http:RequestAsync({ Url = "https://example.com", Method = "GET" })
		T.eq(defaultResponse.Success, false)

		R.Mock.injectHttp({
			RequestAsync = function(_self: any, options: any)
				return {
					Success = true,
					StatusCode = 200,
					StatusMessage = "OK",
					Headers = { ["content-type"] = "application/json" },
					Body = '{"url":"' .. options.Url .. '"}',
				}
			end,
		})
		local response = http:RequestAsync({ Url = "https://example.com/api", Method = "GET" })
		T.eq(response.Success, true)
		T.eq(response.StatusCode, 200)
		T.eq(http:JSONDecode(response.Body).url, "https://example.com/api")

		local stream = http:CreateWebStreamClient({ Url = "https://example.com" })
		T.ok(stream ~= nil)
		T.eq(stream.Closed, false)
		local getResponse = stream:Get("https://example.com/x")
		T.eq(getResponse.Success, true)
		stream:Close()
		T.eq(stream.Closed, true)

		http.RequestAsync = function(_self: any, options: any)
			return { Success = true, StatusCode = 201, Body = options.Url }
		end
		local direct = http:RequestAsync({ Url = "direct" })
		T.eq(direct.StatusCode, 201)
		T.eq(direct.Body, "direct")
		http.RequestAsync = nil

		R.Mock.injectHttp({
			CreateWebStreamClient = function(_self: any, options: any)
				return { Options = options, Fake = true }
			end,
		})
		T.eq(http:CreateWebStreamClient({ Url = "fake" }).Fake, true)
		R.Mock.reset()
		T.eq(http:RequestAsync({ Url = "https://example.com" }).Success, false)
	end)

	it("wires RemoteEvent FireServer/FireClient in-process", function()
		local remote = R.Instance.new("RemoteEvent")
		remote.Name = "Events"
		local serverCalls = {}
		local clientCalls = {}
		remote.OnServerEvent:Connect(function(player: any, a: any, b: any)
			table.insert(serverCalls, { player, a, b })
		end)
		remote.OnClientEvent:Connect(function(a: any, b: any)
			table.insert(clientCalls, { a, b })
		end)
		remote:FireServer("hello", 1)
		T.eq(#serverCalls, 1)
		T.eq(serverCalls[1][1], R.Players.LocalPlayer)
		T.eq(serverCalls[1][2], "hello")
		T.eq(serverCalls[1][3], 1)
		T.eq(#clientCalls, 0)
		remote:FireClient(R.Players.LocalPlayer, "a", "b")
		remote:FireAllClients("c", "d")
		T.eq(#clientCalls, 2)
		T.eq(clientCalls[1][1], "a")
		T.eq(clientCalls[2][2], "d")
	end)

	it("provides SoundService and Sound playback helpers", function()
		T.ok(R.SoundService ~= nil)
		local sound = R.Instance.new("Sound")
		sound.SoundId = "rbxassetid://123"
		local played = 0
		sound.Played:Connect(function()
			played += 1
		end)
		sound:Play()
		T.eq(played, 1)
		T.eq(sound.Playing, true)
		R.SoundService:PlayLocalSound(sound)
		T.eq(played, 2)
		sound:Stop()
		T.eq(sound.Playing, false)
	end)

	it("supports Mock.click and Mock.type", function()
		local button = R.Instance.new("TextButton")
		local buttonText = R.Instance.new("TextLabel")
		buttonText.Parent = button
		button.Text = "Go"
		local events = {}
		button.Activated:Connect(function()
			table.insert(events, "Activated")
		end)
		button.MouseButton1Click:Connect(function()
			table.insert(events, "MouseButton1Click")
		end)
		R.Mock.click(button)
		T.eq(table.concat(events, ","), "Activated,MouseButton1Click")

		local textbox = R.Instance.new("TextBox")
		local focus = {}
		textbox.FocusLost:Connect(function(enterPressed: boolean)
			table.insert(focus, enterPressed)
		end)
		local textChanged = 0
		textbox:GetPropertyChangedSignal("Text"):Connect(function()
			textChanged += 1
		end)
		R.Mock.type(textbox, "hello", true)
		T.eq(textbox.Text, "hello")
		T.eq(textChanged, 1)
		T.eq(#focus, 1)
		T.eq(focus[1], true)
		R.Mock.type(textbox, "world")
		T.eq(textbox.Text, "world")
		T.eq(focus[2], false)
	end)

	it("computes position and size with scale, offset and AnchorPoint", function()
		local gui = newScreenGui()
		local frame = R.Instance.new("Frame")
		frame.Parent = gui
		frame.Size = UDim2.fromOffset(100, 50)
		frame.AnchorPoint = Vector2.new(0.5, 0.5)
		frame.Position = UDim2.fromScale(0.5, 0)
		R.Mock.layout(gui, Vector2.new(390, 844))
		Engine.unlessEngine(function()
			near(frame.AbsoluteSize, Vector2.new(100, 50), "size")
			near(frame.AbsolutePosition, Vector2.new(145, -25), "position")
			T.eq(gui.AbsoluteSize, Vector2.new(390, 844))
		end)
	end)

	it("lays out a vertical list with padding inside a scaled frame", function()
		local gui = newScreenGui()
		local root = R.Instance.new("Frame")
		root.Name = "Root"
		root.Parent = gui
		root.Size = UDim2.fromOffset(200, 400)

		local scale = R.Instance.new("UIScale")
		scale.Scale = 2
		scale.Parent = root

		local padding = R.Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 10)
		padding.PaddingRight = UDim.new(0, 10)
		padding.PaddingTop = UDim.new(0, 10)
		padding.PaddingBottom = UDim.new(0, 10)
		padding.Parent = root

		local list = R.Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Vertical
		list.Padding = UDim.new(0, 10)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Left
		list.VerticalAlignment = Enum.VerticalAlignment.Top
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Parent = root

		local items = {}
		for i = 1, 3 do
			local item = R.Instance.new("Frame")
			item.Name = "Item" .. i
			item.Size = UDim2.fromOffset(100, 20)
			item.LayoutOrder = 4 - i -- reverse creation order
			item.Parent = root
			items[i] = item
		end

		R.Mock.layout(gui, Vector2.new(390, 844))
		Engine.unlessEngine(function()
			-- Root: 200x400 offset * UIScale 2 -> 400x800.
			near(root.AbsoluteSize, Vector2.new(400, 800), "root size")
			-- Padding 10 * scale 2 = 20 on each side.
			-- Items: 100x20 * scale 2 = 200x40. Order by LayoutOrder: Item3, Item2, Item1.
			-- Vertical padding between items: 10 * 2 = 20.
			near(items[3].AbsoluteSize, Vector2.new(200, 40), "item3 size")
			near(items[3].AbsolutePosition, Vector2.new(20, 20), "item3 pos")
			near(items[2].AbsolutePosition, Vector2.new(20, 80), "item2 pos")
			near(items[1].AbsolutePosition, Vector2.new(20, 140), "item1 pos")
			T.ok(items[3].AbsolutePosition.Y + items[3].AbsoluteSize.Y < items[2].AbsolutePosition.Y)
			T.ok(items[2].AbsolutePosition.Y + items[2].AbsoluteSize.Y < items[1].AbsolutePosition.Y)
		end)
	end)

	it("supports list alignment, UIListLayout center and bottom", function()
		local gui = newScreenGui()
		local root = R.Instance.new("Frame")
		root.Parent = gui
		root.Size = UDim2.fromOffset(300, 200)
		local list = R.Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Vertical
		list.Padding = UDim.new(0, 10)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Bottom
		list.Parent = root
		local a = R.Instance.new("Frame")
		a.Size = UDim2.fromOffset(100, 20)
		a.Parent = root
		local b = R.Instance.new("Frame")
		b.Size = UDim2.fromOffset(60, 30)
		b.Parent = root
		R.Mock.layout(gui, Vector2.new(300, 200))
		Engine.unlessEngine(function()
			-- total height = 20 + 10 + 30 = 60, bottom start y = 140.
			near(a.AbsolutePosition, Vector2.new(100, 140), "a pos")
			near(b.AbsolutePosition, Vector2.new(120, 170), "b pos")
		end)
	end)

	it("computes AutomaticSize from text and children", function()
		local gui = newScreenGui()
		local label = R.Instance.new("TextLabel")
		label.Parent = gui
		label.Text = "Hello"
		label.TextSize = 20
		label.AutomaticSize = Enum.AutomaticSize.XY
		label.Position = UDim2.fromOffset(5, 7)
		R.Mock.layout(gui, Vector2.new(390, 844))
		Engine.unlessEngine(function()
			near(label.AbsoluteSize, Vector2.new(50, 20), "label size")
			near(label.AbsolutePosition, Vector2.new(5, 7), "label pos")
			T.eq(label.TextBounds, Vector2.new(50, 20))
			T.eq(label.TextFits, true)
		end)

		local card = R.Instance.new("Frame")
		card.Parent = gui
		card.Position = UDim2.fromOffset(0, 100)
		card.Size = UDim2.fromOffset(0, 0)
		card.AutomaticSize = Enum.AutomaticSize.XY
		local list = R.Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Vertical
		list.Padding = UDim.new(0, 5)
		list.Parent = card
		local padding = R.Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 10)
		padding.PaddingRight = UDim.new(0, 10)
		padding.PaddingTop = UDim.new(0, 10)
		padding.PaddingBottom = UDim.new(0, 10)
		padding.Parent = card
		local c1 = R.Instance.new("Frame")
		c1.Size = UDim2.fromOffset(50, 20)
		c1.Parent = card
		local c2 = R.Instance.new("Frame")
		c2.Size = UDim2.fromOffset(70, 30)
		c2.Parent = card
		R.Mock.layout(gui, Vector2.new(390, 844))
		Engine.unlessEngine(function()
			-- Content 70 wide, 20 + 5 + 30 = 55 high, plus 20 padding both axes.
			near(card.AbsoluteSize, Vector2.new(90, 75), "card size")
			near(card.AbsolutePosition, Vector2.new(0, 100), "card pos")
			near(c1.AbsolutePosition, Vector2.new(10, 110), "c1 pos")
			near(c2.AbsolutePosition, Vector2.new(10, 135), "c2 pos")
			near(c2.AbsoluteSize, Vector2.new(70, 30), "c2 size")
		end)
	end)

	it("computes UIGridLayout, UISizeConstraint and UIAspectRatioConstraint", function()
		local gui = newScreenGui()
		local gridFrame = R.Instance.new("Frame")
		gridFrame.Parent = gui
		gridFrame.Size = UDim2.fromOffset(220, 110)
		local grid = R.Instance.new("UIGridLayout")
		grid.CellSize = UDim2.fromOffset(100, 50)
		grid.CellPadding = UDim2.fromOffset(10, 10)
		grid.FillDirection = Enum.FillDirection.Horizontal
		grid.Parent = gridFrame
		local cells = {}
		for i = 1, 4 do
			local cell = R.Instance.new("Frame")
			cell.Name = "Cell" .. i
			cell.Size = UDim2.fromOffset(1, 1)
			cell.Parent = gridFrame
			cells[i] = cell
		end
		local constrained = R.Instance.new("Frame")
		constrained.Parent = gui
		constrained.Position = UDim2.fromOffset(0, 200)
		constrained.Size = UDim2.fromOffset(500, 300)
		local sizeConstraint = R.Instance.new("UISizeConstraint")
		sizeConstraint.MinSize = Vector2.new(10, 10)
		sizeConstraint.MaxSize = Vector2.new(200, 100)
		sizeConstraint.Parent = constrained

		local aspect = R.Instance.new("Frame")
		aspect.Parent = gui
		aspect.Position = UDim2.fromOffset(0, 400)
		aspect.Size = UDim2.fromOffset(300, 100)
		local aspectConstraint = R.Instance.new("UIAspectRatioConstraint")
		aspectConstraint.AspectRatio = 2
		aspectConstraint.Parent = aspect

		R.Mock.layout(gui, Vector2.new(390, 844))
		Engine.unlessEngine(function()
			near(cells[1].AbsolutePosition, Vector2.new(0, 0), "cell1")
			near(cells[2].AbsolutePosition, Vector2.new(110, 0), "cell2")
			near(cells[3].AbsolutePosition, Vector2.new(0, 60), "cell3")
			near(cells[4].AbsolutePosition, Vector2.new(110, 60), "cell4")
			for i = 1, 4 do
				near(cells[i].AbsoluteSize, Vector2.new(100, 50), "cell size " .. i)
			end
			near(constrained.AbsoluteSize, Vector2.new(200, 100), "constrained size")
			near(aspect.AbsoluteSize, Vector2.new(200, 100), "aspect size")
		end)
	end)

	it("keeps a phone-sized layout within 390x844 with no overlap", function()
		local gui = newScreenGui()
		local root = R.Instance.new("Frame")
		root.Name = "Phone"
		root.Parent = gui
		root.Size = UDim2.fromScale(1, 1)
		local padding = R.Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 16)
		padding.PaddingRight = UDim.new(0, 16)
		padding.PaddingTop = UDim.new(0, 16)
		padding.PaddingBottom = UDim.new(0, 16)
		padding.Parent = root
		local list = R.Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Vertical
		list.Padding = UDim.new(0, 12)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Parent = root

		local header = R.Instance.new("Frame")
		header.Name = "Header"
		header.Size = UDim2.new(1, 0, 0, 80)
		header.Parent = root
		local title = R.Instance.new("TextLabel")
		title.Name = "Title"
		title.Text = "OpenUI"
		title.TextSize = 20
		title.AutomaticSize = Enum.AutomaticSize.XY
		title.Parent = header
		title.AnchorPoint = Vector2.new(0.5, 0.5)
		title.Position = UDim2.fromScale(0.5, 0.5)
		local button = R.Instance.new("TextButton")
		button.Name = "Submit"
		button.Text = "Submit"
		button.Size = UDim2.new(1, 0, 0, 44)
		button.Parent = root
		local footer = R.Instance.new("Frame")
		footer.Name = "Footer"
		footer.Size = UDim2.new(1, 0, 0, 60)
		footer.Parent = root

		R.Mock.layout(gui, Vector2.new(390, 844))
		Engine.unlessEngine(function()
			near(root.AbsoluteSize, Vector2.new(390, 844), "root")
			local children = { header, button, footer }
			for _, child in ipairs(children) do
				local pos, size = child.AbsolutePosition, child.AbsoluteSize
				T.ok(pos.X >= 16 - 0.001, child.Name .. " left")
				T.ok(pos.X + size.X <= 390 - 16 + 0.001, child.Name .. " right")
				T.ok(pos.Y >= 16 - 0.001, child.Name .. " top")
				T.ok(pos.Y + size.Y <= 844 - 16 + 0.001, child.Name .. " bottom")
			end
			for i = 1, #children - 1 do
				local a, b = children[i], children[i + 1]
				T.ok(a.AbsolutePosition.Y + a.AbsoluteSize.Y <= b.AbsolutePosition.Y, "overlap " .. a.Name)
			end
			near(header.AbsoluteSize, Vector2.new(358, 80), "header width")
			near(title.AbsolutePosition, Vector2.new(16 + 358 / 2 - 30, 16 + 40 - 10), "title pos")
		end)

		local dumped = R.Mock.dump(gui)
		T.ok(string.find(dumped, "ScreenGui", 1, true) ~= nil)
		T.ok(string.find(dumped, "Phone", 1, true) ~= nil)
		T.ok(string.find(dumped, "AbsoluteSize", 1, true) ~= nil)
	end)
end
