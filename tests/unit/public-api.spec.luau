--!nonstrict
-- Public entry point: every supported module is re-exported from src/OpenUI/init.luau.

local rb: any = require("@lune/roblox")

-- Install Roblox datatypes before loading the entry point (themes and components use them at load time).
local env: any = getfenv(0)
local function install(name: string, value: any)
	if rawget(env, name) == nil then
		rawset(env, name, value)
	end
end
install("Color3", rb.Color3)
install("Font", rb.Font)
install("Enum", rb.Enum)
install("UDim2", rb.UDim2)
install("UDim", rb.UDim)
install("Vector2", rb.Vector2)
install("Vector3", rb.Vector3)
install("ColorSequence", rb.ColorSequence)
install("ColorSequenceKeypoint", rb.ColorSequenceKeypoint)
install("Rect", rb.Rect)
install("NumberSequence", rb.NumberSequence)
install("NumberSequenceKeypoint", rb.NumberSequenceKeypoint)
install("TweenInfo", rb.TweenInfo)
if rawget(env, "TweenInfo") == nil then
	rawset(env, "TweenInfo", {
		new = function(
			time: number?,
			easingStyle: any?,
			easingDirection: any?,
			repeatCount: number?,
			reverses: boolean?,
			delayTime: number?
		): any
			return {
				Time = time or 0,
				EasingStyle = easingStyle,
				EasingDirection = easingDirection,
				RepeatCount = repeatCount or 0,
				Reverses = reverses or false,
				DelayTime = delayTime or 0,
			}
		end,
	})
end

local T = require("../t")
local OpenUI = require("../../src/OpenUI")

local function assertFunction(owner: any, name: string, label: string)
	T.eq(type(owner[name]), "function", label .. "." .. name .. " should be a function")
end

return function(it)
	it("exposes every public module as a table on OpenUI", function()
		T.eq(type(OpenUI), "table")
		for _, name in
			{
				"Session",
				"Themes",
				"Server",
				"Client",
				"Library",
				"library",
				"Components",
				"Assets",
				"Filter",
				"Actions",
				"PanelHost",
				"AskBar",
				"Sound",
				"Locale",
			}
		do
			T.eq(type(OpenUI[name]), "table", "OpenUI." .. name .. " should be a table")
		end
	end)

	it("exposes the existing exports unchanged", function()
		assertFunction(OpenUI.Session, "new", "Session")
		assertFunction(OpenUI.Server, "new", "Server")
		assertFunction(OpenUI.Client, "new", "Client")
		assertFunction(OpenUI.Themes, "make", "Themes")
		assertFunction(OpenUI.Themes, "fromGui", "Themes")
		T.eq(type(OpenUI.Themes.clean), "table")
		T.eq(type(OpenUI.Themes.fantasy), "table")
		T.eq(type(OpenUI.Themes.scifi), "table")
		T.eq(type(OpenUI.Themes.cartoon), "table")
		assertFunction(OpenUI.Library, "createLibrary", "Library")
		assertFunction(OpenUI.library, "toSpec", "library")
		assertFunction(OpenUI.library, "toJSONSchema", "library")
		T.eq(OpenUI.library.root, "Panel")
		T.eq(type(OpenUI.library.components), "table")
		T.ok(OpenUI.Components.library == OpenUI.library, "Components.library should match OpenUI.library")
	end)

	it("exposes each newly re-exported module with its main functions", function()
		assertFunction(OpenUI.Components, "create", "Components")
		T.eq(type(OpenUI.Components.library), "table")

		assertFunction(OpenUI.Assets, "new", "Assets")
		assertFunction(OpenUI.Assets, "fromFolder", "Assets")
		assertFunction(OpenUI.Assets, "isValidImageUrl", "Assets")
		assertFunction(OpenUI.Assets, "resolveModelPath", "Assets")
		local catalog = OpenUI.Assets.new()
		assertFunction(catalog, "register", "catalog")
		assertFunction(catalog, "resolve", "catalog")
		assertFunction(catalog, "resolveImage", "catalog")
		assertFunction(catalog, "resolveModel", "catalog")
		assertFunction(catalog, "toPrompt", "catalog")

		assertFunction(OpenUI.Filter, "program", "Filter")
		assertFunction(OpenUI.Filter, "stream", "Filter")
		assertFunction(OpenUI.Filter, "roblox", "Filter")

		assertFunction(OpenUI.Actions, "new", "Actions")
		local actions = OpenUI.Actions.new({ actions = {} })
		assertFunction(actions, "validate", "actions")
		assertFunction(actions, "prompt", "actions")

		assertFunction(OpenUI.PanelHost, "new", "PanelHost")

		assertFunction(OpenUI.AskBar, "new", "AskBar")
		assertFunction(OpenUI.AskBar, "bindPrompt", "AskBar")
		assertFunction(OpenUI.AskBar, "bindHotkey", "AskBar")

		assertFunction(OpenUI.Sound, "new", "Sound")

		assertFunction(OpenUI.Locale, "forPlayer", "Locale")
	end)

	it("re-exports are the same tables as the underlying modules", function()
		T.ok(OpenUI.Components == require("../../src/OpenUI/components"), "Components identity")
		T.ok(OpenUI.Assets == require("../../src/OpenUI/assets"), "Assets identity")
		T.ok(OpenUI.Filter == require("../../src/OpenUI/transport/filter"), "Filter identity")
		T.ok(OpenUI.Actions == require("../../src/OpenUI/transport/actions"), "Actions identity")
		T.ok(OpenUI.PanelHost == require("../../src/OpenUI/render/panel-host"), "PanelHost identity")
		T.ok(OpenUI.AskBar == require("../../src/OpenUI/render/ask-bar"), "AskBar identity")
		T.ok(OpenUI.Sound == require("../../src/OpenUI/render/sound"), "Sound identity")
		T.ok(OpenUI.Themes == require("../../src/OpenUI/themes"), "Themes identity")
		T.ok(OpenUI.Locale == require("../../src/OpenUI/transport/locale"), "Locale identity")
	end)
end
