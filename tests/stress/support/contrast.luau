--!nonstrict
-- Shared rendering + WCAG contrast measurement helpers for tests/stress/contrast.spec.luau.
-- Renders real component vnode trees into mock Roblox Instances and measures text on the
-- resulting surfaces (not on the theme token table).

local R = require("../../../tests/mock/roblox")

-- Install Roblox globals required by themes/components. The mock exposes the same
-- datatype constructors plus a proxied Instance/game environment.
local globalEnv = getfenv(0)
local GLOBAL_NAMES = {
	"Instance",
	"Color3",
	"Font",
	"Enum",
	"UDim",
	"UDim2",
	"Vector2",
	"Vector3",
	"ColorSequence",
	"ColorSequenceKeypoint",
	"NumberSequence",
	"NumberSequenceKeypoint",
	"Rect",
	"TweenInfo",
	"CFrame",
	"NumberRange",
	"BrickColor",
	"Signal",
	"game",
	"task",
	"wait",
	"spawn",
	"delay",
}
local installedGlobals: { string } = {}
for _, key in ipairs(GLOBAL_NAMES) do
	if rawget(globalEnv, key) == nil and R[key] ~= nil then
		rawset(globalEnv, key, R[key])
		table.insert(installedGlobals, key)
	end
end

local V = require("../../../src/OpenUI/render/vnode")
local Reconciler = require("../../../src/OpenUI/render/reconciler")
local Navigation = require("../../../src/OpenUI/render/navigation")
local Themes = require("../../../src/OpenUI/themes")

local Components = {
	BarChart = require("../../../src/OpenUI/components/BarChart"),
	Button = require("../../../src/OpenUI/components/Button"),
	Buttons = require("../../../src/OpenUI/components/Buttons"),
	Callout = require("../../../src/OpenUI/components/Callout"),
	Card = require("../../../src/OpenUI/components/Card"),
	Choice = require("../../../src/OpenUI/components/Choice"),
	Col = require("../../../src/OpenUI/components/Col"),
	Confirm = require("../../../src/OpenUI/components/Confirm"),
	Countdown = require("../../../src/OpenUI/components/Countdown"),
	Dialogue = require("../../../src/OpenUI/components/Dialogue"),
	Divider = require("../../../src/OpenUI/components/Divider"),
	Form = require("../../../src/OpenUI/components/Form"),
	Grid = require("../../../src/OpenUI/components/Grid"),
	Input = require("../../../src/OpenUI/components/Input"),
	ItemTile = require("../../../src/OpenUI/components/ItemTile"),
	Leaderboard = require("../../../src/OpenUI/components/Leaderboard"),
	LineChart = require("../../../src/OpenUI/components/LineChart"),
	Metric = require("../../../src/OpenUI/components/Metric"),
	Objective = require("../../../src/OpenUI/components/Objective"),
	Panel = require("../../../src/OpenUI/components/Panel"),
	Progress = require("../../../src/OpenUI/components/Progress"),
	Quest = require("../../../src/OpenUI/components/Quest"),
	Reward = require("../../../src/OpenUI/components/Reward"),
	Select = require("../../../src/OpenUI/components/Select"),
	SelectItem = require("../../../src/OpenUI/components/SelectItem"),
	Series = require("../../../src/OpenUI/components/Series"),
	Shop = require("../../../src/OpenUI/components/Shop"),
	Slider = require("../../../src/OpenUI/components/Slider"),
	Stack = require("../../../src/OpenUI/components/Stack"),
	StatBar = require("../../../src/OpenUI/components/StatBar"),
	Stepper = require("../../../src/OpenUI/components/Stepper"),
	Table = require("../../../src/OpenUI/components/Table"),
	Tab = require("../../../src/OpenUI/components/Tab"),
	Tabs = require("../../../src/OpenUI/components/Tabs"),
	Tag = require("../../../src/OpenUI/components/Tag"),
	Text = require("../../../src/OpenUI/components/Text"),
	Title = require("../../../src/OpenUI/components/Title"),
	Toggle = require("../../../src/OpenUI/components/Toggle"),
}

