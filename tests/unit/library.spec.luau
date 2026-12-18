--!strict
-- Rebuilds the conformance test library from tests/fixtures/1.0/library.json.

local Js = require("../../src/OpenUI/lang/js")
local Library = require("../../src/OpenUI/lang/library")
local Reactive = require("../../src/OpenUI/lang/reactive")
local T = require("../t")
local Fixture = require("../support/fixture-library")

local function arr(...: any): any
	return Js.array({ ... })
end

local function str(): any
	return Js.ordered({ type = "string" }, { "type" })
end

local function num(): any
	return Js.ordered({ type = "number" }, { "type" })
end

local function enumOf(values: { string }): any
	return Js.ordered({ type = "string", enum = Js.array(values) }, { "type", "enum" })
end

local function ref(name: string): any
	return Js.ordered({ ["$ref"] = "#/$defs/" .. name }, { "$ref" })
end

local function arrayOf(items: any?): any
	if items == nil then
		return Js.ordered({ type = "array" }, { "type" })
	end
	return Js.ordered({ type = "array", items = items }, { "type", "items" })
end

local function anyOf(options: { any }): any
	return Js.ordered({ anyOf = Js.array(options) }, { "anyOf" })
end

local ALL_COMPONENTS = {
	"Stack",
	"Card",
	"Text",
	"Tag",
	"Metric",
	"Button",
	"Form",
	"Input",
	"Select",
	"SelectItem",
	"Table",
	"Col",
}

local function componentUnion(): any
	local options = {}
	for _, name in ALL_COMPONENTS do
		table.insert(options, ref(name))
	end
	return anyOf(options)
end

