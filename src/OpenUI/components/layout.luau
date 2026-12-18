--!strict
-- How much room a component really has. Components measure against the width the answer's
-- content gets inside the panel, never the screen: the panel is a ~400px side sheet on
-- desktop and nearly full width on phones.
--
-- Width comes from, in order:
--   1. ctx.scope.contentWidth  — set by containers for their children (Card, Grid cells...)
--   2. ctx.platform.contentWidth — set by the host that owns the panel (PanelHost:contentWidth())
--   3. the viewport, through the same sheet rule PanelHost uses, minus the root Panel's chrome

local Layout = {}

-- Keep in step with render/panel-host.luau _layout.
local SIDE_MIN_WIDTH = 360
local SIDE_MAX_WIDTH = 440
local SIDE_SCALE = 0.28
local BOTTOM_WIDTH_MARGIN = 12
local NARROW_WIDTH = 700

local DEFAULT_VIEWPORT_X = 1280
local MIN_CONTENT_WIDTH = 160

local function readNumber(value: any, keys: { string }): number?
	if value == nil then
		return nil
	end
	for _, key in keys do
		local ok, result = pcall(function()
			return value[key]
		end)
		if ok and type(result) == "number" and result == result and result > 0 and result < math.huge then
			return result
		end
	end
	return nil
end

function Layout.viewportWidth(ctx: any): number
	local platform = if type(ctx) == "table" then ctx.platform else nil
	local viewport = if type(platform) == "table" then platform.viewport else nil
	return readNumber(viewport, { "X", "x", "width" }) or DEFAULT_VIEWPORT_X
end

-- True when the answer sits in the phone-style bottom sheet.
function Layout.isNarrow(ctx: any): boolean
	local platform = if type(ctx) == "table" then ctx.platform else nil
	local touch = type(platform) == "table" and platform.touch == true
	return touch or Layout.viewportWidth(ctx) < NARROW_WIDTH
end

-- Outer width of the sheet the answer is shown in.
function Layout.sheetWidth(ctx: any): number
	local viewportX = Layout.viewportWidth(ctx)
	if Layout.isNarrow(ctx) then
		return math.max(MIN_CONTENT_WIDTH, viewportX - BOTTOM_WIDTH_MARGIN)
	end
	return math.clamp(viewportX * SIDE_SCALE, SIDE_MIN_WIDTH, SIDE_MAX_WIDTH)
end

-- Width available to a component at this point in the tree, in pixels.
function Layout.contentWidth(ctx: any, theme: any): number
	local scope = if type(ctx) == "table" then ctx.scope else nil
	local scoped = if type(scope) == "table" then readNumber(scope, { "contentWidth" }) else nil
	if scoped ~= nil then
		return math.max(64, scoped)
	end
	local platform = if type(ctx) == "table" then ctx.platform else nil
	local hosted = if type(platform) == "table" then readNumber(platform, { "contentWidth" }) else nil
	local outer = hosted or Layout.sheetWidth(ctx)
	-- The root Panel's padding on both sides and the scroll bar gutter.
	local chrome = theme.space.lg * 2 + theme.space.sm
	return math.max(MIN_CONTENT_WIDTH, math.floor(outer - chrome))
end

-- A scope for children laid out inside `width` pixels, keeping the rest of the parent scope.
function Layout.scopeWithWidth(ctx: any, width: number): { [string]: any }
	local scope: { [string]: any } = {}
	if type(ctx) == "table" and type(ctx.scope) == "table" then
		for key, value in ctx.scope do
			scope[key] = value
		end
	end
	scope.contentWidth = math.max(MIN_CONTENT_WIDTH, math.floor(width))
	return scope
end

return Layout
