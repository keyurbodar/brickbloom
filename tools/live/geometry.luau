-- Live geometry capture: runs inside a real Roblox engine Luau Execution task.
-- The driver (tools/live/geometry.mjs) replaces the marker below with a batch of
-- jobs embedded as long-bracket strings:
--   { id, example, theme, device, viewport = {w, h}, touch, contentWidth, source }
--
-- Each job renders an example .oui answer through a real OpenUI.Session into a
-- SurfaceGui holder frame on a headless Part (same setup as tools/live/probe.luau),
-- waits for engine layout, then serializes every visible GuiObject with its real
-- AbsolutePosition/AbsoluteSize/TextBounds and decorators.

local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local HS = game:GetService("HttpService")
local OpenUI = require(RS:WaitForChild("OpenUI")) :: any
local Actions = require(RS:WaitForChild("BlacksmithShared"):WaitForChild("Actions")) :: any
local LIBRARY = OpenUI.Components.create({ actions = Actions })

local JOBS: { any } = {
	-- @@JOBS@@
}

local TextService = game:GetService("TextService")
local naturalCache: { [string]: number } = {}

local function naturalWidth(text: any, size: any, face: any): number?
	if
		type(text) ~= "string"
		or text == ""
		or typeof(face) ~= "Font"
		or type(size) ~= "number"
		or size <= 0
	then
		return nil
	end
	local longest = 0
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		local key = line .. "|" .. tostring(face) .. "|" .. size
		local width = naturalCache[key]
		if width == nil then
			-- GetTextBoundsAsync can stall on some glyphs; give up after 3s so one
			-- string can't hang the whole task.
			local result: number? = nil
			task.spawn(function()
				local ok, bounds = pcall(function()
					local params = Instance.new("GetTextBoundsParams")
					params.Text = line
					params.Size = size
					params.Font = face
					params.Width = 100000
					return TextService:GetTextBoundsAsync(params)
				end)
				result = if ok then bounds.X else 0
			end)
			local started = os.clock()
			while result == nil and os.clock() - started < 3 do
				task.wait()
			end
			if result == nil then
				print("[geometry] text measure timed out: " .. line)
			end
			width = result or 0
			naturalCache[key] = width
		end
		longest = math.max(longest, width)
	end
	return math.floor(longest * 10 + 0.5) / 10
end

local function round1(n: any): number?
	if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return nil
	end
	return math.floor(n * 10 + 0.5) / 10
end

local function get(inst: any, prop: string, fallback: any?): any
	local ok, value = pcall(function()
		return inst[prop]
	end)
	if ok and value ~= nil then
		return value
	end
	return fallback
end

local function colorArray(c: any): { number }?
	if c == nil then
		return nil
	end
	local ok, out = pcall(function()
		return { round1(c.R * 255), round1(c.G * 255), round1(c.B * 255) }
	end)
	if ok and type(out) == "table" then
		return out
	end
	return nil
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

local function encodeFontFace(f: any): any?
	if f == nil then
		return nil
	end
	local ok, out = pcall(function()
		local weight = f.Weight
		local weightNum = 400
		if typeof(weight) == "EnumItem" then
			weightNum = WEIGHT_BY_NAME[weight.Name] or 400
		elseif type(weight) == "number" then
			weightNum = weight
		end
		local style = f.Style
		local styleName = if typeof(style) == "EnumItem"
			then style.Name
			elseif style ~= nil then tostring(style)
			else "Normal"
		return {
			Family = tostring(f.Family),
			Weight = round1(weightNum),
			Style = styleName,
		}
	end)
	if ok and type(out) == "table" then
		return out
	end
	return nil
end

local function enumName(v: any): string?
	if v == nil then
		return nil
	end
	local ok, name = pcall(function()
		return v.Name
	end)
	if ok and type(name) == "string" then
		return name
	end
	local ok2, s = pcall(tostring, v)
	if ok2 and type(s) == "string" then
		return s
	end
	return nil
end

