--!nonstrict
-- Contrast stress report: renders every component (all 38) on every theme preset and on
-- three themes derived from synthetic game GUIs via Themes.fromGui, then measures WCAG
-- contrast on the actual rendered Instances and writes build/stress/contrast.md.
--
-- Report only: this spec asserts nothing about contrast.

local fs = require("@lune/fs")
local Contrast = require("./support/contrast")

local R = Contrast.R
local Themes = Contrast.Themes
local el = Contrast.element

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

local function action(name: string, message: string?): any
	return { type = "action", name = name, message = message or name }
end

local CASES = {
	{
		id = "Panel",
		component = "Panel",
		props = {
			title = "Ironforge Arms",
			subtitle = "Quality steel for every adventurer",
			icon = "⚔️",
			tone = "neutral",
			children = { el("Text", { text = "Quality steel for every adventurer." }) },
		},
	},
	{
		id = "Stack",
		component = "Stack",
		props = {
			direction = "column",
			children = {
				el("Text", { text = "Stacked copy" }),
				el("Divider", {}),
				el("Text", { text = "More stacked copy", size = "sm" }),
			},
		},
	},
	{
		id = "Card",
		component = "Card",
		props = {
			title = "Trade Offer",
			children = {
				el("Text", { text = "AshenFox offers a Gilded Sabre for your Iron Shortsword." }),
			},
		},
	},
	{
		id = "Grid",
		component = "Grid",
		props = {
			columns = 2,
			children = {
				el("Metric", { label = "Power", value = 348, tone = "epic" }),
				el("Metric", { label = "Speed", value = 82, tone = "success" }),
			},
		},
	},
	{
		id = "Tabs",
		component = "Tabs",
		props = {
			tabs = {
				el("Tab", {
					label = "Weapons",
					children = { el("Text", { text = "Weapons tab copy" }) },
				}),
				el("Tab", {
					label = "Potions",
					children = { el("Text", { text = "Potions tab copy" }) },
				}),
			},
		},
	},
	{
		id = "Tab",
		component = "Tab",
		props = {
			label = "Overview",
			children = { el("Text", { text = "Tab content" }) },
		},
	},
	{ id = "Divider", component = "Divider", props = {} },
	{
		id = "Text",
		component = "Text",
		props = {
			text = "Short **bold** body copy with *soft* emphasis.",
			variant = "body",
			size = "md",
		},
	},
	{
		id = "TextToned",
		component = "Text",
		props = { text = "Toned copy", tone = "primary", size = "md" },
	},
	{
		id = "Title",
		component = "Title",
		props = { text = "Forge", subtitle = "Upgrade your gear" },
	},
	{
		id = "Tag",
		component = "Tag",
		props = { text = "Rare item", tone = "rare" },
	},
	{
		id = "TagLegendary",
		component = "Tag",
		props = { text = "Legendary", tone = "legendary" },
	},
	{
		id = "Callout",
		component = "Callout",
		props = {
			text = "Limited mythic skins are available in the festival shop until the timer runs out.",
			tone = "info",
			title = "Starlight Festival",
		},
	},
	{
		id = "CalloutWarning",
		component = "Callout",
		props = {
			text = "Choose a landing spot before the timer runs out.",
			tone = "warning",
			title = "Voting open",
		},
	},
	{
		id = "Metric",
		component = "Metric",
		props = { label = "Coins", value = 1250, tone = "coins" },
	},
	{
		id = "ItemTile",
		component = "ItemTile",
		props = {
			name = "Gilded Sabre",
			price = 68,
			currency = "coins",
			rarity = "rare",
			image = nil,
			icon = "⚔️",
			action = action("Buy", "Gilded Sabre"),
			owned = false,
			stock = 2,
		},
	},
	{
		id = "Shop",
		component = "Shop",
		props = {
			title = "Swords under 100 coins",
			balance = 245,
			currency = "coins",
			items = {
				el("ItemTile", {
					name = "Iron Shortsword",
					price = 35,
					currency = "coins",
					rarity = "common",
					icon = "⚔️",
					action = action("Buy", "Iron Shortsword"),
					owned = false,
					stock = 4,
				}),
				el("ItemTile", {
					name = "Embersteel Greatsword",
					price = 95,
					currency = "coins",
					rarity = "epic",
					icon = "⚔️",
					action = action("Buy", "Embersteel Greatsword"),
					owned = false,
					stock = 1,
				}),
			},
		},
	},
	{
		id = "Dialogue",
		component = "Dialogue",
		props = {
			speaker = "Elder Maren",
			text = "The mist crept into the valley last night. Will you help us?",
			choices = {
				el("Choice", {
					text = "I'll investigate the mist",
					action = action("AcceptQuest", "mist_in_the_valley"),
				}),
				el("Choice", {
					text = "Tell me more",
					action = action("ToAssistant", "Tell me more about the mist"),
				}),
			},
			portrait = nil,
		},
	},
	{
		id = "Choice",
		component = "Choice",
		props = {
			text = "I'll investigate the mist",
			action = action("AcceptQuest", "mist_in_the_valley"),
		},
	},
	{
		id = "Quest",
		component = "Quest",
		props = {
			title = "Clear the Cinder Caves",
			description = "Drive the ash slimes from the caves beneath Ember Hill.",
			objectives = {
				el("Objective", { text = "Defeat ash slimes", progress = 4, goal = 8 }),
				el("Objective", { text = "Light the three signal torches", done = true }),
			},
			rewards = {
				el("Reward", { icon = "🪙", amount = 120, label = "Coins" }),
				el("Reward", { icon = "💎", amount = 10, label = "Gems" }),
			},
			action = action("AcceptQuest", "clear_the_cinder_caves"),
		},
	},
	{
		id = "Objective",
		component = "Objective",
		props = { text = "Defeat ash slimes", progress = 4, goal = 8 },
	},
	{
		id = "Reward",
		component = "Reward",
		props = { icon = "🪙", amount = 120, label = "Coins" },
	},
	{
		id = "StatBar",
		component = "StatBar",
		props = { label = "Health", value = 240, max = 300, tone = "danger", icon = "❤️" },
	},
	{
		id = "Leaderboard",
		component = "Leaderboard",
		props = {
			title = "Weekly Arena",
			rows = {
				{ rank = 1, name = "NovaBlade", score = 12840, icon = "🥇" },
				{ rank = 2, name = "AshenFox", score = 11720, icon = "🥈" },
				{ rank = 3, name = "MossKnight", score = 10990, icon = "🥉" },
				{ rank = 4, name = "PixelPyre", score = 9870 },
			},
		},
	},
	{
		id = "Confirm",
		component = "Confirm",
		props = {
			title = "Accept trade?",
			text = "This swap is final and both items transfer immediately.",
			confirm = action("Trade", "offer_from_ashen_fox"),
			cancel = action("Cancel"),
		},
	},
	{
		id = "Countdown",
		component = "Countdown",
		props = { seconds = 63840, label = "Festival closes in" },
	},
	{
		id = "Button",
		component = "Button",
		props = { label = "Buy", variant = "primary", action = action("Buy") },
	},
	{
		id = "ButtonSecondary",
		component = "Button",
		props = { label = "Cancel", variant = "secondary", action = action("Cancel") },
	},
	{
		id = "ButtonGhost",
		component = "Button",
		props = { label = "Back", variant = "ghost", action = action("Back") },
	},
	{
		id = "ButtonDanger",
		component = "Button",
		props = { label = "Delete", variant = "danger", action = action("Delete") },
	},
	{
		id = "Buttons",
		component = "Buttons",
		props = {
			buttons = {
				el("Button", {
					label = "Equip",
					variant = "primary",
					action = action("Equip", "gem_pouch"),
				}),
				el("Button", {
					label = "Compare",
					variant = "secondary",
					action = action("ToAssistant", "Compare items"),
				}),
			},
		},
	},
	{
		id = "Form",
		component = "Form",
		props = {
			name = "settings",
			children = {
				el("Toggle", { name = "music", label = "Music", value = true }),
				el("Slider", {
					name = "sensitivity",
					min = 10,
					max = 100,
					step = 5,
					value = 45,
				}),
				el("Input", {
					name = "nickname",
					placeholder = "Enter nickname",
					value = "",
				}),
				el("Button", {
					label = "Save",
					variant = "primary",
					action = action("Save"),
				}),
			},
			submit = action("Save"),
		},
	},
	{
		id = "Input",
		component = "Input",
		props = {
			name = "summary",
			placeholder = "Short summary of the bug",
			value = "",
			rules = { required = true, maxLength = 80 },
		},
	},
	{
		id = "InputFilled",
		component = "Input",
		props = {
			name = "summary",
			placeholder = "Short summary of the bug",
			value = "Buttons are unresponsive",
			rules = { required = true, maxLength = 80 },
		},
	},
	{
		id = "Select",
		component = "Select",
		props = {
			name = "severity",
			value = "low",
			items = {
				el("SelectItem", { value = "low", label = "Low — cosmetic" }),
				el("SelectItem", { value = "medium", label = "Medium — annoying" }),
				el("SelectItem", { value = "high", label = "High — blocks play" }),
			},
		},
		state = { open = true },
	},
	{
		id = "SelectClosed",
		component = "Select",
		props = {
			name = "severity",
			value = "",
			items = {
				el("SelectItem", { value = "low", label = "Low — cosmetic" }),
				el("SelectItem", { value = "medium", label = "Medium — annoying" }),
			},
		},
	},
	{
		id = "SelectItem",
		component = "SelectItem",
		props = { value = "low", label = "Low — cosmetic" },
	},
	{
		id = "Toggle",
		component = "Toggle",
		props = { name = "music", label = "Music", value = true },
	},
	{
		id = "Slider",
		component = "Slider",
		props = { name = "sensitivity", min = 10, max = 100, step = 5, value = 45 },
	},
	{
		id = "Stepper",
		component = "Stepper",
		props = { name = "count", min = 0, max = 3, value = 1 },
	},
	{
		id = "Table",
		component = "Table",
		props = {
			columns = {
				el("Col", { label = "Item", key = "name" }),
				el("Col", { label = "Qty", key = "qty" }),
			},
			rows = {
				{ name = "Iron Sword", qty = 1 },
				{ name = "Health Potion", qty = 12 },
			},
		},
	},
	{
		id = "Col",
		component = "Col",
		props = { label = "Item", data = { "Iron Sword", "Health Potion" } },
	},
	{
		id = "BarChart",
		component = "BarChart",
		props = {
			labels = { "NovaBlade", "AshenFox", "MossKnight" },
			series = {
				el("Series", { name = "Damage dealt", values = { 18420, 15230, 12880 } }),
				el("Series", { name = "Damage taken", values = { 9120, 11340, 14660 } }),
			},
			title = "Damage dealt vs taken",
		},
	},
	{
		id = "LineChart",
		component = "LineChart",
		props = {
			labels = { "Match 1", "Match 2", "Match 3", "Match 4" },
			series = {
				el("Series", { name = "Wins", values = { 2, 4, 3, 6 } }),
				el("Series", { name = "Losses", values = { 3, 1, 2, 1 } }),
			},
			title = "Recent form",
		},
	},
	{
		id = "Series",
		component = "Series",
		props = { name = "Damage dealt", values = { 18420, 15230, 12880 } },
	},
	{
		id = "Progress",
		component = "Progress",
		props = { value = 3, max = 4, label = "Crafting progress" },
	},
}

