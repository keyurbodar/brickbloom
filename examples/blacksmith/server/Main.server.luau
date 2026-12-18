--!strict
-- Blacksmith demo server: coins, prompts, OpenUI transport, server-validated
-- shop actions, and mirroring the latest answer onto the world sign.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")

local OpenUIFolder = ReplicatedStorage:WaitForChild("OpenUI") :: any
local OpenUI = require(OpenUIFolder) :: any
local Assets = require(OpenUIFolder:WaitForChild("assets")) :: any
local Filter = require(OpenUIFolder:WaitForChild("transport"):WaitForChild("filter")) :: any
local SharedFolder = ReplicatedStorage:WaitForChild("BlacksmithShared") :: any
local Actions = require(SharedFolder:WaitForChild("Actions")) :: any

local STARTING_COINS = 250
local STARTING_LEVEL = 1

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

local catalogByName: { [string]: any } = {}
local catalogById: { [string]: any } = {}
for _, item in CATALOG do
	catalogByName[string.lower(item.name)] = item
	catalogById[item.id] = item
end

local questByName: { [string]: any } = {}
local questById: { [string]: any } = {}
for _, quest in QUESTS do
	questByName[string.lower(quest.name)] = quest
	questById[quest.id] = quest
end

local function normalizeKey(raw: any): string?
	if type(raw) ~= "string" then
		return nil
	end
	local value = string.lower(string.gsub(raw, "^%s+", ""))
	value = string.lower(string.gsub(value, "%s+$", ""))
	if value == "" then
		return nil
	end
	return value
end

local function resolveItem(raw: any): any?
	local key = normalizeKey(raw)
	if key == nil then
		return nil
	end
	return catalogById[key] or catalogByName[key]
end

local function resolveQuest(raw: any): any?
	local key = normalizeKey(raw)
	if key == nil then
		return nil
	end
	return questById[key] or questByName[key]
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

local function getLevel(player: Player): number
	local attr = player:GetAttribute("Level")
	if type(attr) == "number" and attr == attr then
		return math.max(1, math.floor(attr))
	end
	local leaderstats = player:FindFirstChild("leaderstats")
	if leaderstats then
		local level = leaderstats:FindFirstChild("Level")
		if level and level:IsA("IntValue") then
			return math.max(1, math.floor(level.Value))
		end
	end
	return STARTING_LEVEL
end

local function setupPlayer(player: Player)
	getCoinsValue(player)
	if player:GetAttribute("Level") == nil then
		player:SetAttribute("Level", STARTING_LEVEL)
	end
	local quests = Instance.new("Folder")
	quests.Name = "Quests"
	quests.Parent = player
end

for _, player in Players:GetPlayers() do
	setupPlayer(player)
end
Players.PlayerAdded:Connect(setupPlayer)

local function getActiveQuest(player: Player): string?
	local attr = player:GetAttribute("ActiveQuest")
	if type(attr) == "string" and attr ~= "" then
		return attr
	end
	local questFolder = player:FindFirstChild("Quests")
	if questFolder then
		for _, child in questFolder:GetChildren() do
			if child:IsA("StringValue") and child.Name ~= "" then
				local quest = resolveQuest(child.Name)
				return if quest ~= nil then quest.id else child.Name
			end
		end
	end
	return nil
end

local function getEquippedItem(player: Player): string?
	local character = player.Character
	if character == nil then
		return nil
	end
	for _, child in character:GetChildren() do
		if child:IsA("Tool") then
			local item = resolveItem(child.Name)
			return if item ~= nil then item.id else child.Name
		end
	end
	return nil
end

local function buildGameContext(player: Player): string
	local coins = getCoinsValue(player).Value
	local activeQuest = getActiveQuest(player)
	local equipped = getEquippedItem(player)
	local parts = {
		string.format("Level %d apprentice", getLevel(player)),
		string.format("%d coins", coins),
		if activeQuest ~= nil then string.format("quest '%s' active", activeQuest) else "no active quest",
		if equipped ~= nil then "equipped " .. equipped else "nothing equipped",
	}
	return table.concat(parts, ", ")
end

local gameCatalog = Assets.new(CATALOG)
-- Declares the game actions so @Buy(...) in answers parses on the sign too.
local signLibrary = OpenUI.Components.create({ actions = Actions })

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
local SignThemeRemote = makeRemote("SignTheme")

-- Set further down, once the sign exists. Answers can't arrive before then.
local mirrorToSign: (Player, string, string, boolean, boolean) -> () = function() end

