--!strict
-- Builds the Blacksmith demo scene from plain Roblox parts, so the place needs
-- no uploaded assets. Main.server.luau expects Workspace.BlacksmithWorld with
-- `Blacksmith` (NPC model) and `Sign` (Part with SignGui) inside it.

local Workspace = game:GetService("Workspace")

local function makePart(
	parent: Instance,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function addPointLight(parent: Instance, color: Color3, brightness: number, range: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = range
	light.Shadows = true
	light.Parent = parent
	return light
end

local existing = Workspace:FindFirstChild("BlacksmithWorld")
if existing then
	existing:Destroy()
end

-- Position the Workspace shell from demo.project.json (CFrames are set in code
-- so the place is robust regardless of how the project file is imported).
local baseplate = Workspace:FindFirstChild("Baseplate")
if baseplate and baseplate:IsA("BasePart") then
	baseplate.CFrame = CFrame.new(0, -10, 0)
end
local spawnLocation = Workspace:FindFirstChild("SpawnLocation")
if spawnLocation and spawnLocation:IsA("BasePart") then
	spawnLocation.CFrame = CFrame.new(0, 0.5, 18)
end

local world = Instance.new("Model")
world.Name = "BlacksmithWorld"

-- ── Plaza and forge structure ────────────────────────────────────────────────

local stone = Color3.fromRGB(104, 100, 94)
local darkStone = Color3.fromRGB(70, 67, 64)
local wood = Color3.fromRGB(112, 74, 42)
local darkWood = Color3.fromRGB(68, 43, 25)
local iron = Color3.fromRGB(63, 68, 78)
local ironLight = Color3.fromRGB(119, 128, 142)

makePart(world, "Plaza", Vector3.new(30, 0.4, 24), CFrame.new(0, 0.2, 0), stone, Enum.Material.Slate)
makePart(
	world,
	"ForgeStep",
	Vector3.new(21, 0.6, 11),
	CFrame.new(0, 0.7, -7.5),
	darkStone,
	Enum.Material.Cobblestone
)

-- Timber frame stall / roof over the forge.
makePart(
	world,
	"BackWall",
	Vector3.new(20, 8, 0.8),
	CFrame.new(0, 4.4, -11.8),
	darkWood,
	Enum.Material.WoodPlanks
)
makePart(
	world,
	"Roof",
	Vector3.new(22, 0.7, 12),
	CFrame.new(0, 8.8, -6.8) * CFrame.Angles(math.rad(-8), 0, 0),
	darkStone,
	Enum.Material.Slate
)
for _, x in { -9.5, 9.5 } do
	for _, z in { -10.8, -2.8 } do
		makePart(world, "Post", Vector3.new(0.75, 8.4, 0.75), CFrame.new(x, 4.2, z), wood, Enum.Material.Wood)
	end
end
makePart(world, "FrontBeam", Vector3.new(20, 0.7, 0.7), CFrame.new(0, 8.3, -2.8), wood, Enum.Material.Wood)

-- Forge fireplace and chimney on the left side of the back wall.
makePart(
	world,
	"Chimney",
	Vector3.new(3.4, 8.4, 2.4),
	CFrame.new(-6.4, 4.6, -10.6),
	stone,
	Enum.Material.Brick
)
makePart(
	world,
	"ForgeHearth",
	Vector3.new(4.0, 1.8, 2.6),
	CFrame.new(-6.4, 1.3, -9.4),
	darkStone,
	Enum.Material.Brick
)
local fire = makePart(
	world,
	"ForgeFire",
	Vector3.new(2.2, 1.4, 0.6),
	CFrame.new(-6.4, 1.8, -8.05),
	Color3.fromRGB(255, 125, 35),
	Enum.Material.Neon
)
fire.CanCollide = false
addPointLight(fire, Color3.fromRGB(255, 145, 65), 4.5, 22)

-- Glowing coals in front of the fire.
for i = 1, 4 do
	local coal = makePart(
		world,
		"Coal",
		Vector3.new(0.45, 0.25, 0.4),
		CFrame.new(-7.6 + i * 0.65, 1.8, -7.75),
		Color3.fromRGB(255, 90, 25) :: Color3,
		Enum.Material.Neon
	)
	coal.CanCollide = false
end

-- Weapon rack on the back wall, right of the forge.
makePart(
	world,
	"RackBar",
	Vector3.new(5.5, 0.35, 0.35),
	CFrame.new(5.6, 4.8, -11.2),
	darkWood,
	Enum.Material.Wood
)
for i = 1, 3 do
	local x = 3.8 + (i - 1) * 1.8
	local blade = makePart(
		world,
		"RackSword",
		Vector3.new(0.22, 2.8, 0.12),
		CFrame.new(x, 4.1, -11.05),
		ironLight,
		Enum.Material.Metal
	)
	blade.CanCollide = false
	local hilt = makePart(
		world,
		"RackSwordHilt",
		Vector3.new(0.9, 0.22, 0.18),
		CFrame.new(x, 5.4, -11.0),
		Color3.fromRGB(190, 150, 55),
		Enum.Material.Metal
	)
	hilt.CanCollide = false
end
local rackShield = makePart(
	world,
	"RackShield",
	Vector3.new(2.2, 2.6, 0.25),
	CFrame.new(7.8, 3.5, -11.2) * CFrame.Angles(0, 0, math.rad(8)),
	Color3.fromRGB(120, 55, 45),
	Enum.Material.WoodPlanks
)
rackShield.CanCollide = false
local rackShieldBoss = makePart(
	world,
	"RackShieldBoss",
	Vector3.new(0.6, 0.6, 0.18),
	CFrame.new(7.8, 3.5, -11.04) * CFrame.Angles(0, 0, math.rad(8)),
	ironLight,
	Enum.Material.Metal
)
rackShieldBoss.CanCollide = false

-- ── Anvil ────────────────────────────────────────────────────────────────────

local anvilPos = Vector3.new(0, 0.4, -2.6)
makePart(
	world,
	"AnvilStump",
	Vector3.new(1.9, 1.5, 1.9),
	CFrame.new(anvilPos + Vector3.new(0, 0.75, 0)),
	wood,
	Enum.Material.Wood
)
makePart(
	world,
	"AnvilBase",
	Vector3.new(1.3, 0.55, 1.0),
	CFrame.new(anvilPos + Vector3.new(0, 1.75, 0)),
	iron,
	Enum.Material.Metal
)
local anvilTop = makePart(
	world,
	"AnvilTop",
	Vector3.new(2.6, 0.65, 1.1),
	CFrame.new(anvilPos + Vector3.new(0, 2.35, 0)),
	iron,
	Enum.Material.Metal
)
anvilTop.CanCollide = true
local anvilHorn = Instance.new("WedgePart")
anvilHorn.Name = "AnvilHorn"
anvilHorn.Anchored = true
anvilHorn.CanCollide = false
anvilHorn.Size = Vector3.new(1.5, 0.55, 0.9)
anvilHorn.CFrame = CFrame.new(anvilPos + Vector3.new(1.9, 2.35, 0)) * CFrame.Angles(0, 0, math.rad(-90))
anvilHorn.Color = iron
anvilHorn.Material = Enum.Material.Metal
anvilHorn.TopSurface = Enum.SurfaceType.Smooth
anvilHorn.BottomSurface = Enum.SurfaceType.Smooth
anvilHorn.Parent = world

-- ── Blacksmith NPC (simple blocky parts, no R15 rig) ────────────────────────

local npc = Instance.new("Model")
npc.Name = "Blacksmith"

local base = Vector3.new(0, 1.0, -6.0)
local function npcPart(
	name: string,
	size: Vector3,
	offset: Vector3,
	color: Color3,
	material: Enum.Material?
): Part
	local p =
		makePart(npc, name, size, CFrame.new(base + offset), color, material or Enum.Material.SmoothPlastic)
	p.Parent = npc
	return p
end

local skin = Color3.fromRGB(214, 164, 120)
local tunic = Color3.fromRGB(54, 67, 48)
local trousers = Color3.fromRGB(48, 45, 52)
local apron = Color3.fromRGB(104, 63, 35)
local beard = Color3.fromRGB(164, 84, 28)

local leftLeg = npcPart("LeftLeg", Vector3.new(0.95, 2.0, 1.05), Vector3.new(-0.56, 1.0, 0), trousers)
local rightLeg = npcPart("RightLeg", Vector3.new(0.95, 2.0, 1.05), Vector3.new(0.56, 1.0, 0), trousers)
local torso = npcPart("Torso", Vector3.new(2.25, 2.3, 1.2), Vector3.new(0, 3.15, 0), tunic)
local apronPart =
	npcPart("Apron", Vector3.new(1.65, 2.1, 0.16), Vector3.new(0, 3.05, 0.64), apron, Enum.Material.Leather)
local belt = npcPart(
	"Belt",
	Vector3.new(2.3, 0.28, 1.28),
	Vector3.new(0, 2.45, 0),
	Color3.fromRGB(48, 34, 24),
	Enum.Material.Leather
)
local leftArm = npcPart("LeftArm", Vector3.new(0.8, 2.15, 0.9), Vector3.new(-1.55, 3.1, 0), tunic)
local rightArm = npcPart("RightArm", Vector3.new(0.8, 2.15, 0.9), Vector3.new(1.55, 3.1, 0), tunic)
local leftHand = npcPart("LeftHand", Vector3.new(0.72, 0.6, 0.8), Vector3.new(-1.55, 2.02, 0.02), skin)
local rightHand = npcPart("RightHand", Vector3.new(0.72, 0.6, 0.8), Vector3.new(1.55, 2.02, 0.02), skin)
local head = npcPart("Head", Vector3.new(1.35, 1.35, 1.35), Vector3.new(0, 4.95, 0), skin)
local hair =
	npcPart("Hair", Vector3.new(1.42, 0.35, 1.42), Vector3.new(0, 5.55, -0.03), Color3.fromRGB(118, 63, 26))
local beardPart = npcPart("Beard", Vector3.new(1.1, 0.75, 0.38), Vector3.new(0, 4.55, 0.66), beard)
local mustache = npcPart("Mustache", Vector3.new(0.8, 0.2, 0.22), Vector3.new(0, 4.86, 0.72), beard)
local leftEye = npcPart(
	"LeftEye",
	Vector3.new(0.14, 0.16, 0.1),
	Vector3.new(-0.3, 5.05, 0.68),
	Color3.fromRGB(28, 22, 18)
)
local rightEye = npcPart(
	"RightEye",
	Vector3.new(0.14, 0.16, 0.1),
	Vector3.new(0.3, 5.05, 0.68),
	Color3.fromRGB(28, 22, 18)
)

-- Stone hammer resting against the NPC's right hand.
local hammerHandle = makePart(
	npc,
	"HammerHandle",
	Vector3.new(0.22, 2.0, 0.22),
	CFrame.new(base + Vector3.new(2.05, 2.0, 0.55)) * CFrame.Angles(math.rad(14), 0, math.rad(-12)),
	wood,
	Enum.Material.Wood
)
hammerHandle.CanCollide = false
local hammerHead = makePart(
	npc,
	"HammerHead",
	Vector3.new(0.85, 0.55, 0.55),
	CFrame.new(base + Vector3.new(2.25, 2.95, 0.55)) * CFrame.Angles(math.rad(14), 0, math.rad(-12)),
	iron,
	Enum.Material.Metal
)
hammerHead.CanCollide = false

npc.PrimaryPart = torso
for _, p in npc:GetDescendants() do
	if p:IsA("BasePart") then
		p.Anchored = true
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
	end
end

-- Nameplate.
local nameplate = Instance.new("BillboardGui")
nameplate.Name = "Nameplate"
nameplate.AlwaysOnTop = true
nameplate.MaxDistance = 70
nameplate.Size = UDim2.fromOffset(220, 58)
nameplate.StudsOffset = Vector3.new(0, 1.55, 0)
nameplate.Adornee = head
nameplate.Parent = head

local plateBg = Instance.new("Frame")
plateBg.Name = "Background"
plateBg.Size = UDim2.fromScale(1, 1)
plateBg.BackgroundColor3 = Color3.fromRGB(24, 20, 17)
plateBg.BackgroundTransparency = 0.18
plateBg.BorderSizePixel = 0
plateBg.Parent = nameplate
local plateCorner = Instance.new("UICorner")
plateCorner.CornerRadius = UDim.new(0, 10)
plateCorner.Parent = plateBg
local plateStroke = Instance.new("UIStroke")
plateStroke.Color = Color3.fromRGB(197, 154, 72)
plateStroke.Thickness = 2
plateStroke.Parent = plateBg

local plateTitle = Instance.new("TextLabel")
plateTitle.Name = "Name"
plateTitle.BackgroundTransparency = 1
plateTitle.Position = UDim2.new(0, 8, 0, 4)
plateTitle.Size = UDim2.new(1, -16, 0, 28)
plateTitle.Font = Enum.Font.GothamBold
plateTitle.TextSize = 18
plateTitle.TextColor3 = Color3.fromRGB(248, 232, 196)
plateTitle.Text = "Brom the Blacksmith"
plateTitle.Parent = plateBg

local plateSubtitle = Instance.new("TextLabel")
plateSubtitle.Name = "Subtitle"
plateSubtitle.BackgroundTransparency = 1
plateSubtitle.Position = UDim2.new(0, 8, 0, 30)
plateSubtitle.Size = UDim2.new(1, -16, 0, 20)
plateSubtitle.Font = Enum.Font.GothamMedium
plateSubtitle.TextSize = 13
plateSubtitle.TextColor3 = Color3.fromRGB(210, 190, 150)
plateSubtitle.Text = "⚒ Blacksmith — talk to trade"
plateSubtitle.Parent = plateBg

npc.Parent = world

-- ── Wooden sign with a SurfaceGui that mirrors the latest answer ────────────

local signPos = Vector3.new(9.2, 5.5, 2.2)
local signBoard = makePart(
	world,
	"Sign",
	Vector3.new(7.4, 8.8, 0.45),
	CFrame.lookAt(signPos, Vector3.new(1, 5.5, 13)),
	wood,
	Enum.Material.WoodPlanks
)
local signCF = signBoard.CFrame

local signTrimColor = darkWood
for _, offset in { Vector3.new(0, 4.35, 0), Vector3.new(0, -4.35, 0) } do
	local trim = makePart(
		world,
		"SignTrim",
		Vector3.new(7.9, 0.45, 0.6),
		signCF * CFrame.new(offset),
		signTrimColor,
		Enum.Material.Wood
	)
	trim.CanCollide = false
end
for _, offset in { Vector3.new(3.65, 0, 0), Vector3.new(-3.65, 0, 0) } do
	local trim = makePart(
		world,
		"SignTrimSide",
		Vector3.new(0.45, 8.8, 0.6),
		signCF * CFrame.new(offset),
		signTrimColor,
		Enum.Material.Wood
	)
	trim.CanCollide = false
end
makePart(
	world,
	"SignPost",
	Vector3.new(0.75, 5.5, 0.75),
	CFrame.new(9.2, 3.0, 2.2),
	darkWood,
	Enum.Material.Wood
)
makePart(
	world,
	"SignFoot",
	Vector3.new(3.2, 0.4, 2.2),
	CFrame.new(9.2, 0.6, 2.2),
	darkStone,
	Enum.Material.Cobblestone
)

local signGui = Instance.new("SurfaceGui")
signGui.Name = "SignGui"
signGui.Face = Enum.NormalId.Front
signGui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
signGui.CanvasSize = Vector2.new(420, 500)
signGui.LightInfluence = 0
signGui.AlwaysOnTop = false
signGui.Parent = signBoard

local signBg = Instance.new("Frame")
signBg.Name = "SignBackground"
signBg.Size = UDim2.fromScale(1, 1)
signBg.BackgroundColor3 = Color3.fromRGB(66, 46, 29)
signBg.BorderSizePixel = 0
signBg.Parent = signGui
local signBgStroke = Instance.new("UIStroke")
signBgStroke.Color = Color3.fromRGB(183, 139, 72)
signBgStroke.Thickness = 4
signBgStroke.Parent = signBg
local signBgPadding = Instance.new("UIPadding")
signBgPadding.PaddingTop = UDim.new(0, 10)
signBgPadding.PaddingBottom = UDim.new(0, 10)
signBgPadding.PaddingLeft = UDim.new(0, 10)
signBgPadding.PaddingRight = UDim.new(0, 10)
signBgPadding.Parent = signBg

local signHint = Instance.new("TextLabel")
signHint.Name = "SignHint"
signHint.Size = UDim2.fromScale(1, 1)
signHint.BackgroundTransparency = 1
signHint.Font = Enum.Font.GothamBold
signHint.TextSize = 28
signHint.TextWrapped = true
signHint.TextColor3 = Color3.fromRGB(244, 226, 188)
signHint.Text = "⚔️\nBrom's Board\n\nAsk Brom a question\nand the answer will\nappear here."
signHint.Parent = signBg

local signContent = Instance.new("Frame")
signContent.Name = "SignContent"
signContent.Size = UDim2.fromScale(1, 1)
signContent.BackgroundTransparency = 1
signContent.Visible = false
signContent.Parent = signBg

local signFallback = Instance.new("TextLabel")
signFallback.Name = "SignFallback"
signFallback.Size = UDim2.fromScale(1, 1)
signFallback.BackgroundTransparency = 1
signFallback.Font = Enum.Font.RobotoMono
signFallback.TextSize = 16
signFallback.TextWrapped = true
signFallback.TextXAlignment = Enum.TextXAlignment.Left
signFallback.TextYAlignment = Enum.TextYAlignment.Top
signFallback.TextColor3 = Color3.fromRGB(244, 226, 188)
signFallback.Text = ""
signFallback.Visible = false
signFallback.ZIndex = 5
signFallback.Parent = signBg

-- Warm lantern lights around the front of the stall.
for _, pos in { Vector3.new(-8.8, 6.2, -3.2), Vector3.new(8.8, 6.2, -3.2) } do
	local lantern = makePart(
		world,
		"Lantern",
		Vector3.new(0.5, 0.7, 0.5),
		CFrame.new(pos),
		Color3.fromRGB(255, 194, 92),
		Enum.Material.Neon
	)
	lantern.CanCollide = false
	addPointLight(lantern, Color3.fromRGB(255, 190, 100), 2.4, 16)
end

world.Parent = Workspace