-- Confirm all 38 library components are represented (Col and Series render nothing on their own).
local COMPONENT_NAMES = {
	"BarChart",
	"Button",
	"Buttons",
	"Callout",
	"Card",
	"Choice",
	"Col",
	"Confirm",
	"Countdown",
	"Dialogue",
	"Divider",
	"Form",
	"Grid",
	"Input",
	"ItemTile",
	"Leaderboard",
	"LineChart",
	"Metric",
	"Objective",
	"Panel",
	"Progress",
	"Quest",
	"Reward",
	"Select",
	"SelectItem",
	"Series",
	"Shop",
	"Slider",
	"Stack",
	"StatBar",
	"Stepper",
	"Table",
	"Tab",
	"Tabs",
	"Tag",
	"Text",
	"Title",
	"Toggle",
}

local function makeSyntheticGui(surfaceRgb: { number }, textRgb: { number }, radius: number): any
	local screen = R.Instance.new("ScreenGui")
	screen.Name = "GameGui"
	local font = R.Font.new(
		"rbxasset://fonts/families/BuilderSans.json",
		R.Enum.FontWeight.Regular,
		R.Enum.FontStyle.Normal
	)
	local surface = R.Color3.fromRGB(surfaceRgb[1], surfaceRgb[2], surfaceRgb[3])
	local textColor = R.Color3.fromRGB(textRgb[1], textRgb[2], textRgb[3])

	local root = R.Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundColor3 = surface
	root.BackgroundTransparency = 0
	root.Size = R.UDim2.new(1, 0, 1, 0)
	root.Parent = screen
	local rootCorner = R.Instance.new("UICorner")
	rootCorner.CornerRadius = R.UDim.new(0, radius)
	rootCorner.Parent = root

	for i = 1, 3 do
		local panel = R.Instance.new("Frame")
		panel.Name = "Panel" .. tostring(i)
		panel.BackgroundColor3 = surface
		panel.BackgroundTransparency = 0
		panel.Size = R.UDim2.new(1, 0, 0, 64)
		panel.Parent = root

		local corner = R.Instance.new("UICorner")
		corner.CornerRadius = R.UDim.new(0, radius)
		corner.Parent = panel

		local label = R.Instance.new("TextLabel")
		label.Name = "Label" .. tostring(i)
		label.BackgroundTransparency = 1
		label.Text = "Game label " .. tostring(i)
		label.TextColor3 = textColor
		label.FontFace = font
		label.Parent = panel
	end

	return screen
