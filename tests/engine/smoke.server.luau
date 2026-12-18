--!strict
-- Engine smoke test: verifies that GUI layout (AutomaticSize + UIListLayout)
-- computes inside a Luau Execution task, and reports whether it is Studio.
local RunService = game:GetService("RunService")

local gui = Instance.new("ScreenGui")
gui.Name = "OpenUISmoke"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true

local parentName = "None"
local parentOk, parentErr = pcall(function()
	local coreGui = game:GetService("CoreGui")
	gui.Parent = coreGui
end)
if parentOk then
	parentName = "CoreGui"
else
	local starterGui = game:GetService("StarterGui")
	gui.Parent = starterGui
	parentName = "StarterGui"
end

local frame = Instance.new("Frame")
frame.Name = "Root"
frame.Size = UDim2.fromOffset(0, 0)
frame.AutomaticSize = Enum.AutomaticSize.XY
frame.BackgroundColor3 = Color3.fromRGB(24, 24, 27)
frame.Parent = gui

local layout = Instance.new("UIListLayout")
layout.Name = "Layout"
layout.FillDirection = Enum.FillDirection.Vertical
layout.Padding = UDim.new(0, 4)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = frame

local label = Instance.new("TextLabel")
label.Name = "Title"
label.LayoutOrder = 1
label.Size = UDim2.fromOffset(0, 0)
label.AutomaticSize = Enum.AutomaticSize.XY
label.Text = "Hello OpenUI"
label.Font = Enum.Font.SourceSans
label.TextSize = 20
label.BackgroundTransparency = 1
label.Parent = frame

-- Let the engine run a frame so layout can resolve.
task.wait(0.1)

local function sizePair(v: Vector2): { number }
	return { v.X, v.Y }
end

local checks = {
	isStudio = RunService:IsStudio(),
	guiParent = parentName,
	guiParentError = if not parentOk then tostring(parentErr) else nil,
	frameAbsoluteSize = sizePair(frame.AbsoluteSize),
	frameAbsolutePosition = sizePair(frame.AbsolutePosition),
	labelAbsoluteSize = sizePair(label.AbsoluteSize),
	labelAbsolutePosition = sizePair(label.AbsolutePosition),
	labelTextBounds = sizePair(label.TextBounds),
	layoutAbsoluteContentSize = sizePair(layout.AbsoluteContentSize),
}

print("[smoke] isStudio=" .. tostring(checks.isStudio))
print("[smoke] frame.AbsoluteSize=" .. frame.AbsoluteSize.X .. "x" .. frame.AbsoluteSize.Y)
print("[smoke] label.AbsoluteSize=" .. label.AbsoluteSize.X .. "x" .. label.AbsoluteSize.Y)
print(
	"[smoke] layout.AbsoluteContentSize="
		.. layout.AbsoluteContentSize.X
		.. "x"
		.. layout.AbsoluteContentSize.Y
)

gui:Destroy()

return {
	ok = true,
	checks = checks,
}
