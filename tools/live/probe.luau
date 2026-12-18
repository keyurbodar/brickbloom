-- Live end-to-end probe: real relay + real LLM + real renderer, measured in the engine.
local RS = game:GetService("ReplicatedStorage")
local SS = game:GetService("ServerStorage")
local HS = game:GetService("HttpService")
local TS = game:GetService("TextService")
local OpenUI = require(RS:WaitForChild("OpenUI")) :: any
local Actions = require(RS:WaitForChild("BlacksmithShared"):WaitForChild("Actions")) :: any
local CATALOG = {
	{
		id = "iron_sword",
		name = "Iron Sword",
		kind = "sword",
		price = 50,
		currency = "coins",
		rarity = "common",
		color = Color3.fromRGB(178, 186, 198),
		description = "A dependable starter blade.",
	},
	{
		id = "steel_sword",
		name = "Steel Sword",
		kind = "sword",
		price = 120,
		currency = "coins",
		rarity = "rare",
		color = Color3.fromRGB(148, 186, 214),
		description = "Sharper, lighter, and forged for real work.",
	},
	{
		id = "emberblade",
		name = "Emberblade",
		kind = "sword",
		price = 200,
		currency = "coins",
		rarity = "legendary",
		color = Color3.fromRGB(255, 132, 48),
		description = "Quenched in the forge's hottest coals.",
	},
	{
		id = "oak_shield",
		name = "Oak Shield",
		kind = "shield",
		price = 45,
		currency = "coins",
		rarity = "common",
		color = Color3.fromRGB(136, 94, 54),
		description = "Honest oak with iron rivets.",
	},
	{
		id = "iron_bulwark",
		name = "Iron Bulwark",
		kind = "shield",
		price = 95,
		currency = "coins",
		rarity = "rare",
		color = Color3.fromRGB(120, 128, 140),
		description = "A sturdy iron shield that turns most blows.",
	},
	{
		id = "aegis_of_dawn",
		name = "Aegis of Dawn",
		kind = "shield",
		price = 180,
		currency = "coins",
		rarity = "legendary",
		color = Color3.fromRGB(236, 198, 96),
		description = "A golden shield said to catch the first light.",
	},
}

local QUESTS = {
	{
		id = "ember_ingots",
		name = "Ember Ingots",
		description = "Bring Brom three ember ingots from the forge.",
		reward = 75,
	},
	{
		id = "shield_of_the_watch",
		name = "Shield of the Watch",
		description = "Buy and equip a shield before sundown.",
		reward = 100,
	},
}

local LIBRARY = OpenUI.Components.create({ actions = Actions })

local PROMPTS = {
	"what swords can I buy under 100 coins?",
	"any quests for me today?",
	"talk to brom the blacksmith",
	"show me the best shields, compare them",
}
local THEME = "fantasy"
local DEVICES = {
	{ name = "desktop", size = Vector2.new(1280, 720), contentWidth = 420 },
	{ name = "phone", size = Vector2.new(844, 390), contentWidth = 360 },
}

local captured: { [any]: any } = {}
local remotes = {
	Stream = {
		FireClient = function(_, player, payload)
			table.insert(captured[player], { t = os.clock(), p = payload })
		end,
	},
	Action = { OnServerEvent = {
		Connect = function()
			return { Disconnect = function() end }
		end,
	} },
}
local server = OpenUI.Server.new({
	relayUrl = SS:GetAttribute("brickbloom_relay_url"),
	secret = SS:GetAttribute("brickbloom_relay_secret"),
	actions = Actions,
	remotes = remotes,
	http = HS,
	textFilter = false,
	game = {
		name = "Brickbloom Blacksmith",
		catalog = OpenUI.Assets.new(CATALOG),
		context = function()
			return "Level 3 apprentice, 120 coins. Quests: " .. QUESTS[1].name .. ", " .. QUESTS[2].name
		end,
	},
})

local results = {}