return function(it)
	it("Library.props tracks order, required and reactive schemas", function()
		local value = str()
		local name = str()
		local props = Library.props({
			{ "name", name, required = true },
			{ "value", value, reactive = true },
		})
		T.eq(props.order, arr("name", "value"))
		T.eq(props.required, arr("name"))
		T.eq(Js.keys(props.shape), { "name", "value" })
		T.ok(Reactive.isReactiveSchema(props.shape.value))
		T.ok(not Reactive.isReactiveSchema(props.shape.name))
	end)

	it("rebuilds library.json schema and LibrarySpec", function()
		local Stack = Library.defineComponent({
			name = "Stack",
			description = "Lays out children in a column or a row",
			props = Library.props({
				{
					"children",
					arrayOf(componentUnion()),
					required = true,
					signature = "any[]",
				},
				{ "direction", enumOf({ "row", "column" }) },
			}),
		})
		local Card = Library.defineComponent({
			name = "Card",
			description = "A titled container",
			props = Library.props({
				{ "title", str(), required = true },
				{ "children", arrayOf(componentUnion()), signature = "any[]" },
			}),
		})
		local Text = Library.defineComponent({
			name = "Text",
			description = "A run of text",
			props = Library.props({
				{ "text", str(), required = true },
				{ "variant", enumOf({ "body", "heading" }) },
			}),
		})
		local Tag = Library.defineComponent({
			name = "Tag",
			description = "A small colored label",
			props = Library.props({
				{ "text", str(), required = true },
				{ "color", enumOf({ "gray", "green", "red" }) },
			}),
		})
		local Metric = Library.defineComponent({
			name = "Metric",
			description = "A labeled number",
			props = Library.props({
				{ "label", str(), required = true },
				{ "value", num(), required = true },
			}),
		})
		local CopyToClipboard = Library.defineAction({
			name = "CopyToClipboard",
			description = "Copies text to the clipboard",
			params = Library.props({
				{ "text", str(), required = true },
			}),
		})
		local Button = Library.defineComponent({
			name = "Button",
			description = "A clickable button",
			props = Library.props({
				{ "label", str(), required = true },
				{ "action", ref("ActionExpression") },
				{ "variant", enumOf({ "primary", "secondary" }) },
				{ "share", anyOf({ CopyToClipboard.ref, ref("OpenUrl") }) },
			}),
		})
		local Form = Library.defineComponent({
			name = "Form",
			description = "Groups its inputs under a form name",
			props = Library.props({
				{ "name", str(), required = true },
				{
					"children",
					arrayOf(componentUnion()),
					required = true,
					signature = "any[]",
				},
			}),
		})
		local Input = Library.defineComponent({
			name = "Input",
			description = "A text field",
			props = Library.props({
				{ "name", str(), required = true },
				{ "placeholder", str() },
				{ "value", str(), reactive = true },
				{
					"rules",
					Js.ordered({ type = "object" }, { "type" }),
					signature = "{}",
				},
			}),
		})
		local Select = Library.defineComponent({
			name = "Select",
			description = "A dropdown",
			props = Library.props({
				{ "name", str(), required = true },
				{
					"items",
					arrayOf(ref("SelectItem")),
					required = true,
					signature = "any[]",
				},
				{ "value", str(), reactive = true },
			}),
		})
		local SelectItem = Library.defineComponent({
			name = "SelectItem",
			description = "One option of a Select",
			props = Library.props({
				{ "value", str(), required = true },
				{ "label", str(), required = true },
			}),
		})
		local Table = Library.defineComponent({
			name = "Table",
			description = "A table built from columns",
			props = Library.props({
				{
					"columns",
					arrayOf(ref("Col")),
					required = true,
					signature = "any[]",
				},
			}),
		})
		local Col = Library.defineComponent({
			name = "Col",
			description = "One table column: a header and its cell values",
			props = Library.props({
				{ "label", str(), required = true },
				{ "data", arrayOf(), signature = "any[]" },
			}),
		})
		local Upper = Library.defineFunction({
			name = "Upper",
			description = "The text in upper case",
			params = Library.props({
				{ "text", str(), required = true },
			}),
			returns = str(),
			fn = function(args: any): any
				return string.upper(tostring(args.text or ""))
			end,
		})

		local lib = Library.createLibrary({
			components = arr(
				Stack,
				Card,
				Text,
				Tag,
				Metric,
				Button,
				Form,
				Input,
				Select,
				SelectItem,
				Table,
				Col
			),
			functions = arr(Upper),
			actions = arr(CopyToClipboard),
			root = "Stack",
			id = "fixtures",
		})

		T.eq(Card.ref, { ["$ref"] = "#/$defs/Card" })
		T.ok(Reactive.isReactiveSchema(lib.components.Input.props.shape.value))
		T.ok(Reactive.isReactiveSchema(lib.components.Select.props.shape.value))
		T.ok(not Reactive.isReactiveSchema(lib.components.Input.props.shape.name))

		local schema = lib.toJSONSchema()
		T.eq(schema, Fixture.schema)
		T.eq(Js.keys(schema.properties), Js.keys(Fixture.schema.properties))
		T.eq(Js.keys(schema["$defs"]), Js.keys(Fixture.schema["$defs"]))
		for _, name in Js.keys(Fixture.schema["$defs"]) do
			local expectedProps = Fixture.schema["$defs"][name].properties
			if expectedProps ~= nil then
				T.eq(
					Js.keys(schema["$defs"][name].properties),
					Js.keys(expectedProps),
					"property order for " .. name
				)
			end
		end

		local spec = lib.toSpec()
		T.eq(spec.schema, Fixture.schema)
		T.eq(spec.root, Fixture.spec.root)
		T.eq(spec.id, Fixture.spec.id)
		T.eq(spec.components, Fixture.spec.components)
		T.eq(spec.functions, Fixture.spec.functions)
		T.eq(spec.actions, Fixture.spec.actions)
		T.ok(spec.componentGroups == nil)
		T.ok(spec.version == nil)
		T.eq(spec, {
			id = "fixtures",
			root = "Stack",
			components = Fixture.spec.components,
			functions = Fixture.spec.functions,
			actions = Fixture.spec.actions,
			schema = Fixture.schema,
		})
	end)
end
