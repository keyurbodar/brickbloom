local requireModule: any = require
local roblox: any = requireModule("@lune/roblox")
local T = require("../t")
local Assets = require("../../src/OpenUI/assets")
local ItemPreview = require("../../src/OpenUI/components/item-preview")

local env: any = getfenv()
env.Color3 = roblox.Color3
env.Vector3 = roblox.Vector3
env.Vector2 = roblox.Vector2
env.CFrame = roblox.CFrame
env.UDim = roblox.UDim
env.UDim2 = roblox.UDim2
env.Enum = roblox.Enum

local function makeTheme()
	return {
		color = {
			surface = roblox.Color3.fromRGB(30, 32, 42),
			surfaceAlt = roblox.Color3.fromRGB(46, 48, 62),
			surfaceSunken = roblox.Color3.fromRGB(18, 20, 28),
			text = roblox.Color3.fromRGB(245, 245, 250),
			border = roblox.Color3.fromRGB(10, 10, 14),
		},
		tone = {
			common = {
				fill = roblox.Color3.fromRGB(70, 74, 90),
				text = roblox.Color3.fromRGB(240, 240, 245),
				stroke = roblox.Color3.fromRGB(20, 22, 30),
			},
			legendary = {
				fill = roblox.Color3.fromRGB(180, 120, 20),
				text = roblox.Color3.fromRGB(255, 245, 200),
				stroke = roblox.Color3.fromRGB(90, 55, 5),
			},
		},
		radius = { sm = 8, md = 12, lg = 16 },
		stroke = { thick = 3 },
	}
end

local function makeSignal(): any
	local signal: any = { handlers = {}, disconnectedCount = 0 }
	function signal:Connect(fn: (...any) -> ())
		local connection = { Connected = true }
		function connection:Disconnect()
			if self.Connected then
				self.Connected = false
				signal.disconnectedCount += 1
			end
		end
		table.insert(self.handlers, { connection = connection, fn = fn })
		return connection
	end
	function signal:Fire(...: any)
		for _, entry in self.handlers do
			if entry.connection.Connected then
				entry.fn(...)
			end
		end
	end
	function signal:activeCount(): number
		local count = 0
		for _, entry in self.handlers do
			if entry.connection.Connected then
				count += 1
			end
		end
		return count
	end
	return signal
end

local function makeFakeModel(name: string)
	local clone: any = nil
	local model: any = {}
	function model:Clone()
		clone = {
			Name = name,
			Parent = nil,
			pivots = {},
		}
		clone.pivot = roblox.CFrame.identity
		function clone:GetBoundingBox()
			return roblox.CFrame.new(0, 0, 0), roblox.Vector3.new(2, 2, 2)
		end
		function clone:GetPivot()
			return self.pivot
		end
		function clone:PivotTo(cf)
			self.pivot = cf
			table.insert(self.pivots, cf)
		end
		return clone
	end
	function model:GetBoundingBox()
		return roblox.CFrame.new(0, 0, 0), roblox.Vector3.new(2, 2, 2)
	end
	function model:GetPivot()
		return roblox.CFrame.identity
	end
	function model:clone()
		return clone
	end
	return model
end

local function resolved(catalog: any, ref: any): any
	local item = catalog:resolve(ref)
	T.ok(item ~= nil, "expected to resolve " .. T.show(ref))
	return item
end

