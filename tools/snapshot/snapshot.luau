--!strict
-- Render an OpenUI Lang program through the real Session + Reconciler under Lune.
--
--   lune run tools/snapshot/snapshot -- <file.oui> [--library real|<module path>]
--     [--host panel|full] [--device desktop|phone|tablet] [--theme fantasy|scifi|cartoon|clean]
--     [--viewport 1280x720] [--frames N] --out <dir>
--
-- Loads tests/mock/roblox.luau, installs its environment as the module globals so the
-- components, themes and renderer resolve Instance/Enum/Color3/game to the mock, drives
-- Session.new with a synchronous host, runs Mock.layout on the ScreenGui, and writes
-- preview snapshots (<out>/final.json, plus frame-001.json ... when --frames is set).

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

-- The mock environment must be installed before requiring any module that reads Roblox
-- globals at load time (themes use Color3/Font/TweenInfo, components use Enum/UDim2/game).
local R = require("../../tests/mock/roblox")
local globalEnv = getfenv(0)
for key, value in R do
	rawset(globalEnv, key, value)
end

local Session = require("../../src/OpenUI/render/session")
local Themes = require("../../src/OpenUI/themes")

-- ---------------------------------------------------------------------------
-- CLI
-- ---------------------------------------------------------------------------

local function parseViewport(text: string): (number, number)
	local w, h = string.match(text, "^(%d+)[xX](%d+)$")
	if w == nil or h == nil then
		error("--viewport must look like 1280x720, got: " .. tostring(text), 0)
	end
	return tonumber(w) :: number, tonumber(h) :: number
end

local DEVICES: { [string]: { number } } = {
	desktop = { 1280, 720 },
	phone = { 390, 844 },
	tablet = { 1024, 768 },
}

local function parseArgs(args: { string }): any
	local opts: any = {
		theme = "clean",
		library = "real",
		host = "panel",
		device = "desktop",
		viewport = nil,
		frames = nil,
	}
	local i = 1
	if args[i] == "--" then
		i += 1
	end
	local function takeValue(flag: string): string
		local value = args[i + 1]
		if value == nil then
			error("missing value for " .. flag, 0)
		end
		i += 2
		return value
	end
	while i <= #args do
		local a = args[i]
		if a == "--library" then
			opts.library = takeValue(a)
		elseif string.sub(a, 1, 10) == "--library=" then
			opts.library = string.sub(a, 11)
			i += 1
		elseif a == "--host" then
			opts.host = takeValue(a)
		elseif string.sub(a, 1, 7) == "--host=" then
			opts.host = string.sub(a, 8)
			i += 1
		elseif a == "--device" then
			opts.device = takeValue(a)
		elseif string.sub(a, 1, 9) == "--device=" then
			opts.device = string.sub(a, 10)
			i += 1
		elseif a == "--theme" then
			opts.theme = takeValue(a)
		elseif string.sub(a, 1, 8) == "--theme=" then
			opts.theme = string.sub(a, 9)
			i += 1
		elseif a == "--viewport" then
			opts.viewport = { parseViewport(takeValue(a)) }
		elseif string.sub(a, 1, 11) == "--viewport=" then
			opts.viewport = { parseViewport(string.sub(a, 12)) }
			i += 1
		elseif a == "--frames" then
			opts.frames = tonumber(takeValue(a))
		elseif string.sub(a, 1, 9) == "--frames=" then
			opts.frames = tonumber(string.sub(a, 10))
			i += 1
		elseif a == "--out" then
			opts.out = takeValue(a)
		elseif string.sub(a, 1, 6) == "--out=" then
			opts.out = string.sub(a, 7)
			i += 1
		elseif a == "-h" or a == "--help" then
			opts.help = true
			i += 1
		elseif string.sub(a, 1, 1) == "-" then
			error("unknown option " .. a, 0)
		else
			if opts.input ~= nil then
				error("unexpected argument " .. a, 0)
			end
			opts.input = a
			i += 1
		end
	end
	if opts.help then
		return opts
	end
	if opts.input == nil then
		error("missing <file.oui>", 0)
	end
	if opts.out == nil then
		error("missing --out <dir>", 0)
	end
	if opts.host ~= "panel" and opts.host ~= "full" then
		error("--host must be panel or full, got: " .. tostring(opts.host), 0)
	end
	local preset = DEVICES[opts.device]
	if preset == nil then
		error("--device must be desktop, phone or tablet, got: " .. tostring(opts.device), 0)
	end
	if opts.viewport == nil then
		opts.viewport = { preset[1], preset[2] }
	end
	if opts.frames ~= nil and (opts.frames < 1 or opts.frames % 1 ~= 0) then
		error("--frames must be a positive integer", 0)
	end
	return opts
