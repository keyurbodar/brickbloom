--!strict
-- Brickbloom component library: assembles the 38 component modules plus their actions.
--
--   local Components = require("OpenUI/components")
--   local library = Components.library -- default Brickbloom library, root Panel
--   local custom = Components.create({
--       actions = { actions = { Buy = { params = { itemId = "string" }, description = "Buy" } } },
--       overrides = { Button = function(props, ctx, default) ... end },
--   })

local Deps = require("@self/internal/deps")
local Js = Deps.Js
local Library = Deps.Library
local Json = Deps.Json

local Panel = require("@self/Panel")
local Stack = require("@self/Stack")
local Card = require("@self/Card")
local Grid = require("@self/Grid")
local Tabs = require("@self/Tabs")
local Tab = require("@self/Tab")
local Divider = require("@self/Divider")
local Text = require("@self/Text")
local Title = require("@self/Title")
local Tag = require("@self/Tag")
local Callout = require("@self/Callout")
local Metric = require("@self/Metric")
local ItemTile = require("@self/ItemTile")
local Shop = require("@self/Shop")
local Dialogue = require("@self/Dialogue")
local Choice = require("@self/Choice")
local Quest = require("@self/Quest")
local Objective = require("@self/Objective")
local Reward = require("@self/Reward")
local StatBar = require("@self/StatBar")
local Leaderboard = require("@self/Leaderboard")
local Confirm = require("@self/Confirm")
local Countdown = require("@self/Countdown")
local Button = require("@self/Button")
local Buttons = require("@self/Buttons")
local Form = require("@self/Form")
local Input = require("@self/Input")
local Select = require("@self/Select")
local SelectItem = require("@self/SelectItem")
local Toggle = require("@self/Toggle")
local Slider = require("@self/Slider")
local Stepper = require("@self/Stepper")
local Table = require("@self/Table")
local Col = require("@self/Col")
local BarChart = require("@self/BarChart")
local LineChart = require("@self/LineChart")
local Series = require("@self/Series")
local Progress = require("@self/Progress")

local Components = {}

export type Override = (props: any, ctx: any, default: any) -> any

export type Declarations = {
	actions: { [string]: any },
}

export type Options = {
	actions: Declarations?,
	overrides: { [string]: Override }?,
}

-- Spec order. Explicit list so packaging cannot silently reorder or drop a component.
local COMPONENT_MODULES = {
	Panel,
	Stack,
	Card,
	Grid,
	Tabs,
	Tab,
	Divider,
	Text,
	Title,
	Tag,
	Callout,
	Metric,
	ItemTile,
	Shop,
	Dialogue,
	Choice,
	Quest,
	Objective,
	Reward,
	StatBar,
	Leaderboard,
	Confirm,
	Countdown,
	Button,
	Buttons,
	Form,
	Input,
	Select,
	SelectItem,
	Toggle,
	Slider,
	Stepper,
	Table,
	Col,
	BarChart,
	LineChart,
	Series,
	Progress,
}

local COMPONENT_NAMES: { [string]: boolean } = {}
for _, mod in COMPONENT_MODULES do
	COMPONENT_NAMES[mod.name] = true
end

-- Prompt-signature hints for props whose module schema has a shape the generic signature
-- printer renders differently from library/brickbloom.spec.json. Schemas are untouched.
local SIGNATURE_HINTS: { [string]: { [string]: string } } = {
	Panel = { children = "any[]" },
	Stack = { children = "any[]" },
	Card = { children = "any[]" },
	Grid = { children = "any[]" },
	Tab = { children = "any[]" },
	Form = { children = "any[]" },
	Table = { rows = "object[]" },
	Col = { data = "any[]" },
	Button = { share = "@CopyToClipboard | @OpenUrl" },
}

local function propsWithSignatureHints(componentName: string, rawProps: any): any
	local hints = SIGNATURE_HINTS[componentName]
	if hints == nil or rawProps == nil or type(rawProps) ~= "table" then
		return rawProps
	end
	local out: { any } = {}
	for _, item in rawProps do
		local key = item[1]
		if key == nil then
			key = item.name
		end
		local hint = if type(key) == "string" then hints[key] else nil
		if hint ~= nil and item.signature == nil then
			local clone = table.clone(item)
			clone.signature = hint
			table.insert(out, clone)
		else
			table.insert(out, item)
		end
	end
	return Js.array(out)
end

local function buildComponentGroups(): any
	local function group(name: string, names: { string }): any
		return Js.ordered(Js.object({ name = name, components = Js.array(names) }), { "name", "components" })
	end
	return Js.array({
		group("Layout", { "Panel", "Stack", "Card", "Grid", "Tabs", "Tab", "Divider" }),
		group("Text", { "Text", "Title", "Tag", "Callout", "Metric" }),
		group("Game", {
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
		}),
		group("Input", {
			"Button",
			"Buttons",
			"Form",
			"Input",
			"Select",
			"SelectItem",
			"Toggle",
			"Slider",
			"Stepper",
		}),
		group("Data", { "Table", "Col", "BarChart", "LineChart", "Series", "Progress" }),
	})
end

local function cloneSchema(schema: any): any
	return Js.clone(schema)
end