local TONE_NAMES = {
	"neutral",
	"primary",
	"success",
	"warning",
	"danger",
	"info",
	"common",
	"uncommon",
	"rare",
	"epic",
	"legendary",
	"mythic",
	"coins",
	"gems",
}

local COLOR_NAMES = {
	"backdrop",
	"surface",
	"surfaceAlt",
	"surfaceSunken",
	"border",
	"shadow",
	"text",
	"textMuted",
	"textOnAccent",
}

local Contrast = {
	R = R,
	Themes = Themes,
	Components = Components,
}

local function clamp01(value: number): number
	if value < 0 then
		return 0
	elseif value > 1 then
		return 1
	end
	return value
end

local function clone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = clone(item)
	end
	return out
end

local function safeGet(inst: any, prop: string, fallback: any): any
	local ok, value = pcall(function()
		return inst[prop]
	end)
	if ok and value ~= nil then
		return value
	end
	return fallback
end

local function isA(inst: any, className: string): boolean
	local ok, result = pcall(function()
		return inst:IsA(className)
	end)
	if ok then
		return result == true
	end
	return safeGet(inst, "ClassName", nil) == className
end

local function round(value: number): number
	return math.floor(value + 0.5)
end

function Contrast.channel(value: number): number
	value = clamp01(value)
	if value <= 0.04045 then
		return value / 12.92
	end
	return ((value + 0.055) / 1.055) ^ 2.4
end

function Contrast.luminance(color: any): number
	return 0.2126 * Contrast.channel(color.R)
		+ 0.7152 * Contrast.channel(color.G)
		+ 0.0722 * Contrast.channel(color.B)
end

function Contrast.contrast(a: any, b: any): number
	local la = Contrast.luminance(a)
	local lb = Contrast.luminance(b)
	local lighter = math.max(la, lb)
	local darker = math.min(la, lb)
	return (lighter + 0.05) / (darker + 0.05)
end

function Contrast.mix(a: any, b: any, t: number): any
	t = clamp01(t)
	return R.Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

function Contrast.colorKey(color: any): string
	return string.format("%d,%d,%d", round(color.R * 255), round(color.G * 255), round(color.B * 255))
end

function Contrast.colorHex(color: any): string
	return string.format("#%02X%02X%02X", round(color.R * 255), round(color.G * 255), round(color.B * 255))
end

function Contrast.rgbText(color: any): string
	return string.format("rgb(%d, %d, %d)", round(color.R * 255), round(color.G * 255), round(color.B * 255))
end

-- Map actual rendered colors back to the theme tokens that produced them.
function Contrast.tokenMap(theme: any): any
	local map: any = {}
	local ordered: any = {}
	local function add(label: string, color: any)
		if color == nil then
			return
		end
		local key = Contrast.colorKey(color)
		if map[key] == nil then
			map[key] = { label = label, color = color, labels = { label } }
		else
			table.insert(map[key].labels, label)
		end
		table.insert(ordered, { label = label, color = color })
	end
	for _, name in ipairs(COLOR_NAMES) do
		add("colors." .. name, theme.color[name])
	end
	for _, toneName in ipairs(TONE_NAMES) do
		local tone = theme.tone[toneName]
		if tone ~= nil then
			for _, part in ipairs({ "fill", "text", "stroke", "glow" }) do
				add("tones." .. toneName .. "." .. part, tone[part])
			end
		end
	end
	return { byKey = map, ordered = ordered }
end

function Contrast.lookupToken(tokens: any, color: any): any
	local map = if tokens.byKey ~= nil then tokens.byKey else tokens
	return map[Contrast.colorKey(color)]
end

local function describeLayer(layer: any, tokens: any): string
	local entry = Contrast.lookupToken(tokens, layer.color)
	local label = if entry ~= nil then entry.label else Contrast.colorHex(layer.color)
	if layer.alpha < 0.999 then
		return string.format("%s@%.2f", label, layer.alpha)
	end
	return label
end

function Contrast.describeLayers(layers: { any }, tokens: any): string
	-- Drop layers hidden below the topmost fully opaque layer.
	local start = 1
	for i = #layers, 1, -1 do
		if layers[i].alpha >= 0.999 then
			start = i
			break
		end
	end
	local parts: { string } = {}
	for i = #layers, start, -1 do
		table.insert(parts, describeLayer(layers[i], tokens))
	end
	return table.concat(parts, " over ")