end

-- ---------------------------------------------------------------------------
-- Paths
-- ---------------------------------------------------------------------------

local function splitPath(path: string): { string }
	local parts: { string } = {}
	for part in string.gmatch(path, "[^/]+") do
		table.insert(parts, part)
	end
	return parts
end

local function normalizePath(path: string): string
	local absolute = string.sub(path, 1, 1) == "/"
	local parts: { string } = {}
	for _, part in ipairs(splitPath(string.gsub(path, "\\", "/"))) do
		if part == "." then
			-- skip
		elseif part == ".." then
			if #parts > 0 and parts[#parts] ~= ".." then
				table.remove(parts)
			elseif not absolute then
				table.insert(parts, part)
			end
		else
			table.insert(parts, part)
		end
	end
	return (if absolute then "/" else "") .. table.concat(parts, "/")
end

local cwd = string.gsub(process.cwd, "/+$", "")
local scriptDir = normalizePath(cwd .. "/tools/snapshot")

local function resolveRequirePath(pathArg: string): string
	local target = if string.sub(pathArg, 1, 1) == "/"
		then normalizePath(pathArg)
		else normalizePath(cwd .. "/" .. pathArg)
	target = string.gsub(target, "%.luau$", "")
	local fromParts = splitPath(scriptDir)
	local toParts = splitPath(target)
	local common = 0
	for i = 1, math.min(#fromParts, #toParts) do
		if fromParts[i] == toParts[i] then
			common += 1
		else
			break
		end
	end
	local relParts: { string } = {}
	for _ = common + 1, #fromParts do
		table.insert(relParts, "..")
	end
	for i = common + 1, #toParts do
		table.insert(relParts, toParts[i])
	end
	local rel = table.concat(relParts, "/")
	if string.sub(rel, 1, 1) ~= "." then
		rel = "./" .. rel
	end
	return rel
end

local function ensureDir(path: string)
	local normalized = normalizePath(path)
	local absolute = string.sub(normalized, 1, 1) == "/"
	local current = if absolute then "/" else ""
	for _, part in ipairs(splitPath(normalized)) do
		if current == "" then
			current = part
		elseif current == "/" then
			current = "/" .. part
		else
			current = current .. "/" .. part
		end
		if not fs.isDir(current) then
			fs.writeDir(current)
		end
	end
end

-- ---------------------------------------------------------------------------
-- Roblox snapshot serialization (preview JSON format)
-- ---------------------------------------------------------------------------

local function round(n: number): number
	return math.floor(n + 0.5)
end

local WEIGHT_BY_NAME: { [string]: number } = {
	Thin = 100,
	ExtraLight = 200,
	Light = 300,
	Regular = 400,
	Medium = 500,
	SemiBold = 600,
	Bold = 700,
	ExtraBold = 800,
	Heavy = 900,
}

local function encodeValue(value: any): any
	local valueType = typeof(value)
	if valueType == "boolean" or valueType == "number" or valueType == "string" then
		return value
	elseif valueType == "Color3" then
		return { round(value.R * 255), round(value.G * 255), round(value.B * 255) }
	elseif valueType == "UDim" then
		return { value.Scale, value.Offset }
	elseif valueType == "UDim2" then
		local x, y = value.X, value.Y
		return { x.Scale, x.Offset, y.Scale, y.Offset }
	elseif valueType == "Vector2" then
		return { value.X, value.Y }
	elseif valueType == "Vector3" then
		return { value.X, value.Y, value.Z }
	elseif valueType == "EnumItem" then
		return value.Name
	elseif valueType == "ColorSequence" then
		local out: { any } = {}
		for _, kp in ipairs(value.Keypoints) do
			local c = kp.Value
			table.insert(out, { kp.Time, { round(c.R * 255), round(c.G * 255), round(c.B * 255) } })
		end
		return out
	elseif valueType == "NumberSequence" then
		local out: { any } = {}
		for _, kp in ipairs(value.Keypoints) do
			table.insert(out, { kp.Time, kp.Value })
		end
		return out
	elseif valueType == "Font" then
		local weight = value.Weight
		local weightNum = 400
		if typeof(weight) == "EnumItem" then
			weightNum = WEIGHT_BY_NAME[weight.Name] or 400
		elseif type(weight) == "number" then
			weightNum = weight
		end
		local style = value.Style
		local styleName = if typeof(style) == "EnumItem"
			then style.Name
			elseif style ~= nil then tostring(style)
			else "Normal"
		return {
			Family = tostring(value.Family),
			Weight = weightNum,
			Style = styleName,
		}
	end
	return nil
end

-- Properties the preview renderer reads, plus a few useful geometry/decorator values.
local SNAPSHOT_PROPS = {
	"Visible",
	"ZIndex",
	"LayoutOrder",
	"Rotation",
	"Active",
	"ClipsDescendants",
	"BackgroundColor3",
	"BackgroundTransparency",
	"BorderSizePixel",
	"BorderColor3",
	"GroupTransparency",
	"Text",
	"RichText",
	"TextColor3",
	"TextSize",
	"TextTransparency",
	"TextXAlignment",
	"TextYAlignment",
	"TextWrapped",
	"TextStrokeTransparency",
	"TextStrokeColor3",
	"PlaceholderText",
	"FontFace",
	"LineHeight",
	"Image",
	"ImageColor3",
	"ImageTransparency",
	"ScaleType",
	"ScrollingDirection",
	"ScrollBarThickness",
	"ScrollBarImageColor3",
	"ScrollBarImageTransparency",
	-- Decorators
	"CornerRadius",
	"Color",
	"Thickness",
	"Transparency",
	"ApplyStrokeMode",
	"LineJoinMode",
	"Offset",
	"Enabled",
	"Padding",
	"FillDirection",
	"HorizontalAlignment",
	"VerticalAlignment",
	"SortOrder",
	"Wraps",
	"CellSize",
	"CellPadding",
	"StartCorner",
	"FillDirectionMaxCells",
	"PaddingLeft",
	"PaddingRight",
	"PaddingTop",
	"PaddingBottom",
	"Scale",
	"AspectRatio",
	"AspectType",
	"DominantAxis",
	"MinSize",
	"MaxSize",
	"MinTextSize",
	"MaxTextSize",
	"FlexMode",
	"GrowRatio",
	"ShrinkRatio",
	-- Raw geometry (diagnostics; the preview positions with AbsolutePosition/Size)
	"Size",
	"Position",
	"AnchorPoint",
	"AutomaticSize",
}

local function isDecorator(inst: any): boolean
	local class = inst.ClassName
	if class == "ScreenGui" or class == "LayerCollector" then
		return false
	end
	local okGui, isGui = pcall(function()
		return inst:IsA("GuiObject")
	end)
	if okGui and isGui then
		return false
	end
	local okLayer, isLayer = pcall(function()
		return inst:IsA("LayerCollector")
	end)
	if okLayer and isLayer then
		return false
	end
	if string.match(class, "^UI[A-Z]") ~= nil and string.match(class, "^UIImage") == nil then
		return true
	end
	return false
end

local function multiplyGradientStops(stops: any, tint: { number }): any
	if type(stops) ~= "table" or tint == nil then
		return stops
	end
	local out: { any } = {}
	for _, stop in ipairs(stops) do
		if type(stop) == "table" and type(stop[2]) == "table" then
			local c = stop[2]
			table.insert(out, {
				stop[1],
				{
					round((tonumber(c[1]) or 0) * tint[1] / 255),
					round((tonumber(c[2]) or 0) * tint[2] / 255),
					round((tonumber(c[3]) or 0) * tint[3] / 255),
				},
			})
		else
			table.insert(out, stop)
		end
	end
	return out
end

local function gradientTintFor(nodeProps: any): { number }?
	-- Roblox UIGradient multiplies the parent's rendered color. The preview renderer draws
	-- UIGradient stops as absolute CSS colors, so bake the parent color into the stops here.
	local bg = nodeProps.BackgroundColor3
	local bgTransparency = tonumber(nodeProps.BackgroundTransparency) or 0
	if type(bg) == "table" and bgTransparency < 0.999 then
		return bg
	end
	local text = nodeProps.TextColor3
	if type(text) == "table" and nodeProps.Text ~= nil then
		return text
	end
	return nil
end

local function serializeNode(inst: any): any
	local okVisible, visible = pcall(function()
		return inst.Visible
	end)
	if okVisible and visible == false then
		return nil
	end

	local props: { [string]: any } = {}
	for _, propName in ipairs(SNAPSHOT_PROPS) do
		local ok, value = pcall(function()
			return inst[propName]
		end)
		if ok and value ~= nil then
			local encoded = encodeValue(value)
			if encoded ~= nil then
				props[propName] = encoded
			end
		end
	end

	local node: any = {
		ClassName = inst.ClassName,
		Name = tostring(inst.Name),
		props = props,
		children = {},
	}

	local okPos, pos = pcall(function()
		return inst.AbsolutePosition
	end)
	if okPos and pos ~= nil and typeof(pos) == "Vector2" then
		node.AbsolutePosition = { pos.X, pos.Y }
		local okSize, size = pcall(function()
			return inst.AbsoluteSize
		end)
		if okSize and size ~= nil and typeof(size) == "Vector2" then
			node.AbsoluteSize = { size.X, size.Y }
		end
	end

	local tint = gradientTintFor(props)
	local okChildren, children = pcall(function()
		return inst:GetChildren()
	end)
	if okChildren and type(children) == "table" then
		for _, child in ipairs(children) do
			local include = isDecorator(child)
			if not include then
				local okGui, isGui = pcall(function()
					return child:IsA("GuiObject")
				end)
				include = okGui and isGui == true
			end
			if include then
				local serialized = serializeNode(child)
				if serialized ~= nil then
					if serialized.ClassName == "UIGradient" and tint ~= nil then
						serialized.props.Color = multiplyGradientStops(serialized.props.Color, tint)
					end
					table.insert(node.children, serialized)
				end
			end
		end
	end
	return node
end

local function takeSnapshot(screenGui: any, viewport: { number }, outPath: string)
	R.Mock.layout(screenGui, R.Vector2.new(viewport[1], viewport[2]))
	local rootNode = serializeNode(screenGui)
	if rootNode == nil then
		error("screen GUI serialized to nil", 0)
	end
	local snapshot = {
		viewport = { viewport[1], viewport[2] },
		root = rootNode,
	}
	fs.writeFile(outPath, serde.encode("json", snapshot) .. "\n")
end

-- ---------------------------------------------------------------------------
-- Component library loading
-- ---------------------------------------------------------------------------

local EXCLUDED_COMPONENT_MODULES: { [string]: boolean } = {
	primitives = true,
	icon = true,
	["icons-data"] = true,
	markdown = true,
	["chart-geometry"] = true,
	["item-preview"] = true,
	init = true,
}

local function isValidLibrary(library: any): boolean
	return type(library) == "table" and library.components ~= nil and type(library.toJSONSchema) == "function"
end

local function buildLibraryFromModules(): any
	local Library = require("../../src/OpenUI/lang/library")
	local componentsDir = normalizePath(cwd .. "/src/OpenUI/components")
	local moduleNames: { string } = {}
	for _, fileName in ipairs(fs.readDir(componentsDir)) do
		if string.sub(fileName, -5) == ".luau" then
			local base = string.sub(fileName, 1, -6)
			if not EXCLUDED_COMPONENT_MODULES[base] then
				table.insert(moduleNames, base)
			end
		end
	end
	table.sort(moduleNames)
	local defs: { any } = {}
	for _, base in ipairs(moduleNames) do
		local modPath = resolveRequirePath("src/OpenUI/components/" .. base)
		local okMod, mod = pcall(require, modPath)
		if not okMod then
			error("failed to load component module " .. base .. ": " .. tostring(mod), 0)
		end
		if type(mod) ~= "table" or type(mod.component) ~= "function" then
			error(
				"component module " .. base .. " does not return { name, description, props, component }",
				0
			)
		end
		table.insert(
			defs,
			Library.defineComponent({
				name = mod.name,
				description = mod.description,
				props = Library.props(mod.props),
				component = mod.component,
			})
		)
	end
	local library = Library.createLibrary({
		components = defs,
		root = "Panel",
	})
	print(
		string.format(
			"[snapshot] note: components/init unavailable; built library from %d modules without actions",
			#defs
		)
	)
	return library
end

local function loadRealLibrary(): any
	local okComponents, Components = pcall(require, resolveRequirePath("src/OpenUI/components"))
	if not okComponents or type(Components) ~= "table" then
		print("[snapshot] note: components/init failed to load (" .. tostring(Components) .. ")")
		return buildLibraryFromModules()
	end
	if type(Components.create) == "function" then
		local actions: any = nil
		local actionsPath = normalizePath(cwd .. "/library/games/blacksmith.actions.json")
		if fs.isFile(actionsPath) then
			local okDecode, decoded = pcall(serde.decode, "json", fs.readFile(actionsPath))
			if okDecode and type(decoded) == "table" then
				actions = decoded
			else
				print("[snapshot] warning: could not parse blacksmith actions: " .. tostring(decoded))
			end
		end
		local okCreate, library = pcall(Components.create, { actions = actions })
		if okCreate and isValidLibrary(library) then
			return library
		end
		print(
			"[snapshot] warning: Components.create failed ("
				.. tostring(library)
				.. "); trying Components.library"
		)
	end
	if isValidLibrary(Components.library) then
		print("[snapshot] note: using Components.library without game actions")
		return Components.library
	end
	print("[snapshot] note: components/init does not expose a usable library")
	return buildLibraryFromModules()
end

-- ---------------------------------------------------------------------------
-- Text width metrics hook (browser-measured per-font advance ratios)
-- ---------------------------------------------------------------------------

local function installFontMetricsHook()
	local metricsPath = scriptDir .. "/font-metrics.json"
	if not fs.isFile(metricsPath) then
		print("[snapshot] note: tools/snapshot/font-metrics.json missing; using default text width formula")
		return
	end
	local okDecode, decoded = pcall(serde.decode, "json", fs.readFile(metricsPath))
	if not okDecode or type(decoded) ~= "table" or type(decoded.fonts) ~= "table" then
		print("[snapshot] warning: could not parse font-metrics.json; using default text width formula")
		return
	end
	if type(R.Mock.setTextWidthHook) ~= "function" then
		print("[snapshot] note: mock has no text width hook; using default formula")
		return
	end
	local fonts: any = decoded.fonts

	local function weightNumber(weight: any): number
		if type(weight) == "number" then
			return weight
		end
		if typeof(weight) == "EnumItem" then
			return WEIGHT_BY_NAME[weight.Name] or 400
		end
		return 400
	end

	local function fontKey(font: any): string?
		if font == nil then
			return nil
		end
		local okFamily, family = pcall(function()
			return font.Family
		end)
		if not okFamily or type(family) ~= "string" then
			return nil
		end
		local base = string.match(family, "([^/\\]+)$") or family
		base = string.gsub(base, "%.json$", "")
		local okWeight, weight = pcall(function()
			return font.Weight
		end)
		return string.lower(base) .. "|" .. tostring(weightNumber(if okWeight then weight else nil))
	end

	local fallback = fonts["_fallback"]
		or {
			upper = 0.57,
			lower = 0.48,
			digits = 0.5,
			space = 0.2,
			other = 0.44,
			emoji = 1.1,
		}
	local resolved: { [string]: any } = {}
	local function metricsFor(font: any): any
		local key = fontKey(font)
		if key ~= nil then
			local cached = resolved[key]
			if cached ~= nil then
				return cached
			end
			local entry = fonts[key] or fallback
			resolved[key] = entry
			return entry
		end
		return fallback
	end

	local function measureLine(text: string, size: number, font: any): number
		local metrics = metricsFor(font)
		local total = 0
		local i = 1
		local n = #text
		while i <= n do
			local b = string.byte(text, i) :: number
			local len = 1
			if b >= 240 then
				len = 4
			elseif b >= 224 then
				len = 3
			elseif b >= 192 then
				len = 2
			end
			local ratio: number
			if len == 1 then
				if b >= 65 and b <= 90 then
					ratio = tonumber(metrics.upper) or 0.57
				elseif b >= 97 and b <= 122 then
					ratio = tonumber(metrics.lower) or 0.48
				elseif b >= 48 and b <= 57 then
					ratio = tonumber(metrics.digits) or 0.5
				elseif b == 32 then
					ratio = tonumber(metrics.space) or 0.2
				else
					ratio = tonumber(metrics.other) or 0.44
				end
			else
				ratio = tonumber(metrics.emoji) or tonumber(metrics.other) or 1.1
			end
			total += size * ratio
			i += len
		end
		return total
	end

	R.Mock.setTextWidthHook(measureLine)
end

-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------

local USAGE = [[
Usage: lune run tools/snapshot/snapshot -- <file.oui> [--library real|<module path>]
  [--host panel|full] [--device desktop|phone|tablet] [--theme fantasy|scifi|cartoon|clean]
  [--viewport 1280x720] [--frames N] --out <dir>
]]

local function main()
	local opts = parseArgs(process.args)
	if opts.help then
		print(USAGE)
		return
	end

	local theme = (Themes :: any)[opts.theme]
	if theme == nil then
		error("unknown theme '" .. tostring(opts.theme) .. "' (expected fantasy, scifi, cartoon or clean)", 0)
	end

	local program = fs.readFile(opts.input)
	local library: any
	if opts.library == "real" then
		library = loadRealLibrary()
	else
		local requirePath = resolveRequirePath(opts.library)
		local okLib, loaded = pcall(require, requirePath)
		if not okLib then
			error(
				"failed to load library "
					.. tostring(opts.library)
					.. " ("
					.. requirePath
					.. "): "
					.. tostring(loaded),
				0
			)
		end
		if not isValidLibrary(loaded) then
			error(
				"library module " .. tostring(opts.library) .. " must return a Library.createLibrary result",
				0
			)
		end
		library = loaded
	end

	installFontMetricsHook()
	if type(R.Mock.setLayoutOptions) == "function" then
		R.Mock.setLayoutOptions({ flexItems = true, cacheSizes = true })
	end

	local vw, vh = opts.viewport[1], opts.viewport[2]
	local touch = opts.device == "phone"
	local outDir = normalizePath(opts.out)
	ensureDir(outDir)

	local function attachScreenGui(screenGui: any)
		local okPlayerGui, playerGui = pcall(function()
			return R.Players.LocalPlayer:FindFirstChild("PlayerGui")
		end)
		if okPlayerGui and playerGui ~= nil then
			screenGui.Parent = playerGui
		end
	end

	local panelHost: any = nil
	local snapshotRoot: any
	local sessionParent: any
	if opts.host == "panel" then
		local PanelHost = require("../../src/OpenUI/render/panel-host")
		-- PanelHost reads its viewport from camera.ViewportSize; a plain camera handle is
		-- enough for layout (no engine camera instance needed under Lune).
		local camera = { ViewportSize = R.Vector2.new(vw, vh) }
		-- Plain service stubs keep PanelHost/Navigation off engine-only properties that
		-- Lune's mock proxies cannot read (e.g. UserInputService.PreferredInput).
		local userInputService: any = {
			PreferredInput = nil,
			GamepadEnabled = false,
			TouchEnabled = touch,
			MouseEnabled = not touch,
			KeyboardEnabled = true,
			GetPropertyChangedSignal = function(_self: any, _prop: string): any
				return nil
			end,
			LastInputTypeChanged = {
				Connect = function(_self: any, _fn: any): any
					return {
						Connected = true,
						Disconnect = function() end,
					}
				end,
			},
		}
		local guiService: any = {
			SelectedObject = nil,
			ReducedMotionEnabled = false,
			GetGuiInset = function(_self: any): any
				return R.Vector2.new(0, 0), R.Vector2.new(0, 0)
			end,
		}
		local services: any = {
			Instance = R.Instance,
			Enum = R.Enum,
			Color3 = R.Color3,
			UDim = R.UDim,
			UDim2 = R.UDim2,
			Vector2 = R.Vector2,
			TweenInfo = R.TweenInfo,
			TweenService = R.TweenService,
			Players = R.Players,
			GuiService = guiService,
			UserInputService = userInputService,
			ContextActionService = {},
			Workspace = R.Workspace,
			Camera = camera,
			task = R.task,
		}
		panelHost = PanelHost.new({
			host = services,
			theme = theme,
			platform = if touch then { touch = true } else { mouse = true },
		})
		snapshotRoot = panelHost.screenGui
		sessionParent = panelHost:open("snapshot")
	else
		local screenGui = R.Instance.new("ScreenGui")
		screenGui.Name = "OpenUI"
		attachScreenGui(screenGui)
		snapshotRoot = screenGui
		sessionParent = screenGui
	end

	local deferredQueue: { () -> () } = {}
	local flushingDeferred = false
	local function flushDeferred()
		if flushingDeferred then
			return
		end
		flushingDeferred = true
		local iterations = 0
		while #deferredQueue > 0 and iterations < 10000 do
			iterations += 1
			local batch = deferredQueue
			deferredQueue = {}
			for _, fn in ipairs(batch) do
				fn()
			end
		end
		flushingDeferred = false
	end

	local streamErrors: { string } = {}
	local finalErrors: { string } = {}
	local session = Session.new({
		parent = sessionParent,
		library = library,
		theme = theme,
		platform = {
			viewport = R.Vector2.new(vw, vh),
			touch = touch,
			gamepad = false,
		},
		callbacks = {
			onError = function(errors: any)
				if type(errors) == "table" then
					for _, err in ipairs(errors) do
						local message = if type(err) == "table" and err.message ~= nil
							then tostring(err.message)
							else tostring(err)
						table.insert(streamErrors, message)
						table.insert(finalErrors, message)
					end
				else
					table.insert(streamErrors, tostring(errors))
					table.insert(finalErrors, tostring(errors))
				end
			end,
		},
		host = {
			Instance = R.Instance,
			TweenService = R.TweenService,
			-- Queue deferred renders and flush after each chunk (like the engine's
			-- next-frame defer: never re-enter render from inside render).
			defer = function(fn: () -> ())
				table.insert(deferredQueue, fn)
			end,
		},
	})
	if panelHost ~= nil then
		panelHost:track("snapshot", function()
			session:destroy()
		end)
	end

	local function fileFor(name: string): string
		return outDir .. "/" .. name
	end

	local frameCount = opts.frames
	if frameCount ~= nil then
		if panelHost ~= nil then
			panelHost:setStreaming("snapshot", true)
		end
		local length = #program
		for i = 1, frameCount do
			local startIndex = math.floor((i - 1) * length / frameCount) + 1
			local endIndex = math.floor(i * length / frameCount)
			local chunk = string.sub(program, startIndex, endIndex)
			session:append(chunk)
			flushDeferred()
			-- Flush any task.defer microtasks queued by the runtime.
			R.task.wait(0)
			flushDeferred()
			local name = string.format("frame-%03d.json", i)
			takeSnapshot(snapshotRoot, opts.viewport, fileFor(name))
		end
	else
		session:append(program)
		flushDeferred()
		R.task.wait(0)
		flushDeferred()
	end

	if panelHost ~= nil then
		panelHost:setStreaming("snapshot", false)
	end
	finalErrors = {}
	session:finish()
	flushDeferred()
	R.task.wait(0)
	flushDeferred()
	takeSnapshot(snapshotRoot, opts.viewport, fileFor("final.json"))

	if #streamErrors > 0 then
		print(
			string.format(
				"[snapshot] %d stream error(s) reported; final render errors are expected to clear",
				#streamErrors
			)
		)
	end
	if #finalErrors > 0 then
		print(string.format("[snapshot] %d final render error(s):", #finalErrors))
		for _, message in ipairs(finalErrors) do
			print("[snapshot] error: " .. message)
		end
	end
	print(
		string.format(
			"[snapshot] wrote %s/final.json%s",
			outDir,
			if frameCount then string.format(" and %d frame(s)", frameCount) else ""
		)
	)
	session:destroy()
	if panelHost ~= nil then
		panelHost:destroy()
	end
end

main()