local function textIssues(root: Instance)
	local issues = {}
	for _, d in root:GetDescendants() do
		if (d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox")) and d.Text ~= "" and d.Visible then
			local w = d.AbsoluteSize.X
			local ok, b = pcall(function()
				local p = Instance.new("GetTextBoundsParams")
				p.Text = if d.RichText then d.ContentText else d.Text
				p.Size = d.TextSize
				p.Font = d.FontFace
				p.Width = if d.TextWrapped then math.max(w, 1) else 100000
				return TS:GetTextBoundsAsync(p)
			end)
			local pad = 0
			local up = d:FindFirstChildOfClass("UIPadding")
			if up then
				pad = up.PaddingLeft.Offset + up.PaddingRight.Offset
			end
			if ok then
				local clippedX = not d.TextWrapped and b.X > w - pad + 1 and not d.TextScaled
				local clippedY = d.TextWrapped and b.Y > d.AbsoluteSize.Y + 1 and not d.TextScaled
				if clippedX or clippedY then
					table.insert(
						issues,
						string.format(
							"%s %q need=%dx%d have=%dx%d size=%d wrap=%s trunc=%s",
							d.Name,
							(string.sub(d.ContentText, 1, 40)),
							b.X,
							b.Y,
							w,
							d.AbsoluteSize.Y,
							d.TextSize,
							tostring(d.TextWrapped),
							d.TextTruncate.Name
						)
					)
				end
				if d.TextWrapped and b.Y > d.TextSize * 2.6 and #d.ContentText < 40 then
					table.insert(
						issues,
						string.format(
							"WRAP3+ %s %q lines~%d width=%d size=%d",
							d.Name,
							(string.sub(d.ContentText, 1, 40)),
							math.round(b.Y / (d.TextSize * 1.2)),
							w,
							d.TextSize
						)
					)
				end
			end
		end
	end
	return issues
end

for i, prompt in PROMPTS do
	local player = { UserId = 1000 + i, Name = "probe" .. i }
	captured[player] = {}
	local t0 = os.clock()
	local id, err = server:ask(player, { { role = "user", content = prompt } })
	if id == nil then
		print("ASK FAIL", prompt, err)
		continue
	end
	local deadline = os.clock() + 90
	local done, failed = false, nil
	while os.clock() < deadline and not done do
		task.wait(0.2)
		for _, e in captured[player] do
			if e.p.done then
				done = true
			end
			if e.p.error then
				failed = e.p.error
				done = true
			end
		end
	end
	local text, firstAt, chunks = "", nil, 0
	for _, e in captured[player] do
		if e.p.text and e.p.text ~= "" then
			firstAt = firstAt or e.t
			chunks += 1
			text ..= e.p.text
		end
	end
	print(
		string.format(
			"== Q%d %q done=%s err=%s ttfb=%.1fs total=%.1fs chunks=%d bytes=%d",
			i,
			prompt,
			tostring(done),
			tostring(failed),
			firstAt and (firstAt - t0) or -1,
			os.clock() - t0,
			chunks,
			#text
		)
	)
	print("---- answer ----\n" .. text .. "\n---- end ----")

	for _, dev in DEVICES do
		local sg = Instance.new("ScreenGui")
		local part = Instance.new("Part")
		part.Anchored = true
		part.Parent = workspace
		local surf = Instance.new("SurfaceGui")
		surf.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
		surf.CanvasSize = dev.size
		surf.Adornee = part
		surf.Parent = part
		sg:Destroy()
		local holder = Instance.new("Frame")
		holder.Size = UDim2.fromOffset(dev.contentWidth, 10)
		holder.AutomaticSize = Enum.AutomaticSize.Y
		holder.BackgroundTransparency = 1
		holder.Parent = surf
		local renderErrors = {}
		local session = OpenUI.Session.new({
			parent = holder,
			library = LIBRARY,
			theme = OpenUI.Themes[THEME],
			platform = {
				viewport = dev.size,
				touch = dev.name == "phone",
				gamepad = false,
				contentWidth = dev.contentWidth,
			},
			callbacks = {
				onError = function(e)
					local ok, j = pcall(function()
						return HS:JSONEncode(e)
					end)
					table.insert(renderErrors, if ok then j else tostring(e))
				end,
			},
		})
		-- Replay the stream chunk by chunk so mid-stream renders are exercised too.
		local acc, midErr = "", 0
		for _, e in captured[player] do
			if e.p.text and e.p.text ~= "" then
				acc ..= e.p.text
				local ok, er = pcall(function()
					session:setResponse(acc, true)
					session:render()
				end)
				if not ok then
					midErr += 1
					table.insert(renderErrors, "throw: " .. tostring(er))
				end
			end
		end
		pcall(function()
			session:setResponse(acc, false)
			session:finish()
			session:render()
		end)
		task.wait(0.5)
		local issues = textIssues(holder)
		for _, d in holder:GetDescendants() do
			if d:IsA("TextLabel") and string.upper(d.ContentText) == "COMMON" then
				print(
					string.format(
						"    badge %q abs=%dx%d bounds=%dx%d fits=%s parentAbs=%dx%d",
						d.ContentText,
						d.AbsoluteSize.X,
						d.AbsoluteSize.Y,
						d.TextBounds.X,
						d.TextBounds.Y,
						tostring(d.TextFits),
						d.Parent.AbsoluteSize.X,
						d.Parent.AbsoluteSize.Y
					)
				)
			end
		end
		print(
			string.format(
				"  [%s] content=%dx%d descendants=%d renderErrors=%d textIssues=%d",
				dev.name,
				holder.AbsoluteSize.X,
				holder.AbsoluteSize.Y,
				#holder:GetDescendants(),
				#renderErrors,
				#issues
			)
		)
		for k = 1, math.min(#renderErrors, 5) do
			print("    err:", string.sub(renderErrors[k], 1, 200))
		end
		for k = 1, math.min(#issues, 25) do
			print("    text:", issues[k])
		end
		session:destroy()
		part:Destroy()
	end
end
return { ok = true }
