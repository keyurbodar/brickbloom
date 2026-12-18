--!nonstrict
--!nolint DeprecatedApi
-- Built-in vector icon data and Path2D builder tests.
local T = require("../t")

local rb = require("@lune/roblox")
local env: any = getfenv(1)
env.Color3 = env.Color3 or rb.Color3
env.UDim2 = env.UDim2 or rb.UDim2
local installedControlPoint = env.Path2DControlPoint == nil
if installedControlPoint then
	env.Path2DControlPoint = {
		new = function(position: any, leftTangent: any, rightTangent: any)
			return {
				Position = position,
				LeftTangent = leftTangent,
				RightTangent = rightTangent,
			}
		end,
	}
end

local Icons = require("../../src/OpenUI/components/icons-data")
local Icon = require("../../src/OpenUI/components/icon")

local EXPECTED_NAMES = {
	"coin",
	"gem",
	"sword",
	"shield",
	"heart",
	"star",
	"bolt",
	"clock",
	"check",
	"close",
	"plus",
	"minus",
	"chevron_left",
	"chevron_right",
	"chevron_down",
	"lock",
	"gift",
	"scroll",
	"hammer",
	"bag",
	"trophy",
	"gear",
	"info",
	"warning",
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function makeFactory()
	local created: { any } = {}
	local factory = function(className: string): any
		local inst: any = {
			ClassName = className,
			children = {},
			controlPoints = {},
		}
		setmetatable(inst, {
			__newindex = function(self: any, key: string, value: any)
				rawset(self, key, value)
				if key == "Parent" and value ~= nil and value.children ~= nil then
					table.insert(value.children, self)
				end
			end,
		})
		function inst:SetControlPoints(points: { any })
			self.controlPoints = points
		end
		table.insert(created, inst)
		return inst
	end
	return factory, created
end

local function close(actual: number, expected: number, label: string)
	if math.abs(actual - expected) > 1e-6 then
		error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
	end
end

return function(it)
	it("defines all 24 named icons with unique names", function()
		local names = Icon.names()
		T.eq(#names, #EXPECTED_NAMES, "icon count")
		local expected = { table.unpack(EXPECTED_NAMES) }
		table.sort(expected)
		T.eq(names, expected, "sorted icon names")

		local seen: { [string]: boolean } = {}
		for _, name in ipairs(names) do
			T.ok(not seen[name], "duplicate icon name: " .. name)
			seen[name] = true
			T.ok(Icons[name] ~= nil, "data exists for " .. name)
		end
	end)

	it("every icon has at least one path with in-bounds points and finite tangents", function()
		for _, name in ipairs(Icon.names()) do
			local icon = Icons[name]
			T.ok(#icon >= 1, name .. " has at least one path")
			for pathIndex, path in ipairs(icon) do
				local label = name .. " path " .. tostring(pathIndex)
				T.ok(type(path.closed) == "boolean", label .. " closed is boolean")
				T.ok(#path.points >= 2, label .. " has at least two points")
				for pointIndex, point in ipairs(path.points) do
					local pointLabel = label .. " point " .. tostring(pointIndex)
					T.ok(#point == 2 or #point == 4 or #point == 6, pointLabel .. " has 2, 4 or 6 fields")
					T.ok(isFinite(point[1]) and isFinite(point[2]), pointLabel .. " coordinates finite")
					T.ok(
						point[1] >= 0 and point[1] <= 24 and point[2] >= 0 and point[2] <= 24,
						pointLabel .. " within 0..24"
					)
					for field = 3, #point do
						T.ok(
							isFinite(point[field]),
							pointLabel .. " tangent field " .. tostring(field) .. " finite"
						)
					end
				end
			end
		end
	end)

	it("Icon.build creates a transparent Frame with one scaled Path2D per path", function()
		local color = Color3.fromRGB(255, 200, 40)
		for _, name in ipairs(Icon.names()) do
			local icon = Icons[name]
			local factory, created = makeFactory()
			local frame = Icon.build(name, 48, color, 3, factory)
			T.ok(frame ~= nil, name .. " builds a frame")
			T.eq(frame.ClassName, "Frame", name .. " frame class")
			T.eq(frame.BackgroundTransparency, 1, name .. " transparent")
			T.eq(frame.BorderSizePixel, 0, name .. " no border")
			T.ok(frame.Size ~= nil, name .. " has size")
			T.eq(#created, 1 + #icon, name .. " instance count")
			T.eq(#frame.children, #icon, name .. " path child count")

			for pathIndex, path in ipairs(icon) do
				local child = frame.children[pathIndex]
				T.eq(child.ClassName, "Path2D", name .. " path class")
				T.ok(child.Parent == frame, name .. " path parent")
				T.eq(child.Color3, color, name .. " path color")
				T.eq(child.Thickness, 3, name .. " path thickness override")
				T.eq(child.Closed, path.closed, name .. " path closed")
				T.eq(#child.controlPoints, #path.points, name .. " control point count")

				for pointIndex, point in ipairs(path.points) do
					local cp = child.controlPoints[pointIndex]
					local label = name .. " p" .. tostring(pathIndex) .. "." .. tostring(pointIndex)
					close(cp.Position.X.Scale, point[1] / 24, label .. " x")
					close(cp.Position.Y.Scale, point[2] / 24, label .. " y")
					close(cp.Position.X.Offset, 0, label .. " x offset")
					close(cp.Position.Y.Offset, 0, label .. " y offset")
					close(cp.LeftTangent.X.Scale, (point[3] or 0) / 24, label .. " inX")
					close(cp.LeftTangent.Y.Scale, (point[4] or 0) / 24, label .. " inY")
					close(cp.RightTangent.X.Scale, (point[5] or 0) / 24, label .. " outX")
					close(cp.RightTangent.Y.Scale, (point[6] or 0) / 24, label .. " outY")
				end
			end
		end
	end)

	it(
		"Icon.build scales default stroke with size, accepts thickness, and returns nil for unknown names",
		function()
			local color = Color3.fromRGB(20, 20, 20)
			local factory, created = makeFactory()
			local frame = Icon.build("minus", 48, color, nil, factory)
			T.ok(frame ~= nil, "minus builds")
			T.eq(frame.children[1].Thickness, 4, "default thickness is 2 * size / 24")

			local smallFactory, _ = makeFactory()
			local small = Icon.build("minus", 12, color, nil, smallFactory)
			T.eq(small.children[1].Thickness, 1, "default thickness scales down")

			local unknownFactory, unknownCreated = makeFactory()
			T.eq(
				Icon.build("does_not_exist", 24, color, nil, unknownFactory),
				nil,
				"unknown icon returns nil"
			)
			T.eq(#unknownCreated, 0, "unknown icon creates nothing")
			T.eq(#created, 2, "factory created frame and path")
		end
	)

	-- Later specs render icons against the mock, which has no Path2D geometry.
	it("removes the Path2DControlPoint stand-in", function()
		if installedControlPoint then
			env.Path2DControlPoint = nil
		end
	end)
end