local function encodeGradient(inst: any): any?
	local ok, out = pcall(function()
		local stops = {}
		local colorSeq = inst.Color
		for _, kp in ipairs(colorSeq.Keypoints) do
			local c = kp.Value
			table.insert(stops, {
				round1(kp.Time),
				{ round1(c.R * 255), round1(c.G * 255), round1(c.B * 255) },
			})
		end
		local trans = {}
		local transSeq = inst.Transparency
		for _, kp in ipairs(transSeq.Keypoints) do
			table.insert(trans, { round1(kp.Time), round1(kp.Value) })
		end
		return {
			Color = stops,
			Transparency = trans,
			Rotation = round1(get(inst, "Rotation", 0)),
			Enabled = get(inst, "Enabled", true) ~= false,
		}
	end)
	if ok and type(out) == "table" then
		return out
	end
	return nil
end

local function encodeSliceCenter(inst: any): { number }?
	local ok, out = pcall(function()
		local rect = inst.SliceCenter
		local minP, maxP = rect.Min, rect.Max
		return { round1(minP.X), round1(minP.Y), round1(maxP.X), round1(maxP.Y) }
	end)
	if ok and type(out) == "table" then
		return out
	end
	return nil
end

local TEXT_CLASSES: { [string]: boolean } = {
	TextLabel = true,
	TextButton = true,
	TextBox = true,
}

local IMAGE_CLASSES: { [string]: boolean } = {
	ImageLabel = true,
	ImageButton = true,
}

local function isGuiObject(inst: any): boolean
	local ok, isGui = pcall(function()
		return inst:IsA("GuiObject")
	end)
	return ok and isGui == true
end

local orderCounter = 0

local lastStep = "start"

