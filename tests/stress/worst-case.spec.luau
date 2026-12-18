--!nonstrict
-- Worst-case data stress suite for all 38 Brickbloom components.
--
-- Each component's props schema drives generated cases (long/unbreakable/empty/emoji/
-- Arabic/Japanese strings, extreme/NaN-like numbers, 0/1/60 item arrays, omitted optional
-- props, unknown enum values). Every case renders with the fantasy theme into a 420x640
-- clipping frame and is laid out with the mock Roblox layout engine at 1280x720 and 390x844.
--
-- Findings are collected into build/stress/report.md. The spec only asserts on Lua errors
-- that escaped the error-placeholder boundary.

local fs = require("@lune/fs")

local R = require("../mock/roblox")
local globalEnv = getfenv(0)
-- Mock globals (including game and task) for this spec only; restored by the last test so
-- later specs see the real scheduler again.
local savedGlobals: { [string]: any } = {}
for key, value in R do
	savedGlobals[key] = rawget(globalEnv, key)
	rawset(globalEnv, key, value)
end
local function restoreGlobals()
	for key in R do
		rawset(globalEnv, key, savedGlobals[key])
	end
end

local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local V = require("../../src/OpenUI/render/vnode")
local Themes = require("../../src/OpenUI/themes")

local THEME = Themes.fantasy
local SPEC = Json.decode(fs.readFile("library/brickbloom.spec.json"))
local SCHEMA = SPEC.schema
local DEFS = SCHEMA["$defs"]

local COMPONENT_NAMES = {
	"Panel",
	"Stack",
	"Card",
	"Grid",
	"Tabs",
	"Tab",
	"Divider",
	"Text",
	"Title",
	"Tag",
	"Callout",
	"Metric",
	"ItemTile",
	"Shop",
	"Dialogue",
	"Choice",
	"Quest",
	"Objective",
	"Reward",
	"StatBar",
	"Leaderboard",
	"Confirm",
	"Countdown",
	"Button",
	"Buttons",
	"Form",
	"Input",
	"Select",
	"SelectItem",
	"Toggle",
	"Slider",
	"Stepper",
	"Table",
	"Col",
	"BarChart",
	"LineChart",
	"Series",
	"Progress",
}

local MODULES = {}
for _, name in ipairs(COMPONENT_NAMES) do
	MODULES[name] = require("../../src/OpenUI/components/" .. name)
end

local VIEWPORTS = {
	{ label = "1280x720", width = 1280, height = 720, touch = false },
	{ label = "390x844", width = 390, height = 844, touch = true },
}

local FRAME_WIDTH = 420
local FRAME_HEIGHT = 640

local LOREM =
	"lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua "

local function repeatTo(text: string, length: number): string
	local out = ""
	while #out < length do
		out ..= text
	end
	return string.sub(out, 1, length)
end

local function repeatN(text: string, count: number): string
	local parts = {}
	for _ = 1, count do
		table.insert(parts, text)
	end
	return table.concat(parts)
end

local TEXT_VARIANTS = {
	{
		name = "long_text",
		value = repeatTo(LOREM, 200),
	},
	{
		name = "unbreakable",
		value = string.rep("a", 68) .. "@example.com",
	},
	{
		name = "one_char",
		value = "x",
	},
	{
		name = "empty_string",
		value = "",
	},
	{
		name = "emoji_heavy",
		value = repeatN("🔥⚔️🛡️", 10),
	},
	{
		name = "arabic",
		value = repeatN(
			"مرحبا بالعالم هذا نص عربي طويل جدا للاختبار ",
			4
		),
	},
	{
		name = "japanese",
		value = repeatN("こんにちは世界、これは長い日本語のテキストです。", 4),
	},
}

local NUMBER_VARIANTS = {
	{ name = "number_zero", value = 0 },
	{ name = "number_negative", value = -1 },
	{ name = "number_1e12", value = 1e12 },
	{ name = "number_tiny", value = 0.000001 },
	{ name = "number_nan_string", value = "NaN" },
	{ name = "number_infinity_string", value = "Infinity" },
}

