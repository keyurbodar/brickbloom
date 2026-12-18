--!strict
-- Render an OpenUI Lang program through the real Session + Reconciler under Lune.
--
--   lune run tools/snapshot/snapshot -- <file.oui> --library <module path>
--     [--theme fantasy|scifi|cartoon|clean] [--viewport 1280x720] [--frames N] --out <dir>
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

local function parseArgs(args: { string }): any
	local opts: any = {
		theme = "clean",
		viewport = { 1280, 720 },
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
	if opts.library == nil then
		error("missing --library <module path>", 0)
	end
	if opts.out == nil then
		error("missing --out <dir>", 0)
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
-- Main
-- ---------------------------------------------------------------------------

local USAGE = [[
Usage: lune run tools/snapshot/snapshot -- <file.oui> --library <module path>
  [--theme fantasy|scifi|cartoon|clean] [--viewport 1280x720] [--frames N] --out <dir>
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
	local requirePath = resolveRequirePath(opts.library)
	local okLib, library = pcall(require, requirePath)
	if not okLib then
		error("failed to load library " .. tostring(opts.library) .. " (" .. requirePath .. "): " .. tostring(library), 0)
	end
	if type(library) ~= "table" or library.components == nil or type(library.toJSONSchema) ~= "function" then
		error(
			"library module " .. tostring(opts.library) .. " must return a Library.createLibrary result",
			0
		)
	end

	local vw, vh = opts.viewport[1], opts.viewport[2]
	local outDir = normalizePath(opts.out)
	ensureDir(outDir)

	local screenGui = R.Instance.new("ScreenGui")
	screenGui.Name = "OpenUI"
	local okPlayerGui, playerGui = pcall(function()
		return R.Players.LocalPlayer:FindFirstChild("PlayerGui")
	end)
	if okPlayerGui and playerGui ~= nil then
		screenGui.Parent = playerGui
	end

	local streamErrors: { string } = {}
	local session = Session.new({
		parent = screenGui,
		library = library,
		theme = theme,
		platform = {
			viewport = R.Vector2.new(vw, vh),
			touch = false,
			gamepad = false,
		},
		callbacks = {
			onError = function(errors: any)
				if type(errors) == "table" then
					for _, err in ipairs(errors) do
						local message = if type(err) == "table" and err.message ~= nil then tostring(err.message) else tostring(err)
						table.insert(streamErrors, message)
					end
				end
			end,
		},
		host = {
			Instance = R.Instance,
			TweenService = R.TweenService,
			-- Invalidate/render synchronously so each chunk produces its own frame.
			defer = function(fn: () -> ())
				fn()
			end,
		},
	})

	local function fileFor(name: string): string
		return outDir .. "/" .. name
	end

	local frameCount = opts.frames
	if frameCount ~= nil then
		local length = #program
		for i = 1, frameCount do
			local startIndex = math.floor((i - 1) * length / frameCount) + 1
			local endIndex = math.floor(i * length / frameCount)
			local chunk = string.sub(program, startIndex, endIndex)
			session:append(chunk)
			-- Flush any task.defer microtasks queued by the runtime.
			R.task.wait(0)
			local name = string.format("frame-%03d.json", i)
			takeSnapshot(screenGui, opts.viewport, fileFor(name))
		end
	else
		session:append(program)
		R.task.wait(0)
	end

	session:finish()
	R.task.wait(0)
	takeSnapshot(screenGui, opts.viewport, fileFor("final.json"))

	if #streamErrors > 0 then
		print(string.format("[snapshot] %d stream error(s) reported; final render errors are expected to clear", #streamErrors))
	end
	print(string.format("[snapshot] wrote %s/final.json%s", outDir, if frameCount then string.format(" and %d frame(s)", frameCount) else ""))
	session:destroy()
end

main()