end

local function makeGeneratedThemes(): { any }
	local darkNeonGui = makeSyntheticGui({ 10, 12, 24 }, { 0, 255, 230 }, 6)
	local pastelGui = makeSyntheticGui({ 250, 238, 245 }, { 92, 74, 108 }, 18)
	local brownGui = makeSyntheticGui({ 110, 85, 65 }, { 130, 105, 85 }, 10)

	local darkNeon = Themes.fromGui(darkNeonGui)
	darkNeon.name = "fromGui-dark-neon"
	local pastel = Themes.fromGui(pastelGui)
	pastel.name = "fromGui-pastel-light"
	local brown = Themes.fromGui(brownGui)
	brown.name = "fromGui-low-contrast-brown"

	return { darkNeon, pastel, brown }
end

local function themeList(): { any }
	local themes = {
		Themes.clean,
		Themes.fantasy,
		Themes.scifi,
		Themes.cartoon,
	}
	for _, generated in ipairs(makeGeneratedThemes()) do
		table.insert(themes, generated)
	end
	return themes
end

local function resolveTokenValue(theme: any, token: string?): any
	if token == nil then
		return nil
	end
	local colorKey = string.match(token, "^colors%.(.+)$")
	if colorKey ~= nil then
		return theme.color[colorKey]
	end
	local toneName, part = string.match(token, "^tones%.([^.]+)%.(.+)$")
	if toneName ~= nil and part ~= nil then
		local tone = theme.tone[toneName]
		if tone ~= nil then
			return tone[part]
		end
	end
	return nil