end

-- Effective background seen behind `node`, walking ancestors up to `root` and
-- alpha-compositing BackgroundColor3 with (1 - BackgroundTransparency) over the parent.
function Contrast.effectiveBackground(node: any, root: any): (any, { any })
	local chain = {}
	local current = node
	local guard = 0
	while current ~= nil and guard < 200 do
		table.insert(chain, current)
		if current == root then
			break
		end
		local ok, parent = pcall(function()
			return current.Parent
		end)
		current = if ok then parent else nil
		guard += 1
	end

	local bg = R.Color3.new(0, 0, 0)
	local layers: any = {}
	for i = #chain, 1, -1 do
		local inst = chain[i]
		local className = safeGet(inst, "ClassName", "")
		if className == "ImageLabel" or className == "ImageButton" then
			local image = safeGet(inst, "Image", "")
			local imageTransparency = safeGet(inst, "ImageTransparency", 0)
			local hasImage = type(image) == "string" and image ~= ""
			if hasImage and type(imageTransparency) == "number" and imageTransparency < 0.5 then
				local color = safeGet(inst, "BackgroundColor3", nil)
				if color ~= nil then
					bg = color
					table.insert(layers, {
						inst = inst,
						color = color,
						alpha = 1,
						opaque = true,
					})
				end
			end
			-- ImageTransparency >= 0.5 means the image is effectively transparent; skip it.
		else
			local color = safeGet(inst, "BackgroundColor3", nil)
			if color ~= nil then
				local transparency = safeGet(inst, "BackgroundTransparency", 0)
				if type(transparency) ~= "number" then
					transparency = 0
				end
				local alpha = 1 - clamp01(transparency)
				if alpha > 0 then
					bg = Contrast.mix(bg, color, alpha)
					table.insert(layers, {
						inst = inst,
						color = color,
						alpha = alpha,
						opaque = alpha >= 0.999,
					})
				end
			end
		end
	end
	return bg, layers
end

local function isVisibleIn(node: any, root: any): boolean
	local current = node
	local guard = 0
	while current ~= nil and guard < 200 do
		if safeGet(current, "Visible", true) == false then
			return false
		end
		if current == root then
			return true
		end
		local ok, parent = pcall(function()
			return current.Parent
		end)
		current = if ok then parent else nil
		guard += 1
	end
	return true
end

local function fontWeight(node: any): number
	local fontFace = safeGet(node, "FontFace", nil)
	if fontFace == nil then
		return 400
	end
	local ok, weight = pcall(function()
		return fontFace.Weight
	end)
	if not ok or weight == nil then
		return 400
	end
	local okValue, value = pcall(function()
		return weight.Value
	end)
	if okValue and type(value) == "number" then
		return value
	end
	local name = tostring(weight)
	if string.find(name, "Bold", 1, true) or string.find(name, "Heavy", 1, true) then
		return 700
	end
	return 400
end

local function nodeName(inst: any): string
	local name = safeGet(inst, "Name", nil)
	if type(name) == "string" and name ~= "" then
		return name
	end
	return safeGet(inst, "ClassName", "Node")
end

local function siblingSuffix(node: any): string
	local parent = safeGet(node, "Parent", nil)
	if parent == nil then
		return ""
	end
	local ok, children = pcall(function()
		return parent:GetChildren()
	end)
	if not ok or type(children) ~= "table" then
		return ""
	end
	local className = safeGet(node, "ClassName", "")
	local name = nodeName(node)
	local same: any = {}
	for _, child in ipairs(children) do
		if safeGet(child, "ClassName", "") == className and nodeName(child) == name then
			table.insert(same, child)
		end
	end
	if #same <= 1 then
		return ""
	end
	for index, child in ipairs(same) do
		if child == node then
			return "#" .. tostring(index)
		end
	end
	return ""
end

