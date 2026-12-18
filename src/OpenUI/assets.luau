--!strict
-- The game's item catalog. The AI never invents asset ids: it refers to items by id or name and
-- the catalog resolves them to real Roblox instances and whitelisted image urls.

export type ModelSource = any -- Instance (Model/Tool/BasePart) or a path string under ReplicatedStorage

export type Item = {
	id: string,
	name: string,
	image: string?,
	model: ModelSource?,
	icon: string?,
	price: number?,
	currency: string?,
	rarity: string?,
	description: string?,
}

export type RegisterEntry = {
	name: string?,
	image: string?,
	model: ModelSource?,
	icon: string?,
	price: number?,
	currency: string?,
	rarity: string?,
	description: string?,
	id: string?,
}

local Assets = {}

local function global(name: string): any
	local env: any = getfenv()
	return env[name]
end

local function trim(value: string): string
	return (string.gsub(value, "^%s*(.-)%s*$", "%1"))
end

local function normalizeName(value: string): string
	return string.lower(trim(value))
end

-- "Iron Sword" ≈ "iron_sword" ≈ "iron-sword" ≈ "IronSword".
local function slugify(value: string): string
	local slug = string.lower(trim(value))
	slug = string.gsub(slug, "[%s_%-]+", "")
	slug = string.gsub(slug, "[^%w]+", "")
	if slug == "" then
		slug = string.lower(trim(value))
	end
	return slug
end

local ASSET_PREFIXES = {
	{ "^rbxassetid://%d+$", "rbxassetid://" },
	{ "^rbxasset://[^%s]+$", "rbxasset://" },
	{ "^rbxthumb://[^%s]+$", "rbxthumb://" },
}

-- Only Roblox asset urls are accepted; arbitrary http(s) urls and unknown schemes are rejected.
local function isValidImageUrl(value: any): boolean
	if type(value) ~= "string" then
		return false
	end
	for _, rule in ASSET_PREFIXES do
		if string.match(value, rule[1]) and #value > #rule[2] then
			return true
		end
	end
	return false
end

local function stringField(value: any): string?
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function numberField(value: any): number?
	if type(value) == "number" and value == value then
		return value
	end
	return nil
end

local Catalog = {}
Catalog.__index = Catalog

local function removeMapping(map: { [string]: Item }, key: string, item: Item)
	if map[key] == item then
		map[key] = nil
	end
end

function Catalog.register(self: any, id: string, entry: RegisterEntry?): Item
	if type(id) ~= "string" or trim(id) == "" then
		error("asset id must be a non-empty string", 2)
	end
	local raw: any = entry or {}
	local name = stringField(raw.name) or id
	local item: Item = {
		id = id,
		name = name,
		image = stringField(raw.image),
		model = raw.model,
		icon = stringField(raw.icon),
		price = numberField(raw.price),
		currency = stringField(raw.currency),
		rarity = stringField(raw.rarity),
		description = stringField(raw.description),
	}

	local existing = self._byId[id]
	if existing then
		removeMapping(self._byName, normalizeName(existing.name), existing)
		removeMapping(self._bySlug, slugify(existing.name), existing)
		for i, old in self._order do
			if old == existing then
				self._order[i] = item
				break
			end
		end
	else
		table.insert(self._order, item)
	end

	self._byId[id] = item
	self._byName[normalizeName(item.name)] = item
	self._bySlug[slugify(item.name)] = item
	return item
end

-- Match by exact id first, then case-insensitive name, then normalized slug.
function Catalog.resolve(self: any, ref: any): Item?
	if type(ref) ~= "string" or trim(ref) == "" then
		return nil
	end
	local exact = self._byId[ref]
	if exact then
		return exact
	end
	local byName = self._byName[normalizeName(ref)]
	if byName then
		return byName
	end
	return self._bySlug[slugify(ref)]
end

-- An image url for a catalog item or an already-valid Roblox asset url. Never http(s).
function Catalog.resolveImage(self: any, ref: any): string?
	if type(ref) ~= "string" then
		return nil
	end
	local item = self:resolve(ref)
	if item then
		if isValidImageUrl(item.image) then
			return item.image
		end
		return nil
	end
	if isValidImageUrl(ref) then
		return ref
	end
	return nil
end