local function serializeNode(inst: any, forceInclude: boolean): any?
	lastStep = "serialize " .. inst:GetFullName()
	local cls = inst.ClassName
	if not forceInclude then
		if get(inst, "Visible", true) == false then
			return nil
		end
		if cls == "CanvasGroup" and (get(inst, "GroupTransparency", 0) or 0) >= 1 then
			return nil
		end
	end

	-- Gather decorators from direct children.
	local corner, stroke, gradient
	for _, child in ipairs(inst:GetChildren()) do
		local c = child.ClassName
		if c == "UICorner" and corner == nil then
			corner = child
		elseif c == "UIStroke" and stroke == nil then
			stroke = child
		elseif c == "UIGradient" and gradient == nil then
			gradient = child
		end
	end

	local pos = get(inst, "AbsolutePosition", nil)
	local size = get(inst, "AbsoluteSize", nil)
	local ax = if typeof(pos) == "Vector2" then pos.X else 0
	local ay = if typeof(pos) == "Vector2" then pos.Y else 0
	local w = if typeof(size) == "Vector2" then size.X else 0
	local h = if typeof(size) == "Vector2" then size.Y else 0

	local bg = colorArray(get(inst, "BackgroundColor3", nil)) or { 163, 162, 165 }
	local bgT = round1(get(inst, "BackgroundTransparency", 0)) or 0
	local zIndex = round1(get(inst, "ZIndex", 1)) or 1
	local clips = get(inst, "ClipsDescendants", false) == true

	local cornerRadius: number? = nil
	if corner ~= nil then
		local cr = get(corner, "CornerRadius", nil)
		if cr ~= nil then
			local scale = get(cr, "Scale", 0) or 0
			local offset = get(cr, "Offset", 0) or 0
			cornerRadius = round1(scale * math.min(w, h) + offset)
		end
	end

	local strokeOut: any = nil
	if stroke ~= nil then
		strokeOut = {
			Color = colorArray(get(stroke, "Color", nil)),
			Thickness = round1(get(stroke, "Thickness", 1)) or 0,
			Transparency = round1(get(stroke, "Transparency", 0)) or 0,
			ApplyStrokeMode = enumName(get(stroke, "ApplyStrokeMode", nil)),
			Enabled = get(stroke, "Enabled", true) ~= false,
		}
	end

	local gradientOut = if gradient ~= nil then encodeGradient(gradient) else nil

	local isText = TEXT_CLASSES[cls] == true
	local isImage = IMAGE_CLASSES[cls] == true
	local contentText: string? = nil
	if isText then
		local ct = get(inst, "ContentText", nil)
		if ct == nil then
			ct = get(inst, "Text", "")
		end
		contentText = tostring(ct)
	end
	local textTransparency = if isText then round1(get(inst, "TextTransparency", 0)) or 0 else nil
	local imageStr = if isImage then tostring(get(inst, "Image", "")) else nil
	local imageTransparency = if isImage then round1(get(inst, "ImageTransparency", 0)) or 0 else nil

	orderCounter += 1
	local order = orderCounter

	-- Recurse into visible GuiObject children.
	local children: { any } = {}
	for _, child in ipairs(inst:GetChildren()) do
		if isGuiObject(child) then
			local serialized = serializeNode(child, false)
			if serialized ~= nil then
				table.insert(children, serialized)
			end
		end
	end

	local hasBg = (bgT or 0) < 1
	local hasText = isText and (contentText or "") ~= "" and (textTransparency or 0) < 1
	local hasImage = isImage and (imageStr or "") ~= "" and (imageTransparency or 0) < 1
	local hasStroke = strokeOut ~= nil
		and strokeOut.Enabled ~= false
		and (strokeOut.Thickness or 0) > 0
		and (strokeOut.Transparency or 0) < 1
	local ownVisual = hasBg or hasText or hasImage or hasStroke
	if not forceInclude and not ownVisual and #children == 0 then
		return nil
	end

	local node: any = {
		class = cls,
		name = tostring(inst.Name),
		order = order,
		AbsolutePosition = { round1(ax), round1(ay) },
		AbsoluteSize = { round1(w), round1(h) },
		BackgroundColor3 = bg,
		BackgroundTransparency = bgT,
		ZIndex = zIndex,
		ClipsDescendants = clips,
	}
	if cornerRadius ~= nil then
		node.UICorner = cornerRadius
	end
	if strokeOut ~= nil then
		node.UIStroke = strokeOut
	end
	if gradientOut ~= nil then
		node.UIGradient = gradientOut
	end

	if isText then
		local tb = get(inst, "TextBounds", nil)
		local bounds = if typeof(tb) == "Vector2" then { round1(tb.X), round1(tb.Y) } else nil
		node.ContentText = contentText
		node.RichText = get(inst, "RichText", false) == true
		node.TextColor3 = colorArray(get(inst, "TextColor3", nil))
		node.TextTransparency = textTransparency
		node.TextSize = round1(get(inst, "TextSize", 0))
		node.FontFace = encodeFontFace(get(inst, "FontFace", nil))
		node.TextXAlignment = enumName(get(inst, "TextXAlignment", nil))
		node.TextYAlignment = enumName(get(inst, "TextYAlignment", nil))
		node.TextWrapped = get(inst, "TextWrapped", false) == true
		node.TextTruncate = enumName(get(inst, "TextTruncate", nil))
		node.TextBounds = bounds
		node.TextFits = get(inst, "TextFits", nil)
		node.TextScaled = get(inst, "TextScaled", false) == true
		node.LineHeight = round1(get(inst, "LineHeight", 1))
		-- One-line width of this text in its real font, so the browser can scale its
		-- stand-in webfont to match the engine exactly.
		node.NaturalWidth = naturalWidth(contentText, get(inst, "TextSize", 0), get(inst, "FontFace", nil))
	end

	if isImage then
		node.Image = imageStr
		node.ImageColor3 = colorArray(get(inst, "ImageColor3", nil))
		node.ImageTransparency = imageTransparency
		node.ScaleType = enumName(get(inst, "ScaleType", nil))
		node.SliceCenter = encodeSliceCenter(inst)
	end

	node.children = children
	return node
end

local function encodeError(err: any): string
	local ok, encoded = pcall(function()
		return HS:JSONEncode(tostring(err))
	end)
	local text = if ok and type(encoded) == "string" then encoded else tostring(err)
	if #text > 400 then
		text = string.sub(text, 1, 400)
	end
	return text
end