-- Unique path from the component root down to the element (excluding the harness stage).
function Contrast.elementPath(node: any, stage: any): string
	local parts: { string } = {}
	local current = node
	local guard = 0
	while current ~= nil and current ~= stage and guard < 200 do
		local className = safeGet(current, "ClassName", "")
		local label = string.format("%s[%s]%s", nodeName(current), className, siblingSuffix(current))
		table.insert(parts, 1, label)
		local ok, parent = pcall(function()
			return current.Parent
		end)
		current = if ok then parent else nil
		guard += 1
	end
	return table.concat(parts, " > ")
end

local function makeElement(typeName: string, props: any?): any
	return {
		type = "element",
		typeName = typeName,
		props = props or {},
		partial = false,
		hasDynamicProps = false,
	}
end

Contrast.element = makeElement

local function makeCtx(theme: any, el: any, state: any, scope: any, fieldStore: any, overrides: any): any
	local ctx: any = {
		theme = theme,
		platform = {
			viewport = R.Vector2.new(390, 844),
			touch = false,
			gamepad = false,
		},
		isStreaming = false,
		scope = scope or {},
		el = el,
		typeName = el.typeName,
		trigger = function() end,
	}

	function ctx.state(name: string, initial: any): (any, (any) -> ())
		if state[name] == nil then
			if overrides ~= nil and overrides[name] ~= nil then
				state[name] = overrides[name]
			elseif initial ~= nil then
				state[name] = initial
			end
		end
		local function setValue(nextValue: any)
			state[name] = nextValue
		end
		return state[name], setValue
	end

	function ctx.field(name: string, binding: any): any
		if fieldStore[name] == nil then
			fieldStore[name] = { value = binding }
		end
		local entry = fieldStore[name]
		local field: any = {
			name = name,
			value = entry.value,
			isReactive = false,
		}
		field.setValue = function(value: any)
			entry.value = value
			field.value = value
		end
		return field
	end

	function ctx.render(child: any, childScope: any?): any
		if type(child) == "table" and child.type == "element" then
			return V.element(child, childScope)
		end
		return nil
	end

	function ctx.renderList(list: any, childScope: any?): { any }
		local out: any = {}
		if type(list) == "table" then
			for _, child in ipairs(list) do
				if type(child) == "table" and child.type == "element" then
					table.insert(out, V.element(child, childScope))
				end
			end
		end
		return out
	end

	return ctx
end

-- Render one top-level component case into its own opaque-surface stage.
function Contrast.renderCase(theme: any, screenGui: any, root: any, case: any): any
	local stage = R.Instance.new("Frame")
	stage.Name = "Stage_" .. tostring(case.id)
	stage.BackgroundColor3 = theme.color.surface
	stage.BackgroundTransparency = 0
	stage.BorderSizePixel = 0
	stage.Size = R.UDim2.new(1, 0, 1, 0)
	stage.Parent = root

	local fieldStore: any = {}
	local overrides = case.state or nil
	local env = {
		renderElement = function(el: any, state: any, scope: any): any
			local def = Components[el.typeName]
			if def == nil or type(def.component) ~= "function" then
				return nil
			end
			local ctx = makeCtx(theme, el, state or {}, scope, fieldStore, overrides)
			return def.component(el.props or {}, ctx)
		end,
	}
	local host = {
		Instance = R.Instance,
		defer = function(fn: () -> ())
			fn()
		end,
		-- No TweenService: mount props at their final values (no Enter animation mid-state).
	}
	local reconciler = Reconciler.new(host, env)
	local props = clone(case.props or {})
	local mounted =
		reconciler:reconcile(nil, V.element(makeElement(case.component, props), {}, "root"), stage, {})
	return {
		case = case,
		stage = stage,
		mounted = mounted,
		reconciler = reconciler,
	}
end

function Contrast.newSurface(theme: any): (any, any)
	local screenGui = R.Instance.new("ScreenGui")
	screenGui.Name = "ContrastScreen"
	local root = R.Instance.new("Frame")
	root.Name = "ContrastRoot"
	root.BackgroundColor3 = theme.color.surface
	root.BackgroundTransparency = 0
	root.BorderSizePixel = 0
	root.Size = R.UDim2.new(1, 0, 1, 0)
	root.Parent = screenGui
	return screenGui, root
