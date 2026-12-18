--!strict
-- Blacksmith demo server: coins, prompts, OpenUI transport, server-validated
-- shop actions, and mirroring the latest answer onto the world sign.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")

local OpenUI = require(ReplicatedStorage:WaitForChild("OpenUI") :: any) :: any

local STARTING_COINS = 250

local CATALOG = {
	{
		name = "Iron Sword",
		kind = "sword",
		price = 50,
		rarity = "common",
		color = Color3.fromRGB(178, 186, 198),
		description = "A dependable starter blade.",
	},
	{
		name = "Steel Sword",
		kind = "sword",
		price = 120,
		rarity = "rare",
		color = Color3.fromRGB(148, 186, 214),
		description = "Sharper, lighter, and forged for real work.",
	},
	{
		name = "Emberblade",
		kind = "sword",
		price = 200,
		rarity = "legendary",
		color = Color3.fromRGB(255, 132, 48),
		description = "Quenched in the forge's hottest coals.",
	},
	{
		name = "Oak Shield",
		kind = "shield",
		price = 45,
		rarity = "common",
		color = Color3.fromRGB(136, 94, 54),
		description = "Honest oak with iron rivets.",
	},
	{
		name = "Iron Bulwark",
		kind = "shield",
		price = 95,
		rarity = "rare",
		color = Color3.fromRGB(120, 128, 140),
		description = "A sturdy iron shield that turns most blows.",
	},
	{
		name = "Aegis of Dawn",
		kind = "shield",
		price = 180,
		rarity = "legendary",
		color = Color3.fromRGB(236, 198, 96),
		description = "A golden shield said to catch the first light.",
	},
}

local QUESTS = {
	{
		name = "Ember Ingots",
		description = "Bring Brom three ember ingots from the forge.",
		reward = 75,
	},
	{
		name = "Shield of the Watch",
		description = "Buy and equip a shield before sundown.",
		reward = 100,
	},
}

local catalogByName: { [string]: any } = {}
for _, item in CATALOG do
	catalogByName[string.lower(item.name)] = item
end

local questByName: { [string]: any } = {}
for _, quest in QUESTS do
	questByName[string.lower(quest.name)] = quest
end

local function resolveItem(raw: any): any?
	if type(raw) ~= "string" then
		return nil
	end
	local name = string.lower(string.gsub(raw, "^%s+", ""))
	name = string.lower(string.gsub(name, "%s+$", ""))
	return catalogByName[name]
end

local function resolveQuest(raw: any): any?
	if type(raw) ~= "string" then
		return nil
	end
	local name = string.lower(string.gsub(raw, "^%s+", ""))
	name = string.lower(string.gsub(name, "%s+$", ""))
	return questByName[name]
end

-- ── Leaderstats ──────────────────────────────────────────────────────────────

local function getCoinsValue(player: Player): IntValue
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		leaderstats = Instance.new("Folder")
		leaderstats.Name = "leaderstats"
		leaderstats.Parent = player
	end
	local coins = leaderstats:FindFirstChild("Coins")
	if coins and coins:IsA("IntValue") then
		return coins
	end
	if coins then
		coins:Destroy()
	end
	local value = Instance.new("IntValue")
	value.Name = "Coins"
	value.Value = STARTING_COINS
	value.Parent = leaderstats
	player:SetAttribute("Coins", STARTING_COINS)
	return value
end

local function setCoins(player: Player, amount: number)
	local coins = getCoinsValue(player)
	coins.Value = math.max(0, math.floor(amount))
	player:SetAttribute("Coins", coins.Value)
end

local function setupPlayer(player: Player)
	getCoinsValue(player)
	local quests = Instance.new("Folder")
	quests.Name = "Quests"
	quests.Parent = player
end

for _, player in Players:GetPlayers() do
	setupPlayer(player)
end
Players.PlayerAdded:Connect(setupPlayer)

-- ── Remotes ──────────────────────────────────────────────────────────────────

local remotes = Instance.new("Folder")
remotes.Name = "BlacksmithRemotes"
remotes.Parent = ReplicatedStorage

local function makeRemote(name: string): RemoteEvent
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = remotes
	return remote
end

local AskRemote = makeRemote("Ask")
local OpenAskRemote = makeRemote("OpenAsk")
local ReplyRemote = makeRemote("Reply")
local SignPublishRemote = makeRemote("SignPublish")

-- ── Transport config ─────────────────────────────────────────────────────────

local function readSecretOrAttribute(name: string): string?
	local ok, value = pcall(function()
		return HttpService:GetSecret(name)
	end)
	if ok and type(value) == "string" and value ~= "" then
		return value
	end
	local attr = ServerStorage:GetAttribute(name)
	if type(attr) == "string" and attr ~= "" then
		return attr
	end
	return nil