end

local function formatRequired(required: number): string
	if required == math.floor(required) then
		return string.format("%d:1", required)
	end
	return string.format("%.1f:1", required)
end

local function countByKind(results: { any }): any
	local counts = {
		text = 0,
		placeholder = 0,
		selection = 0,
		passed = 0,
		failed = 0,
	}
	for _, result in ipairs(results) do
		if result.kind == "text" then
			counts.text += 1
		elseif result.kind == "placeholder" then
			counts.placeholder += 1
		elseif result.kind == "selection" then
			counts.selection += 1
		end
		if result.pass then
			counts.passed += 1
		else
			counts.failed += 1
		end
	end
	return counts
end

local function buildGroups(theme: any, results: { any }): { any }
	local groups: any = {}
	local order: { string } = {}
	for _, result in ipairs(results) do
		if not result.pass then
			local pair = string.format("%s on %s", result.fgToken, result.bgToken)
			local group = groups[pair]
			if group == nil then
				group = {
					theme = theme,
					pair = pair,
					fgLabel = result.fgToken,
					fgTokenKey = result.fgTokenKey,
					bgLabel = result.bgToken,
					count = 0,
					minRatio = math.huge,
					required = 0,
					foregrounds = {},
					backgrounds = {},
					examples = {},
				}
				groups[pair] = group
				table.insert(order, pair)
			end
			group.count += 1
			group.minRatio = math.min(group.minRatio, result.ratio)
			group.required = math.max(group.required, result.required)
			local rawFg = result.rawForeground or result.foreground
			table.insert(group.foregrounds, rawFg)
			table.insert(group.backgrounds, result.background)
			if #group.examples < 3 then
				table.insert(group.examples, string.format("%s / %s", result.component, result.elementPath))
			end
		end
	end
	local list: any = {}
	for _, pair in ipairs(order) do
		local group = groups[pair]
		local rawFg = group.foregrounds[1]
		local suggested = Contrast.suggestColor(rawFg, group.backgrounds, group.required)
		if group.fgTokenKey ~= nil then
			local tokenValue = resolveTokenValue(theme, group.fgTokenKey)
			if tokenValue ~= nil then
				rawFg = tokenValue
				suggested = Contrast.suggestColor(tokenValue, group.backgrounds, group.required)
			end
		end
		group.suggested = suggested
		group.rawForeground = rawFg
		table.insert(list, group)
	end
	table.sort(list, function(a: any, b: any): boolean
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.pair < b.pair
	end)
	return list