end

function Contrast.attachNavigation(root: any, theme: any): any
	local userInputService = {
		PreferredInput = nil,
		GamepadEnabled = false,
		TouchEnabled = false,
		LastInputTypeChanged = nil,
		GetPropertyChangedSignal = function(_self: any, _prop: string)
			return nil
		end,
	}
	return Navigation.attach(root, {
		host = {
			Instance = R.Instance,
			Color3 = R.Color3,
			UDim = R.UDim,
			UDim2 = R.UDim2,
			Vector2 = R.Vector2,
			Enum = R.Enum,
			GuiService = {},
			UserInputService = userInputService,
			ContextActionService = {},
		},
		theme = theme,
	})
end

local function selectionColor(selectionImage: any): any
	if selectionImage == nil then
		return nil
	end
	local ok, stroke = pcall(function()
		return selectionImage:FindFirstChildOfClass("UIStroke")
	end)
	if ok and stroke ~= nil then
		local color = safeGet(stroke, "Color", nil)
		if color ~= nil then
			return color
		end
	end
	local transparency = safeGet(selectionImage, "BackgroundTransparency", 1)
	if type(transparency) == "number" and transparency < 1 then
		return safeGet(selectionImage, "BackgroundColor3", nil)
	end
	return nil
end

function Contrast.measureStage(mount: any, theme: any, tokens: any): { any }
	local stage = mount.stage
	local case = mount.case
	local componentName = case.component
	local results: any = {}
	local okDesc, descendants = pcall(function()
		return stage:GetDescendants()
	end)
	if not okDesc or type(descendants) ~= "table" then
		return results
	end

	local function add(record: any)
		record.theme = theme.name
		record.component = componentName
		record.caseId = case.id
		record.visible = true
		record.pass = record.ratio + 1e-9 >= record.required
		table.insert(results, record)
	end

	for _, inst in ipairs(descendants) do
		local className = safeGet(inst, "ClassName", "")
		local isText = className == "TextLabel" or className == "TextButton" or className == "TextBox"
		if isText and isVisibleIn(inst, stage) then
			local text = safeGet(inst, "Text", "")
			if type(text) ~= "string" then
				text = tostring(text or "")
			end
			local path = Contrast.elementPath(inst, stage)

			if className == "TextBox" and text == "" then
				local placeholder = safeGet(inst, "PlaceholderText", "")
				if type(placeholder) == "string" and placeholder ~= "" then
					local placeholderColor = safeGet(inst, "PlaceholderColor3", nil)
					if placeholderColor ~= nil then
						local bg, layers = Contrast.effectiveBackground(inst, stage)
						local ratio = Contrast.contrast(placeholderColor, bg)
						local fgToken = Contrast.lookupToken(tokens, placeholderColor)
						local bgLabel = Contrast.describeLayers(layers, tokens)
						add({
							kind = "placeholder",
							elementPath = path,
							ratio = ratio,
							required = 3,
							foreground = placeholderColor,
							background = bg,
							layers = layers,
							fgToken = if fgToken ~= nil
								then fgToken.label
								else Contrast.colorHex(placeholderColor),
							fgTokenKey = if fgToken ~= nil then fgToken.label else nil,
							bgToken = bgLabel,
							text = placeholder,
							textSize = tonumber(safeGet(inst, "TextSize", 14)) or 14,
							weight = fontWeight(inst),
						})
					end
				end
			elseif text ~= "" then
				local rawColor = safeGet(inst, "TextColor3", nil)
				if rawColor ~= nil then
					local transparency = safeGet(inst, "TextTransparency", 0)
					if type(transparency) ~= "number" then
						transparency = 0
					end
					transparency = clamp01(transparency)
					if transparency < 1 then
						local bg, layers = Contrast.effectiveBackground(inst, stage)
						local effectiveFg = Contrast.mix(rawColor, bg, transparency)
						local opacity = 1 - transparency
						local ratio = Contrast.contrast(effectiveFg, bg)
						local textSize = tonumber(safeGet(inst, "TextSize", 14)) or 14
						local weight = fontWeight(inst)
						local isLarge = textSize >= 18 or (weight >= 700 and textSize >= 14)
						local required = if isLarge then 3 else 4.5
						local fgEntry = Contrast.lookupToken(tokens, rawColor)
						local fgLabel = if fgEntry ~= nil then fgEntry.label else Contrast.colorHex(rawColor)
						if opacity < 0.999 then
							fgLabel = string.format("%s@%.2f", fgLabel, opacity)
						end
						local bgLabel = Contrast.describeLayers(layers, tokens)
						add({
							kind = "text",
							elementPath = path,
							ratio = ratio,
							required = required,
							foreground = effectiveFg,
							rawForeground = rawColor,
							background = bg,
							layers = layers,
							fgToken = fgLabel,
							fgTokenKey = if fgEntry ~= nil then fgEntry.label else nil,
							fgOpacity = opacity,
							bgToken = bgLabel,
							text = text,
							textSize = textSize,
							weight = weight,
							className = className,
						})
					end
				end
			end
		end

		-- Focus / gamepad selection visibility: SelectionImageObject (set by Navigation.attach)
		-- must stand out from the control's own effective background.
		local selectionImage = safeGet(inst, "SelectionImageObject", nil)
		if selectionImage ~= nil and isVisibleIn(inst, stage) then
			local accent = selectionColor(selectionImage)
			if accent ~= nil then
				-- A ring offset outside the control (negative Position offset) is drawn over
				-- whatever is behind the control, not over the control's own fill.
				local position = safeGet(selectionImage, "Position", nil)
				local outside = position ~= nil and position.X.Offset < 0 and position.Y.Offset < 0
				local behind = if outside then safeGet(inst, "Parent", nil) else nil
				local bg, layers = Contrast.effectiveBackground(behind or inst, stage)
				local ratio = Contrast.contrast(accent, bg)
				local path = Contrast.elementPath(inst, stage)
				local fgEntry = Contrast.lookupToken(tokens, accent)
				local fgLabel = if fgEntry ~= nil then fgEntry.label else Contrast.colorHex(accent)
				local bgLabel = Contrast.describeLayers(layers, tokens)
				add({
					kind = "selection",
					elementPath = path,
					ratio = ratio,
					required = 3,
					foreground = accent,
					background = bg,
					layers = layers,
					fgToken = fgLabel .. " (selection)",
					fgTokenKey = if fgEntry ~= nil then fgEntry.label else nil,
					bgToken = bgLabel,
					text = "",
					className = className,
				})
			end
		end
	end

	return results
