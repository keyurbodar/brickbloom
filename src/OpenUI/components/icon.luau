--!strict
-- Built-in vector icons drawn with Path2D splines.
--
-- No image assets are uploaded: each icon is a transparent Frame containing one
-- Path2D per stroke, positioned in scale coordinates (grid / 24) so the icon
-- stays crisp at any size and takes the colour passed by the theme.

local Icons = require("./icons-data")

export type IconInstanceFactory = (className: string) -> any

local Icon = {}

local GRID_SIZE = 24
local DEFAULT_THICKNESS = 2

local function defaultNew(className: string): any
	return Instance.new(className)
end

local function controlPoint(point: Icons.Point): Path2DControlPoint
	local x = point[1] / GRID_SIZE
	local y = point[2] / GRID_SIZE
	local inX = (point[3] or 0) / GRID_SIZE
	local inY = (point[4] or 0) / GRID_SIZE
	local outX = (point[5] or 0) / GRID_SIZE
	local outY = (point[6] or 0) / GRID_SIZE
	return Path2DControlPoint.new(
		UDim2.fromScale(x, y),
		UDim2.fromScale(inX, inY),
		UDim2.fromScale(outX, outY)
	)
end

-- Returns the icon names in a stable (alphabetical) order.
function Icon.names(): { string }
	local names: { string } = {}
	for name in pairs(Icons) do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

-- Builds a transparent square Frame for an icon, or nil if the name is unknown.
-- Thickness defaults to the 2px-on-24px stroke look scaled to sizePx.
function Icon.build(
	name: string,
	sizePx: number,
	color: Color3,
	thickness: number?,
	newInstance: IconInstanceFactory?
): any?
	local icon = Icons[name]
	if icon == nil then
		return nil
	end

	local create = newInstance or defaultNew
	local stroke = if thickness ~= nil then thickness else DEFAULT_THICKNESS * sizePx / GRID_SIZE

	local frame = create("Frame")
	frame.Name = "Icon"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = false
	frame.Size = UDim2.fromOffset(sizePx, sizePx)

	for index, path in ipairs(icon) do
		local pathInstance = create("Path2D")
		pathInstance.Name = "Path" .. tostring(index)
		pathInstance.Color3 = color
		pathInstance.Thickness = stroke
		pathInstance.Closed = path.closed

		local points: { Path2DControlPoint } = {}
		for _, point in ipairs(path.points) do
			table.insert(points, controlPoint(point))
		end
		pathInstance:SetControlPoints(points)
		pathInstance.Parent = frame
	end

	return frame
end

return Icon