return function(it)
	it("resolves items by id, name and normalized slug", function()
		local catalog = Assets.new()
		catalog:register("iron_sword", {
			name = "Iron Sword",
			image = "rbxassetid://12345",
			price = 150,
			currency = "coins",
			rarity = "uncommon",
		})

		T.eq(resolved(catalog, "iron_sword").id, "iron_sword")
		T.eq(resolved(catalog, "Iron Sword").id, "iron_sword")
		T.eq(resolved(catalog, "IRON SWORD").id, "iron_sword")
		T.eq(resolved(catalog, "iron sword").id, "iron_sword")
		T.eq(resolved(catalog, "iron-sword").id, "iron_sword")
		T.eq(resolved(catalog, "IronSword").id, "iron_sword")
		T.eq(resolved(catalog, "iron_sword ").id, "iron_sword")
		T.eq(catalog:resolve("unknown item"), nil)
		T.eq(catalog:resolve(""), nil)
		T.eq(catalog:resolve(42), nil)

		-- id takes priority over a colliding name.
		catalog:register("heroes_sword", { name = "Iron Sword" })
		T.eq(resolved(catalog, "Iron Sword").id, "heroes_sword")

		local fromList = Assets.new({
			{ id = "bow", name = "Long Bow", price = 75 },
			{ id = "arrow", name = "Arrow" },
		})
		T.eq(resolved(fromList, "Long Bow").id, "bow")
		T.eq(resolved(fromList, "long-bow").price, 75)

		local fromMap = Assets.new({
			moon_blade = { name = "Moon Blade", price = 900 },
		})
		T.eq(resolved(fromMap, "moon blade").id, "moon_blade")
	end)

	it("whitelists image urls and rejects arbitrary http urls", function()
		local catalog = Assets.new()
		catalog:register("iron_sword", { name = "Iron Sword", image = "rbxassetid://12345" })
		catalog:register("scam", { name = "Scam", image = "https://evil.example/item.png" })
		catalog:register("bad_scheme", { name = "Bad Scheme", image = "javascript:alert(1)" })

		T.eq(catalog:resolveImage("iron_sword"), "rbxassetid://12345")
		T.eq(catalog:resolveImage("Iron Sword"), "rbxassetid://12345")
		T.eq(catalog:resolveImage("iron-sword"), "rbxassetid://12345")
		T.eq(catalog:resolveImage("scam"), nil)
		T.eq(catalog:resolveImage("https://evil.example/item.png"), nil)
		T.eq(catalog:resolveImage("http://evil.example/item.png"), nil)
		T.eq(catalog:resolveImage("bad_scheme"), nil)
		T.eq(catalog:resolveImage("unknown"), nil)
		T.eq(catalog:resolveImage(nil), nil)

		T.eq(catalog:resolveImage("rbxassetid://9876"), "rbxassetid://9876")
		T.eq(catalog:resolveImage("rbxasset://textures/face.png"), "rbxasset://textures/face.png")
		T.eq(
			catalog:resolveImage("rbxthumb://type=Asset&id=123&w=150&h=150"),
			"rbxthumb://type=Asset&id=123&w=150&h=150"
		)
		T.eq(catalog:resolveImage("rbxassetid://not-digits"), nil)
		T.eq(catalog:resolveImage("rbxassetid://"), nil)
		T.eq(catalog:resolveImage("rbxasset://"), nil)
		T.eq(catalog:resolveImage("rbxthumb://"), nil)
		T.eq(catalog:resolveImage("https://evil.example/rbxassetid://1"), nil)
	end)

	it("builds a compact prompt list with id, name, price and rarity", function()
		local catalog = Assets.new()
		catalog:register("iron_sword", {
			name = "Iron Sword",
			price = 150,
			currency = "coins",
			rarity = "uncommon",
			description = "A trusty blade",
		})
		catalog:register("moon_blade", {
			name = "Moon Blade",
			price = 900,
			currency = "gems",
			rarity = "legendary",
		})
		catalog:register("apple", { name = "Apple" })

		local prompt = catalog:toPrompt()
		T.ok(string.find(prompt, "- iron_sword | Iron Sword | 150 coins | uncommon", 1, true) ~= nil)
		T.ok(string.find(prompt, "- moon_blade | Moon Blade | 900 gems | legendary", 1, true) ~= nil)
		T.ok(string.find(prompt, "- apple | Apple", 1, true) ~= nil)
		T.ok(string.find(prompt, "https://", 1, true) == nil)
		T.eq(Assets.new():toPrompt(), "")
	end)

	it("builds a catalog from a folder of Models/Tools using attributes", function()
		local folder = roblox.Instance.new("Folder")

		local sword = roblox.Instance.new("Tool")
		sword.Name = "IronSword"
		sword:SetAttribute("DisplayName", "Iron Sword")
		sword:SetAttribute("Price", 150)
		sword:SetAttribute("Currency", "coins")
		sword:SetAttribute("Rarity", "uncommon")
		sword:SetAttribute("Image", "rbxassetid://555")
		sword:SetAttribute("Description", "A trusty blade")
		sword.Parent = folder

		local potion = roblox.Instance.new("Model")
		potion.Name = "HealthPotion"
		potion:SetAttribute("Price", 25)
		potion.Parent = folder

		local nested = roblox.Instance.new("Folder")
		nested.Name = "Armour"
		nested.Parent = folder

		local shield = roblox.Instance.new("Model")
		shield.Name = "IronShield"
		shield:SetAttribute("DisplayName", "Iron Shield")
		shield:SetAttribute("Rarity", "rare")
		shield.Parent = nested

		local catalog = Assets.fromFolder(folder)

		local iron = resolved(catalog, "Iron Sword")
		T.ok(iron ~= nil)
		T.eq(iron.id, "IronSword")
		T.eq(iron.name, "Iron Sword")
		T.eq(iron.price, 150)
		T.eq(iron.currency, "coins")
		T.eq(iron.rarity, "uncommon")
		T.eq(iron.image, "rbxassetid://555")
		T.eq(iron.description, "A trusty blade")
		T.ok(iron.model == sword)
		T.eq(resolved(catalog, "iron_sword").id, "IronSword")
		T.eq(catalog:resolveImage("Iron Sword"), "rbxassetid://555")

		local health = resolved(catalog, "HealthPotion")
		T.ok(health ~= nil)
		T.eq(health.name, "HealthPotion")
		T.eq(health.price, 25)
		T.ok(health.model == potion)
		T.eq(health.rarity, nil)

		local ironShield = resolved(catalog, "Iron Shield")
		T.ok(ironShield ~= nil)
		T.eq(ironShield.id, "IronShield")
		T.eq(ironShield.rarity, "rare")
		T.ok(ironShield.model == shield)
	end)

	it("resolves model paths lazily under ReplicatedStorage", function()
		local root = roblox.Instance.new("Folder")
		local items = roblox.Instance.new("Folder")
		items.Name = "Items"
		items.Parent = root
		local lazy = roblox.Instance.new("Model")
		lazy.Name = "LazySword"
		lazy.Parent = items

		local catalog = Assets.new()
		catalog:register("lazy_sword", { name = "Lazy Sword", model = "Items/LazySword" })
		local item = resolved(catalog, "lazy_sword")
		T.eq(item.model, "Items/LazySword")
		T.ok(catalog:resolveModel("lazy_sword", root) == lazy)
		T.ok(catalog:resolveModel("Items/LazySword", root) == lazy)
		T.eq(catalog:resolveModel("Items/Missing", root), nil)
		T.eq(catalog:resolveModel("../Items/LazySword", root), nil)
		T.eq(Assets.resolveModelPath("Items/LazySword", root), lazy)
		T.eq(Assets.resolveModelPath(42, root), nil)
	end)

	it("renders a ViewportFrame vnode with camera, model clone and theme colours", function()
		local theme = makeTheme()
		local model = makeFakeModel("IronSword")
		local fakeCamera: any = { Name = "", FieldOfView = 0, CFrame = nil, Parent = nil }

		local oldInstance = env.Instance
		local oldGame = env.game
		local renderStepped = makeSignal()
		local heartbeat = makeSignal()
		env.Instance = {
			new = function(class: string)
				if class == "Camera" then
					return fakeCamera
				end
				error("unexpected Instance.new(" .. class .. ")")
			end,
		}
		env.game = {
			GetService = function(_, name: string)
				if name == "RunService" then
					return { RenderStepped = renderStepped, Heartbeat = heartbeat }
				end
				error("unexpected service " .. name)
			end,
		}

		local ok, err = pcall(function()
			local catalog = Assets.new()
			catalog:register("iron_sword", { name = "Iron Sword", model = model })

			local vnode = ItemPreview.vnode(theme, { assets = catalog }, { model = "iron_sword", size = 120 })
			T.eq(vnode.kind, "host")
			T.eq(vnode.class, "ViewportFrame")
			T.ok(vnode.props.Size ~= nil)
			T.ok(vnode.props.Ambient == theme.color.surfaceAlt)
			T.ok(vnode.props.LightColor == theme.color.text)
			T.eq(vnode.props.LightColor, theme.color.text)
			T.ok(type(vnode.props.Ref) == "function")
			T.eq(#vnode.children, 1)
			T.eq(vnode.children[1].class, "UICorner")

			local frame: any = {
				Visible = true,
				Parent = {},
				AbsoluteSize = roblox.Vector2.new(128, 128),
				Destroying = makeSignal(),
				AncestryChanged = makeSignal(),
			}
			vnode.props.Ref(frame)

			local clone = model:clone()
			T.ok(clone ~= nil)
			T.ok(clone.Parent == frame)
			T.ok(frame.CurrentCamera == fakeCamera)
			T.ok(fakeCamera.Parent == frame)
			T.eq(fakeCamera.FieldOfView, 40)
			T.ok(fakeCamera.CFrame ~= nil)

			T.eq(renderStepped:activeCount(), 1)
			T.eq(heartbeat:activeCount(), 0)
			T.eq(frame.Destroying:activeCount(), 1)
			T.eq(frame.AncestryChanged:activeCount(), 1)

			-- One rotation per 8 seconds: 1s gives a partial rotation, 8s returns to the start.
			renderStepped:Fire(1)
			T.eq(#clone.pivots, 1)
			local afterOne = clone.pivots[1]
			T.ok(afterOne.RightVector.Y == 0)
			T.ok(math.abs(afterOne.RightVector.X) < 0.99)

			-- No spin while the frame is not visible.
			frame.Visible = false
			renderStepped:Fire(1)
			T.eq(#clone.pivots, 1)
			frame.Visible = true

			renderStepped:Fire(1)
			T.eq(#clone.pivots, 2)
			renderStepped:Fire(6)
			local afterEight = clone.pivots[#clone.pivots]
			local right = afterEight.RightVector
			T.ok(math.abs(right.X - 1) < 1e-4)
			T.ok(math.abs(right.Y) < 1e-4)
			T.ok(math.abs(right.Z) < 1e-4)

			-- Destroying disconnects the render loop and destroy listeners.
			frame.Destroying:Fire()
			T.eq(renderStepped:activeCount(), 0)
			T.eq(frame.Destroying:activeCount(), 0)
			T.eq(frame.AncestryChanged:activeCount(), 0)
			local pivotsAfterDestroy = #clone.pivots
			renderStepped:Fire(1)
			T.eq(#clone.pivots, pivotsAfterDestroy)
		end)

		env.Instance = oldInstance
		env.game = oldGame
		if not ok then
			error(err, 0)
		end
	end)

	it("disconnects the spin loop when unparented (AncestryChanged)", function()
		local theme = makeTheme()
		local model = makeFakeModel("Shield")
		local fakeCamera: any = { Name = "", FieldOfView = 0, CFrame = nil, Parent = nil }
		local oldInstance = env.Instance
		local oldGame = env.game
		local renderStepped = makeSignal()
		env.Instance = {
			new = function()
				return fakeCamera
			end,
		}
		env.game = {
			GetService = function()
				return { RenderStepped = renderStepped }
			end,
		}

		local ok, err = pcall(function()
			local vnode = ItemPreview.vnode(
				theme,
				{},
				{ model = model, size = roblox.UDim2.fromOffset(96, 96) }
			)
			local frame: any = {
				Visible = true,
				Parent = {},
				AbsoluteSize = roblox.Vector2.new(96, 96),
				Destroying = makeSignal(),
				AncestryChanged = makeSignal(),
			}
			vnode.props.Ref(frame)
			T.eq(renderStepped:activeCount(), 1)
			frame.AncestryChanged:Fire(frame, nil)
			T.eq(renderStepped:activeCount(), 0)
			T.eq(frame.Destroying:activeCount(), 0)
		end)

		env.Instance = oldInstance
		env.game = oldGame
		if not ok then
			error(err, 0)
		end
	end)

	it("does not connect a spin loop when spin is false", function()
		local theme = makeTheme()
		local model = makeFakeModel("Potion")
		local fakeCamera: any = { Name = "", FieldOfView = 0, CFrame = nil, Parent = nil }
		local oldInstance = env.Instance
		local oldGame = env.game
		local renderStepped = makeSignal()
		env.Instance = {
			new = function()
				return fakeCamera
			end,
		}
		env.game = {
			GetService = function()
				return { RenderStepped = renderStepped }
			end,
		}

		local ok, err = pcall(function()
			local vnode = ItemPreview.vnode(theme, {}, { model = model, size = 96, spin = false })
			local frame: any = {
				Visible = true,
				Parent = {},
				AbsoluteSize = roblox.Vector2.new(96, 96),
				Destroying = makeSignal(),
				AncestryChanged = makeSignal(),
			}
			vnode.props.Ref(frame)
			T.eq(renderStepped:activeCount(), 0)
			T.ok(fakeCamera.CFrame ~= nil)
		end)

		env.Instance = oldInstance
		env.game = oldGame
		if not ok then
			error(err, 0)
		end
	end)

	it("falls back to image, then emoji/initial tile, when the model is missing", function()
		local theme = makeTheme()
		local catalog = Assets.new()
		catalog:register("pictured", { name = "Pictured Sword", image = "rbxassetid://777" })
		catalog:register("scam", { name = "Scam Item", image = "https://evil.example/x.png" })
		catalog:register("glyph", { name = "Glyph Item", icon = "⚔️", rarity = "legendary" })
		catalog:register("initial", { name = "Iron Sword", rarity = "common" })

		local imageVNode = ItemPreview.vnode(theme, { assets = catalog }, { model = "pictured", size = 100 })
		T.eq(imageVNode.class, "ImageLabel")
		T.eq(imageVNode.props.Image, "rbxassetid://777")

		local scamVNode = ItemPreview.vnode(theme, { assets = catalog }, { model = "scam", size = 100 })
		T.eq(scamVNode.class, "Frame")
		local scamLabel = scamVNode.children[3]
		T.eq(scamLabel.class, "TextLabel")
		T.eq(scamLabel.props.Text, "S")

		local glyphVNode = ItemPreview.vnode(theme, { assets = catalog }, { model = "glyph", size = 100 })
		T.eq(glyphVNode.class, "Frame")
		T.eq(glyphVNode.children[3].props.Text, "⚔️")
		T.ok(glyphVNode.props.BackgroundColor3 == theme.tone.legendary.fill)

		local initialVNode = ItemPreview.vnode(theme, { assets = catalog }, { model = "initial", size = 100 })
		T.eq(initialVNode.class, "Frame")
		T.eq(initialVNode.children[3].props.Text, "I")
		T.ok(initialVNode.props.BackgroundColor3 == theme.tone.common.fill)

		-- Missing model with direct image/name options also falls back.
		local direct = ItemPreview.vnode(
			theme,
			{},
			{ model = nil, name = "Boots", image = "rbxasset://boots.png" }
		)
		T.eq(direct.class, "ImageLabel")
		T.eq(direct.props.Image, "rbxasset://boots.png")

		local unresolved = ItemPreview.vnode(theme, {}, { model = "Items/DoesNotExist", name = "Mystery" })
		T.eq(unresolved.class, "Frame")
		T.eq(unresolved.children[3].props.Text, "M")
	end)
end