-- ── Transport config ─────────────────────────────────────────────────────────

-- The relay URL is plain config (a ServerStorage attribute). The shared secret
-- comes from HttpService:GetSecret, which returns a Secret that Server passes
-- through untouched; a string attribute is the Studio fallback.
local function readAttribute(name: string): string?
	local attr = ServerStorage:GetAttribute(name)
	if type(attr) == "string" and attr ~= "" then
		return attr
	end
	return nil
end

local function readSecret(name: string): any
	local ok, value = pcall(function()
		return HttpService:GetSecret(name)
	end)
	if ok and value ~= nil and (typeof(value) == "Secret" or (type(value) == "string" and value ~= "")) then
		return value
	end
	return readAttribute(name)
end

local relayUrl = readAttribute("brickbloom_relay_url")
local relaySecret = readSecret("brickbloom_relay_secret")

if relayUrl == nil or relaySecret == nil then
	warn(
		"[Blacksmith] Missing relay config. Set the ServerStorage attribute brickbloom_relay_url and "
			.. "the HttpService secret brickbloom_relay_secret (or a ServerStorage attribute with that name)."
	)
end

local transportOk, serverOrErr = pcall(function()
	return OpenUI.Server.new({
		relayUrl = relayUrl or "",
		secret = relaySecret or "",
		actions = Actions,
		game = {
			name = "Brickbloom Blacksmith",
			catalog = gameCatalog,
			context = buildGameContext,
		},
		onAnswer = function(player: Player, id: string, text: string, done: boolean, failed: boolean)
			mirrorToSign(player, id, text, done, failed)
		end,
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

-- ── System prompt: persona, components and quest offers ─────────────────────

local function buildSystemPrompt(): string
	local lines = {
		"You are Brom the Blacksmith, a warm, gruff fantasy shopkeeper in the Roblox game Brickbloom.",
		"Reply with ONLY valid OpenUI Lang. No markdown fences, no prose outside the UI.",
		"Use the Brickbloom library components: Panel, Shop, ItemTile, Dialogue, Choice, Quest, Objective, Reward, Button, Grid, Card, Callout, Text, Title, Tag, Metric.",
		"If the player cannot afford something, say so in character and point them at cheaper wares.",
		"",
		"AVAILABLE QUESTS (pass the quest id to @AcceptQuest):",
	}
	for _, quest in QUESTS do
		table.insert(
			lines,
			string.format(
				"- %s — %s: %s Reward: %d coins.",
				quest.id,
				quest.name,
				quest.description,
				quest.reward
			)
		)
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
	local itemId = if type(params) == "table" then params.itemId else nil
	local item = resolveItem(itemId)
	if item == nil then
		return reply(player, { ok = false, message = "Brom doesn't stock that item." })
	end
	local quantity = if type(params) == "table" and params.quantity ~= nil then params.quantity else 1
	if type(quantity) ~= "number" or quantity < 1 or quantity ~= math.floor(quantity) then
		return reply(player, { ok = false, message = "Quantity must be a whole number of at least 1." })
	end

	local totalPrice = item.price * quantity
	local coins = getCoinsValue(player)
	if coins.Value < totalPrice then
		return reply(player, {
			ok = false,
			message = string.format(
				"Not enough coins for %s%s. It costs %d and you have %d.",
				item.name,
				if quantity > 1 then string.format(" x%d", quantity) else "",
				totalPrice,
				coins.Value
			),
		})
	end

	local backpack = player:FindFirstChild("Backpack")
	if not backpack then
		backpack = Instance.new("Backpack")
		backpack.Parent = player
	end

	local remaining = coins.Value - totalPrice
	setCoins(player, remaining)
	for _ = 1, quantity do
		local tool = makeTool(item)
		tool.Parent = backpack
	end

	return reply(player, {
		ok = true,
		message = string.format(
			"Bought %s%s for %d coins! %d coins left.",
			item.name,
			if quantity > 1 then string.format(" x%d", quantity) else "",
			totalPrice,
			remaining
		),
		item = item.name,
		itemId = item.id,
		quantity = quantity,
		price = totalPrice,
	})
end

local function equipItem(player: Player, params: any)
	local itemId = if type(params) == "table" then params.itemId else nil
	local item = resolveItem(itemId)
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
	return reply(player, {
		ok = true,
		message = string.format("Equipped %s.", item.name),
		item = item.name,
		itemId = item.id,
	})
end

local function acceptQuest(player: Player, params: any)
	local questId = if type(params) == "table" then params.questId else nil
	local quest = resolveQuest(questId)
	if quest == nil then
		return reply(player, { ok = false, message = "Brom doesn't have that quest." })
	end

	local displayName = quest.name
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
	entry.Value = quest.description
	entry.Parent = questFolder
	player:SetAttribute("ActiveQuest", quest.id)

	return reply(player, {
		ok = true,
		message = string.format("Quest accepted: %s. Reward: %d coins.", displayName, quest.reward),
		quest = displayName,
		questId = quest.id,
	})
end

local function comingSoon(player: Player, _params: any)
	return reply(player, { ok = false, message = "Coming soon" })
end

if server ~= nil then
	server:onAction("Buy", buyItem)
	server:onAction("Equip", equipItem)
	server:onAction("AcceptQuest", acceptQuest)
	server:onAction("Craft", comingSoon)
	server:onAction("Teleport", comingSoon)
	server:onAction("Trade", comingSoon)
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
		if type(candidate) == "table" then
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
				library = signLibrary,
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

local SIGN_STREAM_INTERVAL = 0.5
local SIGN_THEME_COOLDOWN = 1

local function filterSignText(player: Player, text: string): string?
	local ok, result = pcall(function()
		return Filter.program(text, Filter.roblox(player, nil, "broadcast"))
	end)
	if not ok then
		warn("[Blacksmith] Sign text filtering failed: " .. tostring(result))
		return nil
	end
	if type(result) ~= "string" then
		return nil
	end
	return result
end

-- The sign shows the most recent answer anyone asked for. Text comes from the server's own
-- copy of the answer (already filtered for the asker) and is filtered again for everyone
-- nearby. Filtering yields, so one worker renders the newest pending text at a time.
local signTarget: { player: Player, id: string, text: string, done: boolean }? = nil
local signThemeName: string = "fantasy"
local signWorking = false
local lastSignRenderAt = 0

local function runSignWorker()
	if signWorking then
		return
	end
	signWorking = true
	task.spawn(function()
		while signTarget ~= nil do
			local target = signTarget
			signTarget = nil
			if not target.done then
				local wait = SIGN_STREAM_INTERVAL - (os.clock() - lastSignRenderAt)
				if wait > 0 then
					task.wait(wait)
					-- A newer snapshot of the same answer replaces this one.
					if signTarget ~= nil and signTarget.id == target.id then
						continue
					end
				end
			end
			if target.player.Parent ~= nil then
				local filtered = filterSignText(target.player, target.text)
				if filtered ~= nil then
					latestSignText = filtered
					latestSignStreaming = not target.done
					lastSignRenderAt = os.clock()
					renderSign(latestSignText, latestSignStreaming, signThemeName)
				end
			end
		end
		signWorking = false
	end)
end

mirrorToSign = function(player: Player, id: string, text: string, done: boolean, failed: boolean)
	if failed or text == "" then
		return
	end
	signTarget = { player = player, id = id, text = text, done = done }
	runSignWorker()
end

local lastSignThemeAt: { [Player]: number } = {}

SignThemeRemote.OnServerEvent:Connect(function(player: Player, themeName: any)
	if type(themeName) ~= "string" or #themeName > 32 then
		return
	end
	local themes = OpenUI.Themes or {}
	if type(themes[themeName]) ~= "table" then
		return
	end
	local now = os.clock()
	local last = lastSignThemeAt[player]
	if last ~= nil and now - last < SIGN_THEME_COOLDOWN then
		return
	end
	lastSignThemeAt[player] = now
	signThemeName = themeName
	if latestSignText ~= "" then
		renderSign(latestSignText, latestSignStreaming, signThemeName)
	end
end)

-- ── Ask flow ─────────────────────────────────────────────────────────────────

local lastAskAt: { [Player]: number } = {}

AskRemote.OnServerEvent:Connect(function(player: Player, text: any)
	if type(text) ~= "string" then
		return
	end
	-- Rate-limit every request, valid or not, before doing any work on it.
	local now = os.clock()
	local last = lastAskAt[player]
	if last ~= nil and now - last < 0.5 then
		reply(player, { ok = false, source = "ask", message = "Give Brom a moment to think." })
		return
	end
	lastAskAt[player] = now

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

	if server == nil then
		reply(player, {
			ok = false,
			source = "ask",
			message = "The relay isn't configured. Set the Brickbloom relay secrets and try again.",
		})
		return
	end

	local messages = {
		{ role = "system", content = buildSystemPrompt() },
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
	lastSignThemeAt[player] = nil
end)