local function runJob(job: any): any
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.Transparency = 1
	part.Size = Vector3.new(1, 1, 1)
	part.Parent = workspace

	local surf = Instance.new("SurfaceGui")
	surf.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surf.CanvasSize = Vector2.new(job.viewport[1], job.viewport[2])
	surf.Adornee = part
	surf.Parent = part

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Size = UDim2.fromOffset(job.contentWidth, 10)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.Parent = surf

	local renderErrors: { string } = {}
	local session: any = nil
	local ok, result = pcall(function()
		session = OpenUI.Session.new({
			parent = holder,
			library = LIBRARY,
			theme = OpenUI.Themes[job.theme],
			platform = {
				viewport = Vector2.new(job.viewport[1], job.viewport[2]),
				touch = job.touch == true,
				gamepad = false,
				contentWidth = job.contentWidth,
			},
			callbacks = {
				onError = function(errors: any)
					if #renderErrors < 8 then
						table.insert(renderErrors, encodeError(errors))
					end
				end,
			},
		})
		session:setResponse(tostring(job.source), false)
		session:finish()
		session:render()
		task.wait(0.35)

		local okSnap, snap = pcall(function()
			orderCounter = 0
			local root = serializeNode(holder, true)
			return {
				id = job.id,
				example = job.example,
				theme = job.theme,
				device = job.device,
				viewport = { job.viewport[1], job.viewport[2] },
				contentWidth = job.contentWidth,
				root = root,
				renderErrors = renderErrors,
			}
		end)
		if not okSnap then
			error(snap)
		end
		return snap
	end)

	if session ~= nil then
		pcall(function()
			session:destroy()
		end)
	end
	pcall(function()
		surf:Destroy()
	end)
	pcall(function()
		part:Destroy()
	end)

	if ok then
		return result
	end
	return {
		id = job.id,
		example = job.example,
		theme = job.theme,
		device = job.device,
		error = tostring(result),
		renderErrors = renderErrors,
	}
end

-- One-time diagnostic: PanelHost needs a PlayerGui/LocalPlayer, which a headless
-- Luau Execution server does not have. Capture the outcome for the report.
local diag: any = {}
do
	local okPlayers, players = pcall(function()
		return #Players:GetPlayers()
	end)
	diag.players = if okPlayers then players else -1
	diag.localPlayer = Players.LocalPlayer ~= nil
	local okHost, errHost = pcall(function()
		local host = OpenUI.PanelHost.new({
			theme = OpenUI.Themes.fantasy,
			platform = { mouse = true },
		})
		if host ~= nil then
			pcall(function()
				host:destroy()
			end)
		end
	end)
	diag.panelHost = if okHost then "ok" else encodeError(errHost)
end

local results: { any } = {}

local function emitResult(result: any)
	local okEncode, json = pcall(function()
		return HS:JSONEncode(result)
	end)
	if not okEncode or type(json) ~= "string" then
		json = HS:JSONEncode({
			id = result.id,
			example = result.example,
			theme = result.theme,
			device = result.device,
			error = "JSONEncode failed: " .. tostring(json),
		})
	end
	local CHUNK = 900
	local total = math.max(1, math.ceil(#json / CHUNK))
	for i = 1, total do
		local startIdx = (i - 1) * CHUNK + 1
		local chunk = string.sub(json, startIdx, startIdx + CHUNK - 1)
		print("GEOM1|" .. tostring(result.id) .. "|" .. i .. "|" .. total .. "|" .. chunk)
	end
end

-- Load each theme's fonts first: labels laid out before their font loads keep
-- fallback-font sizes, which is not what players see once fonts are cached.
do
	local preloaded: { [string]: boolean } = {}
	for _, job in ipairs(JOBS) do
		local name = job.theme
		if name ~= nil and not preloaded[name] and OpenUI.Themes[name] ~= nil then
			preloaded[name] = true
			if OpenUI.Themes.preloadFonts ~= nil then
				OpenUI.Themes.preloadFonts(OpenUI.Themes[name])
			end
		end
	end
end

local JOB_TIMEOUT = 90

for _, job in ipairs(JOBS) do
	-- Each job runs in its own thread so one that stalls can't hang the task.
	local finished, ok, outcome = false, false, nil
	lastStep = "render"
	task.spawn(function()
		ok, outcome = pcall(runJob, job)
		finished = true
	end)
	local started = os.clock()
	while not finished and os.clock() - started < JOB_TIMEOUT do
		task.wait(0.1)
	end
	if not finished then
		ok, outcome = false, string.format("stalled after %ds at %s", JOB_TIMEOUT, lastStep)
	end
	if ok then
		table.insert(results, outcome)
	else
		table.insert(results, {
			id = job.id,
			example = job.example,
			theme = job.theme,
			device = job.device,
			error = "job crashed: " .. tostring(outcome),
		})
	end
end

for _, result in ipairs(results) do
	emitResult(result)
end

return {
	ok = true,
	diag = diag,
	count = #results,
}
