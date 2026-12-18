--!strict
-- Small construction helpers shared by the built-in theme presets.

local Util = {}

function Util.font(family: string, weight: any, style: any?): Font
	return Font.new("rbxasset://fonts/families/" .. family .. ".json", weight, style or Enum.FontStyle.Normal)
end

function Util.rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

function Util.sheen(top: Color3, bottom: Color3): ColorSequence
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, top),
		ColorSequenceKeypoint.new(1, bottom),
	})
end

function Util.motion(popTime: number?): { fast: TweenInfo, base: TweenInfo, pop: TweenInfo }
	return {
		fast = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		base = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		pop = TweenInfo.new(popTime or 0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
	}
end

function Util.sounds(): { click: string, open: string, success: string, error: string }
	return {
		click = "rbxassetid://6895079853",
		open = "rbxassetid://6895079855",
		success = "rbxassetid://6895079857",
		error = "rbxassetid://6895079859",
	}
end

return Util