local function normalizeParamType(kind: any, actionName: string, paramName: string): (any, string)
	if type(kind) == "string" then
		local trimmed = string.match(kind, "^%s*(.-)%s*$") or kind
		if
			trimmed == "string"
			or trimmed == "number"
			or trimmed == "boolean"
			or trimmed == "integer"
			or trimmed == "any"
			or trimmed == "unknown"
		then
			if trimmed == "any" or trimmed == "unknown" then
				return Js.object({}), trimmed
			end
			return Js.object({ type = trimmed }), trimmed
		end
		error(
			Js.Error(
				string.format(
					'[Components] action "%s" param "%s" has unsupported type "%s"',
					actionName,
					paramName,
					kind
				)
			),
			0
		)
	end
	if Js.isArray(kind) then
		local labels: { string } = {}
		for _, value in kind do
			table.insert(labels, Json.encode(value))
		end
		return Js.object({ enum = Js.clone(kind) }), table.concat(labels, " | ")
	end
	if type(kind) == "table" and kind ~= Js.null then
		local schema = cloneSchema(kind)
		local label = if type(schema.type) == "string" then schema.type else "any"
		return schema, label
	end
	error(
		Js.Error(
			string.format('[Components] action "%s" param "%s" must declare a type', actionName, paramName)
		),
		0
	)
end

local function buildAction(name: string, def: any): any
	if type(name) ~= "string" or not string.match(name, "^[A-Z][A-Za-z0-9_]*$") then
		error(
			Js.Error(
				string.format(
					'[Components] action name "%s" must be a valid identifier starting with an uppercase letter',
					tostring(name)
				)
			),
			0
		)
	end
	local definition = if type(def) == "table" and def ~= Js.null then def else {}
	local rawParams = if type(definition.params) == "table" and definition.params ~= Js.null
		then definition.params
		else {}
	local entries: { any } = {}
	for _, rawKey in Js.keys(rawParams) do
		if type(rawKey) == "string" then
			local optional = string.sub(rawKey, -1) == "?"
			local paramName = if optional then string.sub(rawKey, 1, -2) else rawKey
			if paramName == "" or not string.match(paramName, "^[A-Za-z_][A-Za-z0-9_]*$") then
				error(
					Js.Error(
						string.format('[Components] action "%s" has invalid param name "%s"', name, rawKey)
					),
					0
				)
			end
			local schema, _label = normalizeParamType(rawParams[rawKey], name, paramName)
			table.insert(entries, {
				paramName,
				schema,
				required = not optional,
			})
		end
	end
	local description = if type(definition.description) == "string" then definition.description else ""
	return Library.defineAction({
		name = name,
		description = description,
		params = Library.props(entries),
	})
end

local function buildActions(declarations: any): any
	local actions: { any } = {
		Library.defineAction({
			name = "CopyToClipboard",
			description = "Copies text to the clipboard",
			params = Library.props({
				{ "text", Js.object({ type = "string" }), required = true },
			}),
		}),
	}
	if type(declarations) == "table" and declarations ~= Js.null then
		local rawActions = declarations.actions
		if type(rawActions) == "table" and rawActions ~= Js.null then
			for _, actionName in Js.keys(rawActions) do
				if type(actionName) == "string" then
					local rawDef = rawActions[actionName]
					if type(rawDef) ~= "table" or rawDef == Js.null then
						error(
							Js.Error(
								string.format(
									'[Components] action "%s" must be an object with optional params and description',
									actionName
								)
							),
							0
						)
					end
					table.insert(actions, buildAction(actionName, rawDef))
				end
			end
		end
	end
	return Js.array(actions)
end

local function buildComponents(overrides: any): any
	local defs: { any } = {}
	for _, mod in COMPONENT_MODULES do
		local baseRender = mod.component
		local override = if type(overrides) == "table" and overrides ~= Js.null
			then overrides[mod.name]
			else nil
		local render = baseRender
		if override ~= nil then
			if type(override) ~= "function" then
				error(
					Js.Error(
						string.format(
							'[Components] override for "%s" must be a function(props, ctx, default)',
							mod.name
						)
					),
					0
				)
			end
			render = function(props: any, ctx: any): any
				return override(props, ctx, baseRender)
			end
		end
		table.insert(
			defs,
			Library.defineComponent({
				name = mod.name,
				description = mod.description,
				props = Library.props(propsWithSignatureHints(mod.name, mod.props)),
				component = render,
			})
		)
	end
	return Js.array(defs)
end

local function validateOverrides(overrides: any): ()
	if overrides == nil or overrides == Js.null then
		return
	end
	if type(overrides) ~= "table" then
		error(Js.Error("[Components] overrides must be a table keyed by component name"), 0)
	end
	local unknown: { string } = {}
	for _, name in Js.keys(overrides) do
		if not COMPONENT_NAMES[name] then
			table.insert(unknown, tostring(name))
		end
	end
	if #unknown > 0 then
		table.sort(unknown)
		error(
			Js.Error(
				string.format(
					'[Components] unknown component override "%s". No Brickbloom component has that name.',
					table.concat(unknown, ", ")
				)
			),
			0
		)
	end
end

function Components.create(options: Options?): any
	local opts: any = options or {}
	if type(opts) ~= "table" then
		error(Js.Error("[Components] create options must be a table"), 0)
	end
	validateOverrides(opts.overrides)
	return Library.createLibrary({
		components = buildComponents(opts.overrides),
		actions = buildActions(opts.actions),
		componentGroups = buildComponentGroups(),
		root = "Panel",
		id = "brickbloom",
	})
end

Components.library = Components.create({})

return Components