end

local relayUrl = readSecretOrAttribute("brickbloom_relay_url")
local relaySecret = readSecretOrAttribute("brickbloom_relay_secret")

if relayUrl == nil or relaySecret == nil then
	warn(
		"[Blacksmith] Missing relay config. Set HttpService secrets brickbloom_relay_url and "
			.. "brickbloom_relay_secret, or ServerStorage attributes with the same names."
	)
end

local transportOk, serverOrErr = pcall(function()
	return OpenUI.Server.new({
		relayUrl = relayUrl or "",
		secret = relaySecret or "",
	})
end)
local server: any = if transportOk then serverOrErr else nil
if not transportOk then
	warn("[Blacksmith] OpenUI.Server.new failed: " .. tostring(serverOrErr))
end

local function reply(player: Player, payload: { [string]: any })
	local coins = getCoinsValue(player)
	payload.coins = coins.Value
	local ok, err = pcall(function()
		ReplyRemote:FireClient(player, payload)
	end)
	if not ok then
		warn("[Blacksmith] Reply failed: " .. tostring(err))
	end
	return payload
end

-- ── System prompt with live catalog + player state ──────────────────────────

local function buildSystemPrompt(player: Player): string
	local coins = getCoinsValue(player).Value
	local lines = {
		"You are Brom the Blacksmith, a warm, gruff fantasy shopkeeper in the Roblox game Brickbloom.",
		"Reply with ONLY valid OpenUI Lang. No markdown fences, no prose outside the UI.",
		"Use the Brickbloom library components: Panel, Shop, ItemTile, Dialogue, Choice, Quest, Objective, Reward, Button, Grid, Card, Callout, Text, Title, Tag, Metric.",
		string.format("The player currently has %d coins.", coins),
		"",
		"SERVER CATALOG — use these exact item names and prices, never invent prices or items:",
	}
	for _, item in CATALOG do
		table.insert(
			lines,
			string.format(
				"- %s (%s, %s): %d coins — %s",
				item.name,
				item.kind,
				item.rarity,
				item.price,
				item.description
			)
		)
	end
	table.insert(lines, "")
	table.insert(lines, "AVAILABLE QUESTS:")
	for _, quest in QUESTS do
		table.insert(
			lines,
			string.format("- %s: %s Reward: %d coins.", quest.name, quest.description, quest.reward)
		)
	end
	table.insert(lines, "")
	table.insert(lines, "Interactive actions handled by the game server:")
	table.insert(
		lines,
		'- BuyItem with params { item = "<exact item name>", price = <exact catalog price> }.'
	)
	table.insert(lines, '- EquipItem with params { item = "<exact item name>" }.')
	table.insert(lines, '- AcceptQuest with params { quest = "<exact quest title>" }.')
	table.insert(lines, "Wire those actions to Shop/ItemTile/Button/Choice actions where appropriate.")
	table.insert(
		lines,
		"If the player cannot afford something, say so in character and point them at cheaper wares."
	)

	local owned = {}
	for _, container in { player:FindFirstChild("Backpack"), player.Character } do
		if container then
			for _, child in container:GetChildren() do
				if child:IsA("Tool") then
					table.insert(owned, child.Name)
				end
			end
		end
	end
	if #owned > 0 then
		table.insert(lines, "The player already owns: " .. table.concat(owned, ", ") .. ".")
	end

	return table.concat(lines, "\n")
end

-- ── Tools ────────────────────────────────────────────────────────────────────

local function makeTool(item: any): Tool
	local tool = Instance.new("Tool")
	tool.Name = item.name
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	tool.ToolTip = string.format("%s • %s • %d coins", item.name, string.upper(item.rarity), item.price)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Anchored = false
	handle.CanCollide = false
	handle.Massless = true
	handle.TopSurface = Enum.SurfaceType.Smooth
	handle.BottomSurface = Enum.SurfaceType.Smooth
	handle.Color = item.color
	handle.Material = if item.rarity == "legendary" then Enum.Material.Neon else Enum.Material.Metal

	if item.kind == "shield" then
		handle.Size = Vector3.new(1.7, 2.2, 0.32)
	else
		handle.Size = Vector3.new(0.3, 3.0, 0.3)
	end
	handle.Parent = tool

	if item.kind == "sword" then
		local guard = Instance.new("Part")
		guard.Name = "Guard"
		guard.Anchored = false
		guard.CanCollide = false
		guard.Massless = true
		guard.Size = Vector3.new(1.05, 0.22, 0.38)
		guard.Color = Color3.fromRGB(194, 154, 62)
		guard.Material = Enum.Material.Metal
		guard.TopSurface = Enum.SurfaceType.Smooth
		guard.BottomSurface = Enum.SurfaceType.Smooth
		guard.CFrame = handle.CFrame * CFrame.new(0, 0.75, 0)
		guard.Parent = tool

		local weld = Instance.new("WeldConstraint")
		weld.Part0 = handle
		weld.Part1 = guard
		weld.Parent = handle
	end

	tool.Grip = CFrame.new(0, if item.kind == "shield" then 0 else -0.4, 0)
	return tool
