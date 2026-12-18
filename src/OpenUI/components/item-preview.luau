--!strict
-- 3D item preview: a ViewportFrame showing a clone of a real model, slowly spinning on a turntable.
-- Falls back to the item's image, then to an emoji/initial tile, when no model is available.

local Assets = require("../assets")
local V = require("../render/vnode")
local TextUtil = require("./text-util")

local ItemPreview = {}

local function global(name: string): any
	local env: any = getfenv()
	return env[name]
end

export type Options = {
	model: any?,
	size: any?,
	spin: boolean?,
	id: string?,
	name: string?,
	image: string?,
	icon: string?,
	rarity: string?,
}

local function rgb(r: number, g: number, b: number): any
	local colorFactory: any = global("Color3")
	if colorFactory == nil then
		return nil
	end
	return colorFactory.fromRGB(r, g, b)
end

local function themeColor(theme: any, names: { string }, fallback: { number }): any
	local color = if type(theme) == "table" then theme.color else nil
	if type(color) == "table" then
		for _, name in names do
			local value = color[name]
			if value ~= nil then
				return value
			end
		end
	end
	return rgb(fallback[1], fallback[2], fallback[3])
end

local function toneFor(theme: any, rarity: any): any
	local tone = if type(theme) == "table" then theme.tone else nil
	if type(tone) ~= "table" then
		return nil
	end
	if type(rarity) == "string" and rarity ~= "" then
		local found = tone[string.lower(rarity)]
		if found ~= nil then
			return found
		end
	end
	return tone.common or tone.neutral or tone.primary
end

local function toSize(value: any): any
	local udim2: any = global("UDim2")
	if value == nil then
		return udim2.fromOffset(96, 96)
	elseif type(value) == "number" then
		return udim2.fromOffset(value, value)
	end
	return value
end

local function pixelSize(size: any, frame: any): (number, number)
	local okAbs, absolute = pcall(function()
		return frame.AbsoluteSize
	end)
	if okAbs and absolute ~= nil and absolute.X > 0 and absolute.Y > 0 then
		return absolute.X, absolute.Y
	end
	if type(size) == "number" then
		return size, size
	end
	local ok, width, height = pcall(function()
		return size.X.Offset + size.X.Scale * 100, size.Y.Offset + size.Y.Scale * 100
	end)
	if ok and width > 0 and height > 0 then
		return width, height
	end
	return 96, 96
end

local function isEntry(value: any): boolean
	return type(value) == "table" and value.Clone == nil
end

local function metaFromEntry(entry: any, info: any)
	info.id = info.id or entry.id
	info.name = info.name or entry.name or entry.id
	info.image = info.image or entry.image
	info.icon = info.icon or entry.icon
	info.rarity = info.rarity or entry.rarity
end

local function resolveModel(ctx: any, options: any): (any?, any)
	local info = {
		id = options.id,
		name = options.name,
		image = options.image,
		icon = options.icon,
		rarity = options.rarity,
	}
	local model = options.model
	local assets = if type(ctx) == "table" then ctx.assets else nil

	if isEntry(model) then
		metaFromEntry(model, info)
		model = model.model
	elseif type(model) == "string" then
		if assets and type(assets.resolve) == "function" then
			local ok, entry = pcall(function()
				return assets:resolve(model)
			end)
			if ok and entry ~= nil then
				metaFromEntry(entry, info)
				model = entry.model
			end
		end
	end

	if type(model) == "string" then
		local resolved: any = nil
		if assets and type(assets.resolveModel) == "function" then
			local ok, value = pcall(function()
				return assets:resolveModel(model)
			end)
			if ok then
				resolved = value
			end
		end
		if resolved == nil then
			local ok, value = pcall(Assets.resolveModelPath, model)
			if ok then
				resolved = value
			end
		end
		model = resolved
	end
	return model, info
end

local function imageFor(ctx: any, ref: any): string?
	if type(ref) ~= "string" or ref == "" then
		return nil
	end
	local assets = if type(ctx) == "table" then ctx.assets else nil
	if assets and type(assets.resolveImage) == "function" then
		local ok, url = pcall(function()
			return assets:resolveImage(ref)
		end)
		if ok and type(url) == "string" then
			return url
		end
	end
	if Assets.isValidImageUrl(ref) then
		return ref
	end
	return nil
end