end

local function tokenValueText(theme: any, token: string?): string
	local value = resolveTokenValue(theme, token)
	if value ~= nil then
		return string.format("%s (%s)", Contrast.colorHex(value), Contrast.rgbText(value))
	end
	return "?"
end

local function bgTokenValuesText(theme: any, bgLabel: string): string
	local seen: { [string]: boolean } = {}
	local parts: { string } = {}
	local function add(token: string)
		if seen[token] then
			return
		end
		seen[token] = true
		local value = resolveTokenValue(theme, token)
		if value ~= nil then
			table.insert(parts, token .. " = " .. tokenValueText(theme, token))
		end
	end
	for token in string.gmatch(bgLabel, "colors%.[%w_]+") do
		add(token)
	end
	for token in string.gmatch(bgLabel, "tones%.[%w_]+%.[%w_]+") do
		add(token)
	end
	if #parts == 0 then
		return ""
	end
	return "; bg tokens: " .. table.concat(parts, ", ")
end

local function writeReport(themes: { any }, resultsByTheme: any, countsByTheme: any): string
	local lines: { string } = {}
	local function add(line: string?)
		table.insert(lines, line or "")
	end

	add("# Contrast stress report")
	add()
	add("Generated by `tests/stress/contrast.spec.luau` from rendered Roblox Instances")
	add("(all 38 components per theme, including focus/selection highlights).")
	add(
		"WCAG 2.1 relative luminance; thresholds: 4.5:1 for normal text, 3:1 for large (>=18px) or bold (>=14px) text, 3:1 for TextBox placeholders, 3:1 for SelectionImageObject highlights."
	)
	add(
		"Effective backgrounds are computed by walking ancestors and alpha-compositing `BackgroundColor3` with `(1 - BackgroundTransparency)` over the parent."
	)
	add()
	add("## Counts per theme")
	add()
	add("| Theme | Text | Placeholder | Selection | Passed | Failed |")
	add("| --- | ---: | ---: | ---: | ---: | ---: |")
	local totalPassed, totalFailed = 0, 0
	for _, theme in ipairs(themes) do
		local counts = countsByTheme[theme.name]
		totalPassed += counts.passed
		totalFailed += counts.failed
		add(
			string.format(
				"| %s | %d | %d | %d | %d | %d |",
				theme.name,
				counts.text,
				counts.placeholder,
				counts.selection,
				counts.passed,
				counts.failed
			)
		)
	end
	add(string.format("| **Total** |  |  |  | **%d** | **%d** |", totalPassed, totalFailed))
	add()
	add("## Failing pairs grouped by theme token")
	add()

	for _, theme in ipairs(themes) do
		local results = resultsByTheme[theme.name] or {}
		local groups = buildGroups(theme, results)
		add("### " .. theme.name)
		add()
		if #groups == 0 then
			add("No failing pairs.")
			add()
		else
			for _, group in ipairs(groups) do
				local fgValueText = tokenValueText(theme, group.fgTokenKey)
				local detail = ""
				if group.fgTokenKey ~= nil then
					detail ..= "fg " .. group.fgTokenKey .. " = " .. fgValueText
				else
					detail ..= "fg = " .. Contrast.colorHex(group.rawForeground) .. " " .. Contrast.rgbText(
						group.rawForeground
					)
				end
				detail ..= "; bg " .. group.bgLabel .. bgTokenValuesText(theme, group.bgLabel)
				local suggested = group.suggested
				local isSelection = string.find(group.fgLabel, "(selection)", 1, true) ~= nil
				local replacementName = if isSelection
					then "selection highlight"
					elseif group.fgTokenKey ~= nil then group.fgTokenKey
					else "foreground"
				add(
					string.format(
						"- `%s` = %.2f:1 (required %s, %d element%s) — %s; suggested replacement %s = %s %s",
						group.pair,
						group.minRatio,
						formatRequired(group.required),
						group.count,
						if group.count == 1 then "" else "s",
						detail,
						replacementName,
						Contrast.colorHex(suggested),
						Contrast.rgbText(suggested)
					)
				)
			end
			add()
		end
	end

	add("## Measurements")
	add()
	add("| Theme | Component | Kind | Element path | Ratio | Required | Result | Pair |")
	add("| --- | --- | --- | --- | ---: | ---: | --- | --- |")
	for _, theme in ipairs(themes) do
		for _, result in ipairs(resultsByTheme[theme.name] or {}) do
			local path = string.gsub(result.elementPath, "|", "\\|")
			local status = if result.pass then "PASS" else "FAIL"
			add(
				string.format(
					"| %s | %s | %s | `%s` | %.2f:1 | %s | %s | %s on %s |",
					theme.name,
					result.component,
					result.kind,
					path,
					result.ratio,
					formatRequired(result.required),
					status,
					result.fgToken,
					result.bgToken
				)
			)
		end
	end
	add()

	return table.concat(lines, "\n")
