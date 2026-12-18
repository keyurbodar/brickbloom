--!strict
-- WCAG 2.1 contrast for Color3 values, used to keep theme colours readable on the surfaces they
-- actually land on (presets, game-derived themes and per-component accents alike).

local Contrast = {}

local function channel(c: number): number
	if c <= 0.03928 then
		return c / 12.92
	end
	return ((c + 0.055) / 1.055) ^ 2.4
end

function Contrast.luminance(color: Color3): number
	return 0.2126 * channel(color.R) + 0.7152 * channel(color.G) + 0.0722 * channel(color.B)
end

function Contrast.ratio(a: Color3, b: Color3): number
	local la = Contrast.luminance(a)
	local lb = Contrast.luminance(b)
	local hi = math.max(la, lb)
	local lo = math.min(la, lb)
	return (hi + 0.05) / (lo + 0.05)
end

-- `top` drawn at `alpha` opacity over `bottom`.
function Contrast.over(top: Color3, alpha: number, bottom: Color3): Color3
	return Color3.new(
		top.R * alpha + bottom.R * (1 - alpha),
		top.G * alpha + bottom.G * (1 - alpha),
		top.B * alpha + bottom.B * (1 - alpha)
	)
end

-- The first candidate that reaches `minimum` against `background`, else the candidate with the
-- best contrast.
function Contrast.pick(candidates: { Color3 }, background: Color3, minimum: number): Color3?
	local best: Color3? = nil
	local bestRatio = -1
	for _, color in ipairs(candidates) do
		local ratio = Contrast.ratio(color, background)
		if ratio >= minimum then
			return color
		end
		if ratio > bestRatio then
			best, bestRatio = color, ratio
		end
	end
	return best
end

-- `color` moved toward white or black (whichever reads better on `background`) just far enough
-- to reach `minimum`. Keeps the hue family of game-supplied colours instead of replacing them.
function Contrast.ensure(color: Color3, background: Color3, minimum: number): Color3
	if Contrast.ratio(color, background) >= minimum then
		return color
	end
	local white = Color3.new(1, 1, 1)
	local black = Color3.new(0, 0, 0)
	local target = if Contrast.ratio(white, background) >= Contrast.ratio(black, background)
		then white
		else black
	local lo, hi = 0, 1
	for _ = 1, 16 do
		local mid = (lo + hi) / 2
		if Contrast.ratio(Contrast.over(target, mid, color), background) >= minimum then
			hi = mid
		else
			lo = mid
		end
	end
	return Contrast.over(target, hi, color)
end

return Contrast