local function refName(schema: any): string?
	if schema == nil then
		return nil
	end
	local ref = schema["$ref"]
	if type(ref) ~= "string" then
		return nil
	end
	local prefix = "#/$defs/"
	if string.sub(ref, 1, #prefix) == prefix then
		return string.sub(ref, #prefix + 1)
	end
	return nil
end

local function defFor(compName: string): any
	return DEFS[compName] or { properties = {} }
end

local function propSchema(compName: string, propName: string): any
	local def = defFor(compName)
	local props = def.properties or {}
	return props[propName]
end

local function isRequired(schema: any, propName: string): boolean
	local required = schema.required
	if type(required) ~= "table" then
		return false
	end
	for _, name in ipairs(required) do
		if name == propName then
			return true
		end
	end
	return false
end

local function isFreeString(schema: any): boolean
	return schema ~= nil and schema.type == "string" and schema.enum == nil
end

local function isNumberSchema(schema: any): boolean
	return schema ~= nil and schema.type == "number"
end

local function isEnumSchema(schema: any): boolean
	return schema ~= nil and schema.enum ~= nil
end

local function preferredEnum(compName: string, propName: string, values: any): string
	local preferred: { [string]: string } = {
		variant = if compName == "Text" then "body" else "primary",
		size = "md",
		tone = "primary",
		color = "gray",
		currency = "coins",
		rarity = "rare",
		direction = "column",
	}
	local wanted = preferred[propName]
	if wanted ~= nil then
		for _, item in ipairs(values) do
			if item == wanted then
				return wanted
			end
		end
	end
	return tostring(values[1])
end

local function defaultNumber(compName: string, propName: string): number
	if propName == "min" then
		return 0
	elseif propName == "max" then
		return if compName == "Stepper" then 10 else 100
	elseif propName == "step" then
		return 1
	elseif propName == "value" then
		if compName == "Metric" then
			return 1250
		elseif compName == "Progress" then
			return 40
		elseif compName == "StatBar" then
			return 50
		elseif compName == "Slider" then
			return 50
		elseif compName == "Stepper" then
			return 3
		end
		return 10
	elseif propName == "seconds" then
		return 90
	elseif propName == "price" then
		return 100
	elseif propName == "stock" then
		return 5
	elseif propName == "balance" then
		return 500
	elseif propName == "amount" then
		return 10
	elseif propName == "progress" then
		return 1
	elseif propName == "goal" then
		return 3
	elseif propName == "rank" then
		return 1
	elseif propName == "score" then
		return 100
	elseif propName == "columns" then
		return 2
	end
	return 1
end

local function defaultString(compName: string, propName: string): string
	if propName == "icon" then
		return if compName == "Reward" then "🪙" else "⚔️"
	elseif propName == "image" then
		return "rbxassetid://1234567"
	elseif propName == "portrait" then
		return "rbxassetid://7654321"
	elseif propName == "placeholder" then
		return "Enter text"
	elseif propName == "title" then
		return "Sample Title"
	elseif propName == "label" then
		return "Sample Label"
	elseif propName == "speaker" then
		return "Elder"
	elseif propName == "description" then
		return "A short quest description for testing."
	elseif propName == "subtitle" then
		return "A supporting line"
	elseif propName == "text" then
		return "Sample text with a few words"
	elseif propName == "name" then
		if compName == "Input" or compName == "Toggle" or compName == "Slider" or compName == "Stepper" then
			return "field_name"
		elseif compName == "Select" then
			return "choice"
		end
		return "Sample Name"
	elseif propName == "value" then
		return "initial"
	end
	return "Sample " .. propName
end

local function defaultBoolean(_compName: string, _propName: string): boolean
	return false
end

-- Placeholder filled in after buildArrayItem is defined.
local buildArrayItem: any

local function buildValue(compName: string, propName: string, schema: any, mode: string, ctx: any?): any
	ctx = ctx or {}
	if schema == nil then
		if propName == "action" or propName == "confirm" or propName == "cancel" or propName == "submit" then
			return "@ToAssistant"
		elseif propName == "share" then
			return "@CopyToClipboard"
		end
		return nil
	end
	if isEnumSchema(schema) then
		return preferredEnum(compName, propName, schema.enum)
	end
	local kind = schema.type
	if kind == nil then
		local name = refName(schema)
		if name == "ActionExpression" then
			return "@ToAssistant"
		elseif name == "OpenUrl" then
			return "@OpenUrl"
		elseif name == "CopyToClipboard" then
			return "@CopyToClipboard"
		elseif name ~= nil then
			return buildPropsFor(name, mode)
		end
		if schema.anyOf ~= nil then
			return "@CopyToClipboard"
		end
		return nil
	end
	if kind == "string" then
		return defaultString(compName, propName)
	elseif kind == "number" then
		return defaultNumber(compName, propName)
	elseif kind == "boolean" then
		return defaultBoolean(compName, propName)
	elseif kind == "array" then
		local count = 1
		if mode == "minimal" then
			count = 1
		end
		return buildArray(compName, propName, schema, count, mode)
	elseif kind == "object" then
		return buildObjectProps(compName, schema, mode)
	end
	return nil
end

function buildPropsFor(compName: string, mode: string): any
	local def = defFor(compName)
	local properties = def.properties or {}
	local props = {}
	if mode == "minimal" then
		local required = def.required or {}
		for _, propName in ipairs(required) do
			local schema = properties[propName]
			props[propName] = buildValue(compName, propName, schema, mode)
		end
		return props
	end
	for propName, schema in pairs(properties) do
		props[propName] = buildValue(compName, propName, schema, mode)
	end
	return props
end

function buildObjectProps(compName: string, schema: any, mode: string, index: number?): any
	local out = {}
	local properties = schema.properties
	local idx = index or 1
	if compName == "Input" and (properties == nil or next(properties) == nil) then
		return { required = true }
	end
	if type(properties) == "table" and next(properties) ~= nil then
		local keys: { string } = {}
		for key in pairs(properties) do
			table.insert(keys, key)
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			if mode ~= "minimal" or isRequired(schema, key) then
				local value = buildValue(compName, key, properties[key], mode, { index = idx })
				if key == "name" and type(value) == "string" then
					value = "Player " .. tostring(idx)
				end
				out[key] = value
			end
		end
		return out
	end
	out.name = "Row " .. tostring(idx)
	out.score = idx * 10
	return out
end

function buildArray(compName: string, propName: string, schema: any, count: number, mode: string): { any }
	local items = {}
	local itemsSchema = schema.items or {}
	for index = 1, count do
		items[index] = buildArrayItem(compName, propName, itemsSchema, index, mode)
	end
	return items
end

function buildArrayItem(
	compName: string,
	propName: string,
	itemsSchema: any,
	index: number,
	mode: string
): any
	local ref = refName(itemsSchema)
	if ref ~= nil then
		if ref == "Tab" then
			local tabProps = buildPropsFor("Tab", mode)
			if type(tabProps.label) == "string" and countIndexNeeded(index) then
				tabProps.label = tabProps.label .. " " .. tostring(index)
			end
			return { type = "element", typeName = "Tab", props = tabProps }
		elseif ref == "ItemTile" then
			local itemProps = buildPropsFor("ItemTile", mode)
			if type(itemProps.name) == "string" and index > 1 then
				itemProps.name = itemProps.name .. " " .. tostring(index)
			end
			return { type = "element", typeName = "ItemTile", props = itemProps }
		elseif ref == "Choice" then
			local choiceProps = buildPropsFor("Choice", mode)
			if type(choiceProps.text) == "string" and index > 1 then
				choiceProps.text = choiceProps.text .. " " .. tostring(index)
			end
			return { type = "element", typeName = "Choice", props = choiceProps }
		elseif ref == "Objective" then
			local objProps = buildPropsFor("Objective", mode)
			if type(objProps.text) == "string" and index > 1 then
				objProps.text = objProps.text .. " " .. tostring(index)
			end
			return { type = "element", typeName = "Objective", props = objProps }
		elseif ref == "Reward" then
			local rewardProps = buildPropsFor("Reward", mode)
			return { type = "element", typeName = "Reward", props = rewardProps }
		elseif ref == "Button" then
			local buttonProps = buildPropsFor("Button", mode)
			if type(buttonProps.label) == "string" and index > 1 then
				buttonProps.label = buttonProps.label .. " " .. tostring(index)
			end
			return { type = "element", typeName = "Button", props = buttonProps }
		elseif ref == "SelectItem" then
			local selectProps = buildPropsFor("SelectItem", mode)
			if index > 1 then
				selectProps.value = tostring(selectProps.value) .. "_" .. tostring(index)
				selectProps.label = tostring(selectProps.label) .. " " .. tostring(index)
			end
			return { type = "element", typeName = "SelectItem", props = selectProps }
		elseif ref == "Col" then
			local colProps = buildPropsFor("Col", mode)
			if index > 1 then
				colProps.label = tostring(colProps.label) .. " " .. tostring(index)
			end
			return { type = "element", typeName = "Col", props = colProps }
		elseif ref == "Series" then
			local seriesProps = buildPropsFor("Series", mode)
			if index > 1 then
				seriesProps.name = tostring(seriesProps.name) .. " " .. tostring(index)
			end
			return { type = "element", typeName = "Series", props = seriesProps }
		else
			local nestedProps = buildPropsFor(ref, mode)
			return { type = "element", typeName = ref, props = nestedProps }
		end
	end
	if propName == "children" then
		local textProps = buildPropsFor("Text", mode)
		if type(textProps.text) == "string" and index > 1 then
			textProps.text = textProps.text .. " " .. tostring(index)
		end
		return { type = "element", typeName = "Text", props = textProps }
	end
	if propName == "labels" then
		return "Category " .. tostring(index)
	end
	if propName == "rows" then
		if compName == "Leaderboard" then
			return buildObjectProps(compName, itemsSchema, mode, index)
		end
		return { name = "Row " .. tostring(index), score = index * 10 }
	end
	if propName == "values" then
		return 10 + (index - 1) * 5
	end
	if propName == "data" then
		return "Cell " .. tostring(index)
	end
	if itemsSchema.type == "string" then
		return "Item " .. tostring(index)
	elseif itemsSchema.type == "number" then
		return 10 + (index - 1)
	elseif itemsSchema.type == "object" then
		return buildObjectProps(compName, itemsSchema, mode, index)
	end
	return "Item " .. tostring(index)
end

function countIndexNeeded(index: number): boolean
	return index > 1
end

-- Recursive prop mutation for text / number / enum cases, including nested elements.
local mutateProps: any

local function mutatePlainObject(obj: any, schema: any, kind: string, value: any)
	local properties = schema and schema.properties
	if type(properties) == "table" and next(properties) ~= nil then
		local keys: { string } = {}
		for key in pairs(obj) do
			table.insert(keys, key)
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			local fieldSchema = properties[key]
			if fieldSchema ~= nil then
				if kind == "string" and isFreeString(fieldSchema) then
					obj[key] = value
				elseif kind == "number" and isNumberSchema(fieldSchema) then
					obj[key] = value
				elseif kind == "enum" and isEnumSchema(fieldSchema) then
					obj[key] = value
				elseif type(obj[key]) == "table" then
					mutateNested(obj[key], fieldSchema, kind, value)
				end
			end
		end
		return
	end
	local keys: { string } = {}
	for key in pairs(obj) do
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local current = obj[key]
		if kind == "string" and type(current) == "string" then
			obj[key] = value
		elseif kind == "number" and type(current) == "number" then
			obj[key] = value
		elseif type(current) == "table" then
			mutatePlainObject(current, nil, kind, value)
		end
	end
end

function mutateNested(node: any, schema: any, kind: string, value: any)
	local nodeType = type(node)
	if nodeType ~= "table" then
		if kind == "string" and isFreeString(schema) and nodeType == "string" then
			return value
		elseif kind == "number" and isNumberSchema(schema) and nodeType == "number" then
			return value
		end
		return node
	end
	if node.type == "element" then
		if type(node.props) == "table" then
			mutateProps(node.typeName, node.props, kind, value)
		end
		return node
	end
	local itemsSchema = schema and schema.items
	local ref = refName(schema)
	if ref ~= nil then
		local nestedSchema = DEFS[ref] or {}
		if node.type == "element" then
			mutateProps(node.typeName, node.props, kind, value)
		else
			mutatePlainObject(node, nestedSchema, kind, value)
		end
		return node
	end
	local isArray = true
	if schema ~= nil and schema.type ~= nil and schema.type ~= "array" then
		isArray = false
	end
	if isArray then
		for index = 1, #node do
			local child = node[index]
			if type(child) == "table" then
				if child.type == "element" then
					if type(child.props) == "table" then
						mutateProps(child.typeName, child.props, kind, value)
					end
				elseif type(itemsSchema) == "table" and itemsSchema.properties ~= nil then
					mutatePlainObject(child, itemsSchema, kind, value)
				elseif type(itemsSchema) == "table" and itemsSchema.type == "object" then
					mutatePlainObject(child, itemsSchema, kind, value)
				else
					mutatePlainObject(child, nil, kind, value)
				end
			elseif
				kind == "string"
				and (itemsSchema == nil or isFreeString(itemsSchema))
				and type(child) == "string"
			then
				node[index] = value
			elseif
				kind == "number"
				and itemsSchema ~= nil
				and isNumberSchema(itemsSchema)
				and type(child) == "number"
			then
				node[index] = value
			end
		end
		return node
	end
	mutatePlainObject(node, schema, kind, value)
	return node
end

function mutateProps(compName: string, props: any, kind: string, value: any)
	local properties = defFor(compName).properties or {}
	for key, current in pairs(props) do
		local schema = properties[key]
		if schema ~= nil then
			if kind == "string" and isFreeString(schema) then
				props[key] = value
			elseif kind == "number" and isNumberSchema(schema) then
				props[key] = value
			elseif kind == "enum" and isEnumSchema(schema) then
				props[key] = value
			elseif type(current) == "table" then
				props[key] = mutateNested(current, schema, kind, value)
			end
		elseif type(current) == "table" then
			props[key] = mutateNested(current, nil, kind, value)
		end
	end
end

-- Build the list of cases for one component.
local function buildCases(compName: string): { any }
	local cases = {}
	local def = defFor(compName)
	local properties = def.properties or {}

	table.insert(cases, {
		name = "valid_defaults",
		kind = "baseline",
		build = function()
			return buildPropsFor(compName, "full")
		end,
	})
	table.insert(cases, {
		name = "optional_props_omitted",
		kind = "omitted",
		build = function()
			return buildPropsFor(compName, "minimal")
		end,
	})

	for _, variant in ipairs(TEXT_VARIANTS) do
		table.insert(cases, {
			name = variant.name,
			kind = "text",
			build = function()
				local props = buildPropsFor(compName, "full")
				mutateProps(compName, props, "string", variant.value)
				return props
			end,
		})
	end

	for _, variant in ipairs(NUMBER_VARIANTS) do
		table.insert(cases, {
			name = variant.name,
			kind = if variant.name == "number_1e12" then "number_1e12" else "number",
			build = function()
				local props = buildPropsFor(compName, "full")
				mutateProps(compName, props, "number", variant.value)
				return props
			end,
		})
	end

	-- One unknown value for each enum prop (all enum props at once).
	local hasEnum = false
	for _, schema in pairs(properties) do
		if isEnumSchema(schema) then
			hasEnum = true
			break
		end
	end
	if hasEnum then
		table.insert(cases, {
			name = "unknown_enum",
			kind = "enum",
			build = function()
				local props = buildPropsFor(compName, "full")
				mutateProps(compName, props, "enum", "bogus_enum_value")
				return props
			end,
		})
	end

	local arrayProps: { { name: string, schema: any } } = {}
	for propName, schema in pairs(properties) do
		if type(schema) == "table" and schema.type == "array" then
			table.insert(arrayProps, { name = propName, schema = schema })
		end
	end
	table.sort(arrayProps, function(a: any, b: any): boolean
		return a.name < b.name
	end)
	for _, item in ipairs(arrayProps) do
		for _, count in ipairs({ 0, 1, 60 }) do
			table.insert(cases, {
				name = string.format("array_%d_%s", count, item.name),
				kind = "array",
				build = function()
					local props = buildPropsFor(compName, "full")
					props[item.name] = buildArray(compName, item.name, item.schema, count, "full")
					return props
				end,
			})
		end
	end

	return cases
end

--------------------------------------------------------------------------------
-- Rendering, materialization and finding collection
--------------------------------------------------------------------------------

local findings: { any } = {}

local function addFinding(
	compName: string,
	caseName: string,
	viewportLabel: string,
	kind: string,
	problem: string,
	path: string
)
	local cleanProblem = tostring(problem)
	local newline = string.find(cleanProblem, "\n", 1, true)
	if newline ~= nil then
		cleanProblem = string.sub(cleanProblem, 1, newline - 1)
	end
	local trace = string.find(cleanProblem, " stack traceback:", 1, true)
	if trace ~= nil then
		cleanProblem = string.sub(cleanProblem, 1, trace - 1)
	end
	if #cleanProblem > 300 then
		cleanProblem = string.sub(cleanProblem, 1, 300) .. "..."
	end
	table.insert(findings, {
		component = compName,
		case = caseName,
		viewport = viewportLabel,
		kind = kind,
		problem = cleanProblem,
		path = path,
	})
end

local function callComponent(typeName: string, props: any, scope: any, env: any): (any, string?)
	local module = MODULES[typeName]
	if module == nil or type(module.component) ~= "function" then
		return nil, "missing component module for " .. tostring(typeName)
	end
	local stateStore: { [string]: any } = {}
	local fieldStore: { [string]: any } = {}
	local triggers: { any } = {}
	local ctx: any = {
		theme = THEME,
		platform = {
			viewport = env.viewportVec,
			touch = env.touch,
			gamepad = false,
		},
		isStreaming = false,
		scope = scope or {},
		formName = if type(scope) == "table" then scope.formName else nil,
		el = { type = "element", typeName = typeName, props = props },
		typeName = typeName,
		statementId = nil,
		_state = stateStore,
		_fields = fieldStore,
		_triggers = triggers,
	}
	function ctx.state(name: string, initial: any): (any, (any) -> ())
		if stateStore[name] == nil then
			stateStore[name] = if initial == nil then Js.null else initial
		end
		local stored = stateStore[name]
		return (if stored == Js.null then nil else stored),
			function(nextValue: any)
				stateStore[name] = if nextValue == nil then Js.null else nextValue
			end
	end
	function ctx.field(name: string, binding: any): any
		local entry = fieldStore[name]
		if entry == nil then
			entry = { value = binding }
			fieldStore[name] = entry
		end
		return {
			name = name,
			value = entry.value,
			isReactive = false,
			setValue = function(value: any)
				entry.value = value
			end,
		}
	end
	function ctx.trigger(label: string, action: any?)
		table.insert(triggers, { label = label, action = action })
	end
	function ctx.render(child: any, childScope: any?): any
		if type(child) == "table" and child.type == "element" then
			return V.element(child, childScope)
		end
		return nil
	end
	function ctx.renderList(list: any, childScope: any?): { any }
		local out = {}
		if type(list) == "table" and list ~= Js.null then
			if list.type == "element" then
				local rendered = ctx.render(list, childScope)
				if rendered ~= nil then
					table.insert(out, rendered)
				end
			else
				for _, child in ipairs(list) do
					local rendered = ctx.render(child, childScope)
					if rendered ~= nil then
						table.insert(out, rendered)
					end
				end
			end
		end
		return out
	end
	local ok, result = pcall(module.component, props, ctx)
	if not ok then
		return nil, tostring(result)
	end
	return result, nil
end

local function pathOf(inst: any, stop: any): string
	local parts: { string } = {}
	local current = inst
	local guard = 0
	while current ~= nil and current ~= stop and guard < 200 do
		guard += 1
		local okName, name = pcall(function()
			return current.Name
		end)
		local okClass, class = pcall(function()
			return current.ClassName
		end)
		local displayName = if okName
				and name ~= nil
				and tostring(name) ~= ""
			then tostring(name)
			else tostring(class)
		table.insert(
			parts,
			1,
			tostring(displayName) .. " [" .. tostring(if okClass then class else "?") .. "]"
		)
		local okParent, parent = pcall(function()
			return current.Parent
		end)
		current = if okParent then parent else nil
	end
	return table.concat(parts, "/")
end

local function createPlaceholder(parent: any, name: string?): any
	local frame = R.Instance.new("Frame")
	frame.Name = name or "ErrorPlaceholder"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromOffset(200, 32)
	frame.Parent = parent
	return frame
end

local mountVNode: any

local function shouldApplyProp(key: any): boolean
	if type(key) ~= "string" then
		return false
	end
	if
		key == "Key"
		or key == "Ref"
		or key == "Enter"
		or key == "Parent"
		or key == "ClassName"
		or key == "AbsoluteSize"
		or key == "AbsolutePosition"
	then
		return false
	end
	if string.sub(key, 1, 1) == "@" then
		return false
	end
	if string.sub(key, 1, 8) == "Changed:" then
		return false
	end
	return true
end

function mountVNode(vnode: any, parent: any, env: any)
	if vnode == nil or type(vnode) ~= "table" then
		return
	end
	if vnode.kind == "element" then
		local el = vnode.el or {}
		local typeName = el.typeName or "?"
		local result, err = callComponent(typeName, el.props or {}, vnode.scope, env)
		if err ~= nil then
			env.handledLuaErrors += 1
			local placeholder = createPlaceholder(parent, "ErrorPlaceholder")
			addFinding(
				env.compName,
				env.caseName,
				env.viewportLabel,
				"lua_error",
				"Lua error handled by error placeholder (" .. tostring(typeName) .. "): " .. tostring(err),
				pathOf(placeholder, env.container)
			)
			return
		end
		if result ~= nil then
			mountVNode(result, parent, env)
		end
		return
	end
	if vnode.kind ~= "host" then
		return
	end
	local className = vnode.class
	local inst = R.Instance.new(className)
	local props = vnode.props or {}
	if props.Name ~= nil then
		local ok, err = pcall(function()
			inst.Name = tostring(props.Name)
		end)
		if not ok then
			env.handledLuaErrors += 1
			addFinding(
				env.compName,
				env.caseName,
				env.viewportLabel,
				"lua_error",
				"Lua error handled by error placeholder setting "
					.. tostring(className)
					.. ".Name: "
					.. tostring(err),
				className
			)
		end
	end
	for key, value in pairs(props) do
		if key ~= "Name" and value ~= nil and shouldApplyProp(key) then
			local ok, err = pcall(function()
				inst[key] = value
			end)
			if not ok then
				env.handledLuaErrors += 1
				addFinding(
					env.compName,
					env.caseName,
					env.viewportLabel,
					"lua_error",
					"Lua error handled by error placeholder setting "
						.. tostring(className)
						.. "."
						.. tostring(key)
						.. ": "
						.. tostring(err),
					pathOf(parent, env.container)
						.. "/"
						.. tostring(props.Name or className)
						.. " ["
						.. tostring(className)
						.. "]"
				)
			end
		end
	end
	inst.Parent = parent
	for _, child in ipairs(vnode.children or {}) do
		mountVNode(child, inst, env)
	end
end

local function isClippingAncestor(inst: any): boolean
	local okClass, className = pcall(function()
		return inst.ClassName
	end)
	if okClass and className == "ScrollingFrame" then
		return true
	end
	local ok, clips = pcall(function()
		return inst.ClipsDescendants
	end)
	return ok and clips == true
end

local function isGuiObject(inst: any): boolean
	local ok, result = pcall(function()
		return inst:IsA("GuiObject")
	end)
	return ok and result == true
end

local function readVector2(inst: any, prop: string): (number?, number?)
	local ok, value = pcall(function()
		return inst[prop]
	end)
	if not ok or value == nil then
		return nil, nil
	end
	local okX, x = pcall(function()
		return value.X
	end)
	local okY, y = pcall(function()
		return value.Y
	end)
	if okX and okY and type(x) == "number" and type(y) == "number" then
		return x, y
	end
	return nil, nil
end

local function formatNum(value: number): string
	if value ~= value then
		return "NaN"
	elseif value == math.huge then
		return "inf"
	elseif value == -math.huge then
		return "-inf"
	end
	return string.format("%.2f", value)
end

local function nearestClippingAncestor(inst: any, stopParent: any): any
	local okParent, parent = pcall(function()
		return inst.Parent
	end)
	local current = if okParent then parent else nil
	local guard = 0
	while current ~= nil and current ~= stopParent and guard < 200 do
		guard += 1
		if isClippingAncestor(current) then
			return current
		end
		local okP, p = pcall(function()
			return current.Parent
		end)
		current = if okP then p else nil
	end
	return nil
end

local function checkTree(container: any, env: any)
	local function walk(inst: any)
		if isGuiObject(inst) then
			local w, h = readVector2(inst, "AbsoluteSize")
			local path = pathOf(inst, env.container)
			if w ~= nil and h ~= nil then
				local bad = false
				local reasons = {}
				if
					w ~= w
					or h ~= h
					or w == math.huge
					or w == -math.huge
					or h == math.huge
					or h == -math.huge
				then
					bad = true
					table.insert(reasons, "non-finite")
				end
				if w < -0.0001 or h < -0.0001 then
					bad = true
					table.insert(reasons, "negative")
				end
				if bad then
					addFinding(
						env.compName,
						env.caseName,
						env.viewportLabel,
						"size",
						string.format(
							"%s AbsoluteSize (w=%s, h=%s)",
							if #reasons > 0 then table.concat(reasons, "+") else "invalid",
							formatNum(w),
							formatNum(h)
						),
						path
					)
				end

				local okClass, className = pcall(function()
					return inst.ClassName
				end)
				if okClass and className == "TextLabel" then
					local okW, wrapped = pcall(function()
						return inst.TextWrapped
					end)
					local okT, truncate = pcall(function()
						return inst.TextTruncate
					end)
					local truncateName = ""
					if okT and truncate ~= nil then
						local okN, n = pcall(function()
							return truncate.Name
						end)
						truncateName = if okN and n ~= nil then tostring(n) else tostring(truncate)
					end
					local isNone = truncateName == ""
						or truncateName == "None"
						or truncateName == "Enum.TextTruncate.None"
					if okW and wrapped ~= true and isNone then
						local okF, fits = pcall(function()
							return inst.TextFits
						end)
						if okF and fits == false then
							local okText, text = pcall(function()
								return inst.Text
							end)
							addFinding(
								env.compName,
								env.caseName,
								env.viewportLabel,
								"text_fits",
								"TextFits=false with TextWrapped=false and TextTruncate=None"
									.. if okText and text ~= nil
										then " (text=" .. string.format(
											"%q",
											string.sub(tostring(text), 1, 60)
										) .. ")"
										else "",
								path
							)
						end
					end
				end
				if env.caseKind == "number_1e12" then
					local okClass2, class2 = pcall(function()
						return inst.ClassName
					end)
					if
						okClass2 and (class2 == "TextLabel" or class2 == "TextButton" or class2 == "TextBox")
					then
						local okText, text = pcall(function()
							return inst.Text
						end)
						if
							okText
							and type(text) == "string"
							and string.match(text, "%d[eE][%+%-]?%d") ~= nil
						then
							addFinding(
								env.compName,
								env.caseName,
								env.viewportLabel,
								"scientific_notation",
								"scientific notation in displayed number: " .. string.format("%q", text),
								path
							)
						end
					end
				end

				local clip = nearestClippingAncestor(inst, env.gui)
				if clip ~= nil then
					local left, top = readVector2(inst, "AbsolutePosition")
					local clipLeft, clipTop = readVector2(clip, "AbsolutePosition")
					local clipW, clipH = readVector2(clip, "AbsoluteSize")
					if left ~= nil and clipLeft ~= nil and clipW ~= nil and w ~= nil then
						local right = left + w
						local clipRight = clipLeft + clipW
						local overLeft = clipLeft - left
						local overRight = right - clipRight
						if overRight > 1.0 or overLeft > 1.0 then
							local parts = {}
							if overRight > 1.0 then
								table.insert(parts, "right by " .. string.format("%.1fpx", overRight))
							end
							if overLeft > 1.0 then
								table.insert(parts, "left by " .. string.format("%.1fpx", overLeft))
							end
							local clipName = "?"
							do
								local okN, n = pcall(function()
									return clip.Name
								end)
								clipName = if okN and n ~= nil then tostring(n) else "?"
							end
							addFinding(
								env.compName,
								env.caseName,
								env.viewportLabel,
								"overflow",
								"extends beyond clipping ancestor '"
									.. clipName
									.. "' ("
									.. table.concat(parts, ", ")
									.. ")",
								path
							)
						end
					end
				end
			end
		end
		local okChildren, children = pcall(function()
			return inst:GetChildren()
		end)
		if okChildren then
			for _, child in ipairs(children) do
				walk(child)
			end
		end
	end
	local okChildren, children = pcall(function()
		return container:GetChildren()
	end)
	if okChildren then
		for _, child in ipairs(children) do
			walk(child)
		end
	end
end

local function renderCase(compName: string, case: any, viewport: any)
	local gui = R.Instance.new("ScreenGui")
	gui.Name = "StressGui"
	local container = R.Instance.new("Frame")
	container.Name = "PanelFrame"
	container.Size = UDim2.fromOffset(FRAME_WIDTH, FRAME_HEIGHT)
	container.Position = UDim2.fromOffset(0, 0)
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.ClipsDescendants = true
	container.Parent = gui

	local env: any = {
		compName = compName,
		caseName = case.name,
		caseKind = case.kind,
		viewportLabel = viewport.label,
		viewportVec = R.Vector2.new(viewport.width, viewport.height),
		touch = viewport.touch,
		container = container,
		gui = gui,
		handledLuaErrors = 0,
	}

	local props = case.build()
	local result, err = callComponent(compName, props, {}, env)
	if err ~= nil then
		env.handledLuaErrors += 1
		local placeholder = createPlaceholder(container, "ErrorPlaceholder")
		addFinding(
			compName,
			case.name,
			viewport.label,
			"lua_error",
			"Lua error handled by error placeholder (" .. compName .. "): " .. tostring(err),
			pathOf(placeholder, container)
		)
	elseif result ~= nil then
		mountVNode(result, container, env)
	end

	R.Mock.layout(gui, env.viewportVec)
	checkTree(container, env)
	return env.handledLuaErrors
end

--------------------------------------------------------------------------------
-- Report writing
--------------------------------------------------------------------------------

local function ensureDir(path: string)
	local current = ""
	for part in string.gmatch(path, "[^/]+") do
		if current == "" then
			current = part
		else
			current = current .. "/" .. part
		end
		if not fs.isDir(current) then
			fs.writeDir(current)
		end
	end
end

local function mdCell(text: any): string
	local out = tostring(text)
	out = string.gsub(out, "|", "\\|")
	out = string.gsub(out, "\r", "")
	out = string.gsub(out, "\n", " ")
	return out
end

local function writeReport(stats: any)
	ensureDir("build/stress")
	local lines: { string } = {}
	table.insert(lines, "# Brickbloom worst-case stress report")
	table.insert(lines, "")
	table.insert(lines, "Generated by `tests/stress/worst-case.spec.luau`.")
	table.insert(lines, "")
	table.insert(lines, "## Summary")
	table.insert(lines, "")
	table.insert(lines, string.format("- Components: %d", stats.components))
	table.insert(lines, string.format("- Cases: %d", stats.cases))
	table.insert(lines, string.format("- Renders (layout runs): %d", stats.renders))
	table.insert(lines, string.format("- Findings: %d", #findings))
	table.insert(lines, string.format("- Handled Lua errors (error placeholder): %d", stats.handledLuaErrors))
	table.insert(lines, string.format("- Unhandled Lua errors: %d", #stats.fatalErrors))
	table.insert(lines, "")
	table.insert(lines, "### Findings by category")
	table.insert(lines, "")
	table.insert(lines, "| Category | Count |")
	table.insert(lines, "| --- | ---: |")
	local kinds: { string } = {}
	for kind in pairs(stats.kindCounts) do
		table.insert(kinds, kind)
	end
	table.sort(kinds)
	for _, kind in ipairs(kinds) do
		table.insert(lines, string.format("| %s | %d |", mdCell(kind), stats.kindCounts[kind]))
	end
	table.insert(lines, "")
	table.insert(lines, "### Findings by component")
	table.insert(lines, "")
	table.insert(lines, "| Component | Findings |")
	table.insert(lines, "| --- | ---: |")
	for _, name in ipairs(COMPONENT_NAMES) do
		local count = stats.componentCounts[name] or 0
		table.insert(lines, string.format("| %s | %d |", mdCell(name), count))
	end
	table.insert(lines, "")
	table.insert(lines, "## Findings")
	table.insert(lines, "")
	table.insert(lines, "| Component | Case | Viewport | Problem | Instance path |")
	table.insert(lines, "| --- | --- | --- | --- | --- |")
	for _, finding in ipairs(findings) do
		table.insert(
			lines,
			string.format(
				"| %s | %s | %s | %s | %s |",
				mdCell(finding.component),
				mdCell(finding.case),
				mdCell(finding.viewport),
				mdCell(finding.problem),
				mdCell(finding.path)
			)
		)
	end
	table.insert(lines, "")
	fs.writeFile("build/stress/report.md", table.concat(lines, "\n"))
end

return function(it)
	it("survives worst-case data for all components and writes the stress report", function()
		local fatalErrors: { string } = {}
		local totalCases = 0
		local totalRenders = 0
		local handledLuaErrors = 0
		local kindCounts: { [string]: number } = {}
		local componentCounts: { [string]: number } = {}

		for _, compName in ipairs(COMPONENT_NAMES) do
			local cases = buildCases(compName)
			totalCases += #cases
			for _, case in ipairs(cases) do
				for _, viewport in ipairs(VIEWPORTS) do
					totalRenders += 1
					local ok, result = pcall(renderCase, compName, case, viewport)
					if ok then
						handledLuaErrors += result
					else
						local message = tostring(result)
						table.insert(
							fatalErrors,
							string.format("%s/%s/%s: %s", compName, case.name, viewport.label, message)
						)
						addFinding(
							compName,
							case.name,
							viewport.label,
							"unhandled_lua_error",
							"Unhandled Lua error: " .. message,
							"case"
						)
					end
				end
			end
		end

		for _, finding in ipairs(findings) do
			kindCounts[finding.kind] = (kindCounts[finding.kind] or 0) + 1
			componentCounts[finding.component] = (componentCounts[finding.component] or 0) + 1
		end

		local stats = {
			components = #COMPONENT_NAMES,
			cases = totalCases,
			renders = totalRenders,
			handledLuaErrors = handledLuaErrors,
			fatalErrors = fatalErrors,
			kindCounts = kindCounts,
			componentCounts = componentCounts,
		}
		writeReport(stats)

		local kindParts = {}
		local kinds: { string } = {}
		for kind in pairs(kindCounts) do
			table.insert(kinds, kind)
		end
		table.sort(kinds)
		for _, kind in ipairs(kinds) do
			table.insert(kindParts, kind .. "=" .. tostring(kindCounts[kind]))
		end
		print(
			string.format(
				"[stress] components=%d cases=%d renders=%d findings=%d handled_lua_errors=%d unhandled_lua_errors=%d",
				#COMPONENT_NAMES,
				totalCases,
				totalRenders,
				#findings,
				handledLuaErrors,
				#fatalErrors
			)
		)
		if #kindParts > 0 then
			print("[stress] by kind: " .. table.concat(kindParts, ", "))
		end
		print("[stress] report: build/stress/report.md")

		if #fatalErrors > 0 then
			error("unhandled Lua errors:\n" .. table.concat(fatalErrors, "\n"), 0)
		end
	end)

	it("restores the globals it replaced", function()
		restoreGlobals()
	end)
end