end

return function(it)
	it("writes build/stress/contrast.md with measured contrast for every theme", function()
		local themes = themeList()
		local resultsByTheme: any = {}
		local countsByTheme: any = {}

		for _, theme in ipairs(themes) do
			local screenGui, root = Contrast.newSurface(theme)
			local mounts: any = {}
			for _, case in ipairs(CASES) do
				local mount = Contrast.renderCase(theme, screenGui, root, case)
				table.insert(mounts, mount)
			end

			local navHandle = Contrast.attachNavigation(root, theme)
			local tokens = Contrast.tokenMap(theme)
			local results: any = {}
			for _, mount in ipairs(mounts) do
				local measured = Contrast.measureStage(mount, theme, tokens)
				for _, result in ipairs(measured) do
					table.insert(results, result)
				end
			end
			if navHandle ~= nil and type(navHandle.destroy) == "function" then
				pcall(navHandle.destroy)
			end

			resultsByTheme[theme.name] = results
			local counts = countByKind(results)
			countsByTheme[theme.name] = counts
			print(
				string.format(
					"[contrast] %-28s text=%d placeholder=%d selection=%d pass=%d fail=%d",
					theme.name,
					counts.text,
					counts.placeholder,
					counts.selection,
					counts.passed,
					counts.failed
				)
			)

			pcall(function()
				screenGui:Destroy()
			end)
		end

		local report = writeReport(themes, resultsByTheme, countsByTheme)
		if not fs.isDir("build/stress") then
			fs.writeDir("build/stress")
		end
		fs.writeFile("build/stress/contrast.md", report .. "\n")
		print("[contrast] wrote build/stress/contrast.md")

		-- Every preset and every game-derived theme must keep text, placeholders and the focus
		-- ring readable; see build/stress/contrast.md for the failing pairs if this trips.
		for _, theme in themes do
			local counts = countsByTheme[theme.name]
			if counts.failed > 0 then
				error(
					string.format(
						"%s has %d contrast failures (see build/stress/contrast.md)",
						theme.name,
						counts.failed
					)
				)
			end
		end
	end)

	it("restores the globals it replaced", function()
		Contrast.restoreGlobals()
	end)
end