end

local function findTool(container: Instance?, itemName: string): Tool?
	if not container then
		return nil
	end
	for _, child in container:GetChildren() do
		if child:IsA("Tool") and string.lower(child.Name) == string.lower(itemName) then
			return child
		end
	end
	return nil
end

-- ── Actions ──────────────────────────────────────────────────────────────────

local function buyItem(player: Player, params: any)
	if type(params) ~= "table" then
		return reply(player, { ok = false, message = "BuyItem needs an item and a price." })
	end
	local item = resolveItem(params.item)
	if item == nil then
		return reply(player, { ok = false, message = "Brom doesn't stock that item." })
	end
	local price = tonumber(params.price)
	if price == nil or price ~= item.price then
		return reply(player, {
			ok = false,
			message = string.format("Wrong price — %s costs %d coins.", item.name, item.price),
		})
	end

	local coins = getCoinsValue(player)
	if coins.Value < item.price then
		return reply(player, {
			ok = false,
			message = string.format(
				"Not enough coins for %s. It costs %d and you have %d.",
				item.name,
				item.price,
				coins.Value
			),
		})
	end

	local backpack = player:FindFirstChild("Backpack")
	if not backpack then
		backpack = Instance.new("Backpack")
		backpack.Parent = player
	end

	setCoins(player, coins.Value - item.price)
	local tool = makeTool(item)
	tool.Parent = backpack

	return reply(player, {
		ok = true,
		message = string.format("Bought %s for %d coins! %d coins left.", item.name, item.price, coins.Value),
		item = item.name,
		price = item.price,
	})
end

local function equipItem(player: Player, params: any)
	if type(params) ~= "table" then
		return reply(player, { ok = false, message = "EquipItem needs an item." })
	end
	local item = resolveItem(params.item)
	if item == nil then
		return reply(player, { ok = false, message = "Brom doesn't recognize that item." })
	end

	local character = player.Character
	if character and findTool(character, item.name) then
		return reply(player, { ok = true, message = string.format("%s is already equipped.", item.name) })
	end

	local tool = findTool(player:FindFirstChild("Backpack"), item.name)
	if not tool then
		return reply(player, {
			ok = false,
			message = string.format("You don't own %s yet. Buy it from Brom first.", item.name),
		})
	end

	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid == nil then
		return reply(player, { ok = false, message = "Your character isn't ready to equip that yet." })
	end

	humanoid:EquipTool(tool)
	return reply(player, { ok = true, message = string.format("Equipped %s.", item.name), item = item.name })
end

local function acceptQuest(player: Player, params: any)
	local questName: string? = nil
	if type(params) == "table" then
		local candidate = params.quest or params.title or params.name
		if type(candidate) == "string" then
			questName = candidate
		end
	end

	local quest = resolveQuest(questName)
	local displayName = if quest ~= nil then quest.name else questName
	if displayName == nil or displayName == "" then
		return reply(player, { ok = false, message = "Which quest would you like to accept?" })
	end
	if #displayName > 80 then
		return reply(player, { ok = false, message = "That quest name is too long." })
	end

	local questFolder = player:FindFirstChild("Quests")
	if not questFolder then
		questFolder = Instance.new("Folder")
		questFolder.Name = "Quests"
		questFolder.Parent = player
	end

	for _, child in questFolder:GetChildren() do
		if child:IsA("StringValue") and string.lower(child.Name) == string.lower(displayName) then
			return reply(
				player,
				{ ok = false, message = string.format('You already accepted "%s".', displayName) }
			)
		end
	end

	local entry = Instance.new("StringValue")
	entry.Name = displayName
	entry.Value = if quest ~= nil then quest.description else "Accepted quest"
	entry.Parent = questFolder
	player:SetAttribute("ActiveQuest", displayName)

	local rewardText = if quest ~= nil then string.format(" Reward: %d coins.", quest.reward) else ""
	return reply(player, {
		ok = true,
		message = string.format("Quest accepted: %s.%s", displayName, rewardText),
		quest = displayName,
	})
end