-- Compact list for the model's system message: id, name, price, rarity.
function Catalog.toPrompt(self: any): string
	local lines: { string } = {}
	for _, item in self._order do
		local parts: { string } = { item.id, item.name }
		if item.price ~= nil then
			local price = tostring(item.price)
			if item.currency then
				price ..= " " .. item.currency
			end
			table.insert(parts, price)
		elseif item.currency then
			table.insert(parts, item.currency)
		end
		if item.rarity then
			table.insert(parts, item.rarity)
		end
		table.insert(lines, "- " .. table.concat(parts, " | "))
	end
	if #lines == 0 then
		return ""
	end
	return "Items (refer to items by id or name):\n" .. table.concat(lines, "\n")
end

local function resolvePath(path: string, root: any?): any?
	if trim(path) == "" then
		return nil
	end
	local container = root
	if container == nil then
		local ok, service = pcall(function()
			return (global("game") :: any):GetService("ReplicatedStorage")
		end)
		if not ok or service == nil then
			return nil
		end
		container = service
	end
	local current = container
	for segment in string.gmatch(path, "[^/]+") do
		if segment == "." or segment == ".." then
			return nil
		end
		local ok, child = pcall(function()
			return current:FindFirstChild(segment)
		end)
		if not ok or child == nil then
			return nil
		end
		current = child
	end
	if current == container then
		return nil
	end
	return current
end

-- Resolve an entry/ref to its model Instance, lazily walking ReplicatedStorage for path strings.
function Catalog.resolveModel(self: any, ref: any, root: any?): any?
	local source = ref
	if type(ref) == "table" and ref.Clone == nil then
		source = ref.model
	elseif type(ref) == "string" then
		local item = self:resolve(ref)
		if item then
			source = item.model
		end
	end
	if type(source) == "string" then
		return resolvePath(source, root or self._root)
	end
	return source
end

function Assets.new(entries: any?, root: any?)
	local listed = entries or {}
	local catalog = setmetatable({
		_byId = {} :: { [string]: Item },
		_byName = {} :: { [string]: Item },
		_bySlug = {} :: { [string]: Item },
		_order = {} :: { Item },
		_root = root,
	}, Catalog)

	-- Accept an array of { id, ... } entries or a map of id → entry.
	if #listed > 0 then
		for _, entry in listed do
			if type(entry) == "table" and type(entry.id) == "string" then
				catalog:register(entry.id, entry)
			end
		end
	else
		local ids: { string } = {}
		for id in listed do
			if type(id) == "string" then
				table.insert(ids, id)
			end
		end
		table.sort(ids)
		for _, id in ids do
			catalog:register(id, listed[id])
		end
	end
	return catalog
end

function Assets.isValidImageUrl(value: any): boolean
	return isValidImageUrl(value)
end

function Assets.resolveModelPath(path: any, root: any?): any?
	if type(path) ~= "string" then
		return nil
	end
	return resolvePath(path, root)
end

-- Build a catalog from a Folder of Models/Tools using their Attributes:
-- DisplayName, Price, Currency, Rarity, Image, Icon, Description.
function Assets.fromFolder(folder: any)
	local catalog = Assets.new()
	if folder == nil then
		return catalog
	end

	local function readString(child: any, attribute: string): string?
		local ok, value = pcall(function()
			return child:GetAttribute(attribute)
		end)
		if ok then
			return stringField(value)
		end
		return nil
	end

	local function readNumber(child: any, attribute: string): number?
		local ok, value = pcall(function()
			return child:GetAttribute(attribute)
		end)
		if ok then
			return numberField(value)
		end
		return nil
	end

	local function isA(child: any, className: string): boolean
		local ok, result = pcall(function()
			return child:IsA(className)
		end)
		return ok and result == true
	end

	local function walk(container: any)
		local okChildren, children = pcall(function()
			return container:GetChildren()
		end)
		if not okChildren or type(children) ~= "table" then
			return
		end
		for _, child in children do
			if isA(child, "Folder") then
				walk(child)
			elseif isA(child, "Model") or isA(child, "Tool") or isA(child, "BasePart") then
				local id = child.Name
				if type(id) == "string" and id ~= "" then
					catalog:register(
						id,
						{
							name = readString(child, "DisplayName") or id,
							image = readString(child, "Image"),
							model = child,
							icon = readString(child, "Icon"),
							price = readNumber(child, "Price"),
							currency = readString(child, "Currency"),
							rarity = readString(child, "Rarity"),
							description = readString(child, "Description"),
						} :: any
					)
				end
			end
		end
	end

	walk(folder)
	return catalog
end

return Assets