local function cornerVNode(theme: any): any
	local radius = if type(theme) == "table"
			and type(theme.radius) == "table"
			and type(theme.radius.md) == "number"
		then theme.radius.md
		else 12
	local udim: any = global("UDim")
	return V.h("UICorner", { CornerRadius = udim.new(0, radius) })
end

local function fallbackVNode(theme: any, ctx: any, size: any, info: any): any
	local html: any = global("Enum")
	local surface = themeColor(theme, { "surfaceAlt", "surface" }, { 32, 34, 44 })
	local image = imageFor(ctx, info.image)
	if image then
		return V.h("ImageLabel", {
			Size = size,
			BackgroundColor3 = surface,
			BorderSizePixel = 0,
			Image = image,
			ScaleType = if html and html.ScaleType then html.ScaleType.Fit else nil,
		}, { cornerVNode(theme) })
	end

	local tone = toneFor(theme, info.rarity)
	local fill = if tone and tone.fill then tone.fill else surface
	local textColor = if tone and tone.text
		then tone.text
		else themeColor(theme, { "text" }, { 240, 240, 245 })
	local stroke = if tone and tone.stroke then tone.stroke else themeColor(theme, { "border" }, { 0, 0, 0 })
	local thick = if type(theme) == "table"
			and type(theme.stroke) == "table"
			and type(theme.stroke.thick) == "number"
		then theme.stroke.thick
		else 2
	local glyph = if type(info.icon) == "string" and info.icon ~= "" then info.icon else nil
	if glyph == nil then
		local label = info.name or info.id
		if type(label) == "string" and label ~= "" then
			glyph = TextUtil.firstChar(label)
		else
			glyph = "?"
		end
	end
	local font = nil
	if type(theme) == "table" and type(theme.font) == "table" then
		font = theme.font.display or theme.font.heading or theme.font.body
	end
	local udim: any = global("UDim")
	local udim2: any = global("UDim2")
	return V.h("Frame", {
		Size = size,
		BackgroundColor3 = fill,
		BorderSizePixel = 0,
	}, {
		cornerVNode(theme),
		V.h("UIStroke", { Color = stroke, Thickness = thick }),
		V.h("TextLabel", {
			Size = udim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Text = glyph,
			TextColor3 = textColor,
			Font = font,
			TextScaled = true,
			TextStrokeTransparency = 0.6,
		}, {
			V.h("UIPadding", {
				PaddingLeft = udim.new(0.14, 0),
				PaddingRight = udim.new(0.14, 0),
				PaddingTop = udim.new(0.14, 0),
				PaddingBottom = udim.new(0.14, 0),
			}),
		}),
	})
end

local function boundsOf(instance: any): (any, any)
	local ok, cf, size = pcall(function()
		return instance:GetBoundingBox()
	end)
	if ok and cf ~= nil and size ~= nil then
		return cf, size
	end
	local okHandle, handleCf, handleSize = pcall(function()
		local handle = instance.Handle
		if handle == nil then
			error("no handle")
		end
		return handle.CFrame, handle.Size
	end)
	if okHandle and handleCf ~= nil and handleSize ~= nil then
		return handleCf, handleSize
	end
	local okPart, partCf, partSize = pcall(function()
		return instance.CFrame, instance.Size
	end)
	if okPart and partCf ~= nil and partSize ~= nil then
		return partCf, partSize
	end
	local okPivot, pivotCf, pivotSize = pcall(function()
		return instance:GetPivot(), instance:GetExtentsSize()
	end)
	if okPivot and pivotCf ~= nil and pivotSize ~= nil then
		return pivotCf, pivotSize
	end
	local cframe: any = global("CFrame")
	local vector3: any = global("Vector3")
	return cframe.new(0, 0, 0), vector3.new(4, 4, 4)
end

local function pivotOf(instance: any, fallback: any): any
	local ok, pivot = pcall(function()
		return instance:GetPivot()
	end)
	if ok and pivot ~= nil then
		return pivot
	end
	local okCf, cf = pcall(function()
		return instance.CFrame
	end)
	if okCf and cf ~= nil then
		return cf
	end
	return fallback
end