end

-- Nearest Color3 to `foreground` (along the sRGB mix toward black or white) that reaches
-- `required` against every background in `backgrounds`.
function Contrast.suggestColor(foreground: any, backgrounds: { any }, required: number): any
	local black = R.Color3.new(0, 0, 0)
	local white = R.Color3.new(1, 1, 1)

	local function passes(color: any): boolean
		for _, bg in ipairs(backgrounds) do
			if Contrast.contrast(color, bg) + 1e-9 < required then
				return false
			end
		end
		return true
	end

	if #backgrounds == 0 then
		return foreground, foreground
	end

	local bestColor = nil
	local bestT = math.huge
	for _, target in ipairs({ black, white }) do
		if passes(foreground) then
			if 0 < bestT then
				bestT = 0
				bestColor = foreground
			end
		elseif passes(target) then
			local lo, hi = 0, 1
			for _ = 1, 40 do
				local mid = (lo + hi) / 2
				if passes(Contrast.mix(foreground, target, mid)) then
					hi = mid
				else
					lo = mid
				end
			end
			if hi < bestT then
				bestT = hi
				bestColor = Contrast.mix(foreground, target, hi)
			end
		end
	end
	if bestColor == nil then
		bestColor = if Contrast.contrast(white, backgrounds[1])
				>= Contrast.contrast(black, backgrounds[1])
			then white
			else black
	end
	return bestColor, bestT
end

-- Removes the mock globals this module installed, so later specs see the real environment.
function Contrast.restoreGlobals()
	for _, key in installedGlobals do
		rawset(globalEnv, key, nil)
	end
	table.clear(installedGlobals)
end

return Contrast