if server ~= nil then
	server:onAction("BuyItem", function(player: Player, params: any)
		return buyItem(player, params)
	end)
	server:onAction("EquipItem", function(player: Player, params: any)
		return equipItem(player, params)
	end)
	server:onAction("AcceptQuest", function(player: Player, params: any)
		return acceptQuest(player, params)
	end)
end

-- ── World prompt + sign ──────────────────────────────────────────────────────

local world = Workspace:WaitForChild("BlacksmithWorld")
local npcModel = world:WaitForChild("Blacksmith")
local torso = npcModel:FindFirstChild("Torso")
if torso == nil or not torso:IsA("BasePart") then
	torso = npcModel.PrimaryPart
end

if torso ~= nil then
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TalkPrompt"
	prompt.ActionText = "Talk to Brom"
	prompt.ObjectText = "Blacksmith"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 16
	prompt.RequiresLineOfSight = false
	prompt.Parent = torso

	prompt.Triggered:Connect(function(player: Player)
		OpenAskRemote:FireClient(player)
	end)
end

local sign = world:WaitForChild("Sign")
local signGui = sign:WaitForChild("SignGui")
local signBg = signGui:WaitForChild("SignBackground")
local signHint = signBg:WaitForChild("SignHint") :: TextLabel
local signContent = signBg:WaitForChild("SignContent") :: Frame
local signFallback = signBg:WaitForChild("SignFallback") :: TextLabel

local signSession: any = nil
local signTheme: any = nil
local latestSignText = ""
local latestSignStreaming = false

local function themeFor(name: any): any
	local themes = OpenUI.Themes or {}
	if type(name) == "string" then
		local candidate = themes[name]
		if candidate ~= nil then
			return candidate
		end
	end
	return themes.fantasy or themes.clean or themes.default
end

local function renderSign(text: string, streaming: boolean, themeName: any)
	local theme = themeFor(themeName)
	if signSession ~= nil and signTheme ~= theme then
		signSession:destroy()
		signSession = nil
	end

	if signSession == nil then
		local ok, result = pcall(function()
			return OpenUI.Session.new({
				parent = signContent,
				library = OpenUI.library,
				theme = theme,
				platform = { viewport = Vector2.new(420, 500), touch = false, gamepad = false },
				callbacks = {
					onAction = function() end,
					onError = function() end,
				},
			})
		end)
		if ok then
			signSession = result
			signTheme = theme
			signFallback.Visible = false
		else
			warn("[Blacksmith] Could not render OpenUI on the sign: " .. tostring(result))
			signFallback.Text = text
			signFallback.Visible = true
			signContent.Visible = false
			signHint.Visible = false
			return
		end
	end

	local ok, err = pcall(function()
		signSession:setResponse(text, streaming)
	end)
	if not ok then
		warn("[Blacksmith] Sign render failed: " .. tostring(err))
		signFallback.Text = text
		signFallback.Visible = true
		signContent.Visible = false
		signHint.Visible = false
		return
	end

	signHint.Visible = text == ""
	signContent.Visible = text ~= ""
end

SignPublishRemote.OnServerEvent:Connect(function(player: Player, text: any, streaming: any, themeName: any)
	if type(text) ~= "string" or #text > 20000 then
		return
	end
	latestSignText = text
	latestSignStreaming = streaming == true
	renderSign(latestSignText, latestSignStreaming, themeName)
end)

-- ── Ask flow ─────────────────────────────────────────────────────────────────

local lastAskAt: { [Player]: number } = {}

AskRemote.OnServerEvent:Connect(function(player: Player, text: any)
	if type(text) ~= "string" then
		return
	end
	local question = string.gsub(text, "^%s+", "")
	question = string.gsub(question, "%s+$", "")
	if question == "" then
		reply(player, { ok = false, source = "ask", message = "Ask Brom a question first." })
		return
	end
	if #question > 600 then
		reply(player, { ok = false, source = "ask", message = "That question is too long for Brom." })
		return
	end

	local now = os.clock()
	local last = lastAskAt[player]
	if last ~= nil and now - last < 0.5 then
		reply(player, { ok = false, source = "ask", message = "Give Brom a moment to think." })
		return
	end
	lastAskAt[player] = now

	if server == nil then
		reply(player, {
			ok = false,
			source = "ask",
			message = "The relay isn't configured. Set the Brickbloom relay secrets and try again.",
		})
		return
	end

	local messages = {
		{ role = "system", content = buildSystemPrompt(player) },
		{ role = "user", content = question },
	}
	local ok, err = pcall(function()
		server:ask(player, messages)
	end)
	if not ok then
		warn("[Blacksmith] ask failed: " .. tostring(err))
		reply(
			player,
			{ ok = false, source = "ask", message = "Couldn't reach the relay. Try again in a moment." }
		)
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastAskAt[player] = nil
end)