local function mountPreview(frame: any, model: any, theme: any, size: any, spin: boolean)
	local okClone, clone = pcall(function()
		return model:Clone()
	end)
	if not okClone or clone == nil then
		return
	end
	clone.Parent = frame

	local boxCf, boxSize = boundsOf(clone)
	local cframe: any = global("CFrame")
	local vector3: any = global("Vector3")
	local center = boxCf.Position
	local dimensions = boxSize * 0.5
	local radius = math.max(dimensions.Magnitude, 0.5)

	local instanceFactory: any = global("Instance")
	local camera = instanceFactory.new("Camera")
	camera.Name = "ItemPreviewCamera"
	camera.FieldOfView = 40
	camera.Parent = frame
	frame.CurrentCamera = camera

	local width, height = pixelSize(size, frame)
	local aspect = if height > 0 then width / height else 1
	local tanHalf = math.tan(math.rad(camera.FieldOfView * 0.5))
	local tanLimit = math.min(tanHalf, tanHalf * aspect)
	local distance = radius / math.max(0.8 * tanLimit, 0.001)
	local elevation = math.rad(18)
	local offset = vector3.new(0, math.sin(elevation), math.cos(elevation)) * distance
	camera.CFrame = cframe.lookAt(center + offset, center)

	local basePivot = pivotOf(clone, boxCf)
	local function applyRotation(angle: number)
		local rotated = cframe.new(center) * cframe.Angles(0, angle, 0) * cframe.new(-center) * basePivot
		local okPivotTo = pcall(function()
			clone:PivotTo(rotated)
		end)
		if okPivotTo then
			return
		end
		local okCf = pcall(function()
			clone.CFrame = rotated
		end)
		if okCf then
			return
		end
		pcall(function()
			if clone.Handle ~= nil then
				clone.Handle.CFrame = rotated
			end
		end)
	end

	if not spin then
		return
	end

	local connections: { any } = {}
	local disconnected = false
	local function disconnectAll()
		if disconnected then
			return
		end
		disconnected = true
		for i = #connections, 1, -1 do
			local connection = connections[i]
			connections[i] = nil
			pcall(function()
				connection:Disconnect()
			end)
		end
	end

	local function connect(signal: any, handler: (...any) -> ())
		if signal == nil then
			return
		end
		local ok, connection = pcall(function()
			return signal:Connect(handler)
		end)
		if ok and connection ~= nil then
			table.insert(connections, connection)
		end
	end

	local okDestroying, destroying = pcall(function()
		return frame.Destroying
	end)
	if okDestroying then
		connect(destroying, disconnectAll)
	end
	local okAncestry, ancestry = pcall(function()
		return frame.AncestryChanged
	end)
	if okAncestry then
		connect(ancestry, function(_, parent: any)
			if parent == nil then
				disconnectAll()
			end
		end)
	end

	local runService: any = nil
	local okService, service = pcall(function()
		return (global("game") :: any):GetService("RunService")
	end)
	if okService then
		runService = service
	end
	if runService == nil then
		return
	end
	local stepEvent = runService.RenderStepped or runService.Heartbeat
	if stepEvent == nil then
		return
	end

	local angle = 0
	local omega = (2 * math.pi) / 8 -- one rotation per 8 seconds
	connect(stepEvent, function(deltaTime: number?)
		if disconnected then
			return
		end
		if frame.Parent == nil then
			disconnectAll()
			return
		end
		if frame.Visible == false then
			return
		end
		angle = (angle + omega * (deltaTime or 0)) % (2 * math.pi)
		applyRotation(angle)
	end)
end

function ItemPreview.vnode(theme: any, ctx: any, opts: Options?): any
	local options: any = opts or {}
	local size = toSize(options.size)
	local model, info = resolveModel(ctx, options)
	if model == nil then
		return fallbackVNode(theme, ctx, size, info)
	end

	local spin = options.spin
	if spin == nil then
		spin = true
	end

	local ambient = themeColor(theme, { "surfaceAlt", "surface" }, { 90, 95, 110 })
	local lightColor = themeColor(theme, { "text" }, { 255, 255, 255 })
	local background = themeColor(theme, { "surfaceSunken", "surfaceAlt", "surface" }, { 24, 26, 34 })
	local vector3: any = global("Vector3")

	return V.h("ViewportFrame", {
		Size = size,
		BackgroundColor3 = background,
		BorderSizePixel = 0,
		Ambient = ambient,
		LightColor = lightColor,
		LightDirection = vector3.new(-0.5, -1, -0.8),
		Ref = function(frame: any)
			mountPreview(frame, model, theme, size, spin)
		end,
	}, {
		cornerVNode(theme),
	})
end

return ItemPreview
