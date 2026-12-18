local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Parser = require("../../src/OpenUI/lang/parser/parser")
local Validation = require("../../src/OpenUI/lang/parser/validation")

-- Port of openui/packages/lang-core/src/parser/__tests__/materialize.validation.test.ts
-- The schema is decoded from JSON so object key order matches the TypeScript literal.
local schema = Json.decode([=[
{
  "$defs": {
    "ObjBox": {
      "properties": {
        "info": {
          "type": "object",
          "properties": {
            "author": { "type": "string" },
            "views": { "type": "number" }
          },
          "required": ["author"]
        }
      },
      "required": []
    },
    "ArrBox": {
      "properties": {
        "rows": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "label": { "type": "string" },
              "value": { "type": "number" }
            },
            "required": ["label"]
          }
        }
      },
      "required": []
    },
    "TagBox": {
      "properties": {
        "tags": { "type": "array", "items": { "type": "string" } }
      },
      "required": []
    },
    "EnumBox": {
      "properties": {
        "status": { "enum": ["active", "inactive"] }
      },
      "required": []
    },
    "AnyBox": {
      "properties": {
        "combo": { "anyOf": [{ "type": "string" }, { "type": "number" }] }
      },
      "required": []
    },
    "ScalarBox": {
      "properties": {
        "title": { "type": "string" },
        "count": { "type": "number" },
        "flag": { "type": "boolean" }
      },
      "required": []
    },
    "ListBox": {
      "properties": { "children": { "type": "array" } },
      "required": []
    },
    "CardBox": {
      "properties": { "text": { "type": "string" } },
      "required": []
    },
    "ReqScalar": {
      "properties": { "title": { "type": "string" } },
      "required": ["title"]
    },
    "DefBox": {
      "properties": { "theme": { "type": "string", "default": "dark" } },
      "required": ["theme"]
    },
    "SlotBox": {
      "properties": {
        "children": {
          "type": "array",
          "items": { "anyOf": [{ "$ref": "#/$defs/CardBox" }] }
        }
      },
      "required": []
    },
    "ChartBox": {
      "properties": {
        "labels": { "type": "array", "items": { "type": "string" } },
        "variant": { "enum": ["grouped", "stacked"] }
      },
      "required": ["labels"]
    },
    "NestDefBox": {
      "properties": {
        "cfg": {
          "type": "object",
          "properties": {
            "mode": { "enum": ["fast", "slow"], "default": "fast" },
            "retries": { "type": "number", "default": 3 }
          },
          "required": ["mode"]
        }
      },
      "required": []
    }
  }
}
]=])

local parser = Parser.createParser(schema)

local function errorsFor(src: string): { any }
	return parser.parse(src).meta.errors
end

-- Run validateSchemaValue directly against a raw schema fragment.
local function directErrors(value: any, s: any, partial: boolean?): { any }
	local ctx = {
		syms = {},
		cat = nil,
		errors = Js.array({}),
		unres = Js.array({}),
		visited = {},
		partial = partial or false,
	}
	Validation.validateSchemaValue(value, s, "X", "/p", ctx)
	return ctx.errors
end

local function matchObject(obj: any, expected: any, label: string?)
	T.ok(type(obj) == "table", (label or "object") .. ": expected table, got " .. T.show(obj))
	for k, v in expected do
		T.eq(obj[k], v, (label or "value") .. "." .. k)
	end
end

local function contains(s: any, sub: string, label: string?)
	T.ok(
		type(s) == "string" and string.find(s, sub, 1, true) ~= nil,
		(label or "string") .. ": expected to contain " .. string.format("%q", sub) .. ", got " .. T.show(s)
	)
end

local function expectNull(v: any, label: string?)
	T.ok(Js.isNull(v), (label or "value") .. ": expected null, got " .. T.show(v))
end

local function expectNotNull(v: any, label: string?)
	T.ok(v ~= nil and not Js.isNull(v), (label or "value") .. ": expected non-null, got " .. T.show(v))
end

local function sortedCodes(errs: { any }): { string }
	local out = {}
	for _, e in errs do
		table.insert(out, e.code)
	end
	table.sort(out)
	return out
end

local function sortedCodePaths(errs: { any }): { string }
	local out = {}
	for _, e in errs do
		table.insert(out, e.code .. ":" .. e.path)
	end
	table.sort(out)
	return out
end

local function findError(errs: { any }, component: string): any
	for _, e in errs do
		if e.component == component then
			return e
		end
	end
	return nil
end

return function(it)
	it(
		"recursive descent & error reporting: accepts valid values and reports violations with JSON-pointer paths + distinct codes",
		function()
			T.eq(errorsFor('root = ObjBox({ author: "ann", views: 3 })'), {})
			-- wrong leaf type inside an object
			matchObject(errorsFor('root = ObjBox({ author: "ann", views: "lots" })')[1], {
				code = "type-mismatch",
				component = "ObjBox",
				path = "/info/views",
			})
			-- array item leaf, with element index
			matchObject(errorsFor('root = ArrBox([{ label: "a", value: "x" }])')[1], {
				path = "/rows/0/value",
			})
			-- missing vs null required keys carry distinct codes
			matchObject(errorsFor("root = ObjBox({ views: 3 })")[1], {
				code = "missing-required",
				path = "/info/author",
			})
			matchObject(errorsFor("root = ObjBox({ author: null, views: 3 })")[1], {
				code = "null-required",
				path = "/info/author",
			})
		end
	)

	it("reports container-shape mismatches and accumulates independent errors", function()
		contains(errorsFor('root = ObjBox("hello")')[1].message, "expects object but got string")
		contains(errorsFor("root = TagBox(42)")[1].message, "expects array but got number")
		-- an object with dynamic parts is still an object at runtime — flagged
		contains(errorsFor("root = ScalarBox({ a: $x })")[1].message, "expects string but got object")
		-- three violations spread over two array elements
		local byPath = sortedCodePaths(errorsFor('root = ArrBox([{ label: 1 }, { value: "x" }])'))
		T.eq(byPath, {
			"missing-required:/rows/1/label",
			"type-mismatch:/rows/0/label",
			"type-mismatch:/rows/1/value",
		})
		-- arg validation and excess-args reporting are independent
		T.eq(
			sortedCodes(errorsFor('root = ScalarBox(1, 1, true, "extra")')),
			{ "excess-args", "type-mismatch" }
		)
	end)

	it("messages are self-sufficient and attributed to the defining statement", function()
		-- top-level required violations carry the typed component signature
		T.eq(
			errorsFor("root = ReqScalar()")[1].message,
			'missing required field "/title" — signature: ReqScalar(title*: string)'
		)
		T.eq(
			errorsFor('root = ChartBox(null, "grouped")')[1].message,
			'required field "/labels" cannot be null — signature: ChartBox(labels*: array, variant: "grouped"|"stacked")'
		)
		-- unknown components list the catalog
		contains(errorsFor("root = Nope()")[1].message, "Available components: ObjBox, ArrBox")
		-- errors point at the statement that defines the component
		matchObject(
			errorsFor('root = ListBox([inner])\ninner = ObjBox({ author: "ann", views: "lots" })')[1],
			{ component = "ObjBox", statementId = "inner" }
		)
	end)

	it(
		"resolveInvalidValue: prunes invalid values on OPTIONAL edges and ARRAY ITEMS — component survives",
		function()
			-- nested optional key
			T.eq(
				parser.parse('root = ObjBox({ author: "ann", views: "lots" })').root.props.info,
				{ author = "ann" }
			)
			-- optional top-level param
			local top = parser.parse("root = ScalarBox(5)")
			expectNotNull(top.root, "ScalarBox root")
			T.ok(top.root.props.title == nil, "ScalarBox.title should be pruned")
			-- optional param holding an unrepairable object (missing required key)
			local unrepairable = parser.parse("root = ObjBox({ views: 3 })")
			T.ok(unrepairable.root.props.info == nil, "ObjBox.info should be pruned")
			-- array items: siblings survive, a required-key violation is absorbed by the item edge
			T.eq(parser.parse('root = TagBox(["a", 2, "c"])').root.props.tags, { "a", "c" })
			T.eq(
				parser.parse('root = ArrBox([{ label: "a", value: 1 }, { value: 2 }])').root.props.rows,
				{ { label = "a", value = 1 } }
			)
		end
	)

	it(
		"propagates through REQUIRED edges: parent pruned at an optional edge, or component dropped",
		function()
			-- info.author (required) invalid → info invalid → info optional → pruned
			local nested = parser.parse('root = ObjBox({ author: { first: "a" }, views: 3 })')
			expectNotNull(nested.root, "nested ObjBox root")
			T.ok(nested.root.props.info == nil, "ObjBox.info should be pruned")
			-- required param invalid with no default → component drops
			expectNull(parser.parse("root = ReqScalar(5)").root, "ReqScalar(5) root")
		end
	)

	it("substitutes schema defaults at every edge; absent/null required keys fill silently", function()
		-- top-level required param: default rescues an invalid value (error kept) and a missing one (silent)
		local def = parser.parse("root = DefBox(5)")
		T.eq(def.root.props.theme, "dark")
		T.eq(#def.meta.errors, 1)
		T.eq(parser.parse("root = DefBox()").meta.errors, {})
		-- top-level optional param: default wins over pruning (error kept)
		local opt = parser.parse('root = NestDefBox({ mode: "warp", retries: 1 })')
		T.eq(opt.root.props.cfg, { mode = "fast", retries = 1 })
		matchObject(opt.meta.errors[1], { code = "type-mismatch", path = "/cfg/mode" })
		-- nested optional key with default
		T.eq(
			parser.parse('root = NestDefBox({ mode: "slow", retries: "many" })').root.props.cfg,
			{ mode = "slow", retries = 3 }
		)
		-- absent and null required keys fill from defaults without an error
		local absent = parser.parse("root = NestDefBox({ retries: 2 })")
		T.eq(absent.root.props.cfg, { mode = "fast", retries = 2 })
		T.eq(absent.meta.errors, {})
		local nulled = parser.parse("root = NestDefBox({ mode: null, retries: 2 })")
		T.eq(nulled.root.props.cfg, { mode = "fast", retries = 2 })
		T.eq(nulled.meta.errors, {})
	end)

	it("elements in data slots follow the edge rule: drop on required, prune on optional/items", function()
		-- hbc = HorizontalBarChart(Card([]), [], "grouped") — the motivating case.
		local dropped = parser.parse('root = ChartBox(CardBox("x"), "grouped")')
		expectNull(dropped.root, "ChartBox(CardBox) root")
		contains(dropped.meta.errors[1].message, 'expects array but got component "CardBox"')
		-- optional enum leaf → prop pruned
		local pruned = parser.parse('root = ChartBox(["a"], CardBox("x"))')
		T.ok(pruned.root.props.variant == nil, "ChartBox.variant should be pruned")
		contains(pruned.meta.errors[1].message, "expects a literal value but got component")
		-- data-array item → item pruned, siblings survive
		T.eq(parser.parse('root = TagBox(["a", CardBox("x"), "b"])').root.props.tags, { "a", "b" })
	end)

	it(
		"component slots ($ref/anyOf) accept any component; a misplaced component's own args still validate",
		function()
			local slot = parser.parse('root = SlotBox([CardBox("hi"), EnumBox("active")])')
			T.eq(slot.meta.errors, {})
			T.eq(#slot.root.props.children, 2)
			-- both the position error and the component's own arg error surface
			local errors = errorsFor("root = ObjBox({ author: CardBox(9) })")
			T.eq(#errors, 2)
			matchObject(findError(errors, "CardBox"), { path = "/text" })
			matchObject(findError(errors, "ObjBox"), { path = "/info/author" })
		end
	)

	it("data in a component slot is a type-mismatch and is pruned, also through a reference", function()
		local inline = parser.parse('root = SlotBox([CardBox("hi"), { text: "a" }, "b", 3, [CardBox("x")]])')
		T.eq(#inline.root.props.children, 1)
		local messages = {}
		for i, e in inline.meta.errors do
			messages[i] = e.message
		end
		T.eq(messages, {
			'field "/children/1" expects CardBox but got plain object',
			'field "/children/2" expects CardBox but got string',
			'field "/children/3" expects CardBox but got number',
			'field "/children/4" expects CardBox but got array',
		})
		local viaRef = parser.parse('root = SlotBox(items)\nitems = [{ text: "a" }]')
		T.eq(viaRef.root.props.children, {})
		matchObject(viaRef.meta.errors[1], { code = "type-mismatch", path = "/children/0" })
	end)

	it("a $ref to a non-component def (e.g. a recursive object) is not a component slot", function()
		local p = Parser.createParser(Json.decode([=[
		{
			"properties": { "Tree": {} },
			"$defs": {
				"Tree": { "properties": { "node": { "$ref": "#/$defs/__schema0" } }, "required": ["node"] },
				"__schema0": { "type": "object", "properties": { "label": { "type": "string" } } }
			}
		}
		]=]))
		local r = p.parse('root = Tree({ label: "a" })')
		T.eq(r.meta.errors, {})
		T.eq(r.root.props.node, { label = "a" })
	end)

	it("conservative skips: skips dynamic values, composites, null/omitted args, and extra keys", function()
		T.eq(errorsFor('root = TagBox(["a", $x])'), {}) -- $var resolves at runtime
		T.eq(errorsFor('root = ObjBox({ author: "a", views: Sum([1, 2]) })'), {}) -- builtin
		T.eq(errorsFor("root = AnyBox({ anything: true })"), {}) -- anyOf composite
		T.eq(errorsFor("root = ObjBox(null)"), {}) -- absence is the parent's concern
		T.eq(errorsFor("root = ObjBox()"), {})
		T.eq(errorsFor('root = ObjBox({ author: "a", bonus: 99 })'), {}) -- undeclared keys
		T.eq(errorsFor('root = ListBox([1, "a", true])'), {}) -- array without `items`
	end)

	it(
		"conservative skips: skips malformed/uncheckable schemas and applies documented leaf edges (direct)",
		function()
			T.eq(directErrors(5, nil), {})
			T.eq(directErrors(5, "string"), {})
			T.eq(directErrors(5, { ["$ref"] = "#/$defs/Thing" }), {})
			T.eq(directErrors(5, { oneOf = { { type = "string" } } }), {})
			T.eq(directErrors({ 5 }, { type = "array", items = { { type = "string" } } }), {}) -- tuple
			T.eq(directErrors("x", { type = "date" }), {}) -- unknown type keyword
			T.eq(directErrors({}, { type = "object", required = "author" }), {}) -- non-array required
			-- ...but `required` works even without `properties`
			matchObject(directErrors({}, { type = "object", required = { "a" } })[1], {
				code = "missing-required",
			})
			-- leaf edges: integer ≈ number (floats pass), const ≈ single-value enum,
			-- non-scalar values never judged against enums
			T.eq(directErrors(1.5, { type = "integer" }), {})
			T.eq(#directErrors("3", { type = "integer" }), 1)
			contains(directErrors("loose", { const = "fixed" })[1].message, 'one of ["fixed"]')
			T.eq(directErrors({ a = 1 }, { enum = { "active" } }), {})
		end
	)

	it(
		"streaming gates: defers required-key and enum checks while partial, then reports them on completion",
		function()
			local req = Parser.createStreamingParser(schema)
			T.eq(req.push("root = ObjBox({ views: 3 ").meta.errors, {})
			matchObject(req.push("})\n").meta.errors[1], {
				code = "missing-required",
				path = "/info/author",
				statementId = "root",
			})
			local en = Parser.createStreamingParser(schema)
			T.eq(en.push('root = EnumBox("bogus" ').meta.errors, {})
			matchObject(en.push(")\n").meta.errors[1], { path = "/status" })
		end
	)

	it("keeps scalar type checks on mid-stream (only structure and enums defer)", function()
		local sp = Parser.createStreamingParser(schema)
		local res = sp.push('root = ObjBox({ author: "a", views: "lots" ')
		T.eq(res.meta.incomplete, true)
		local mismatch
		for _, e in res.meta.errors do
			if e.code == "type-mismatch" then
				mismatch = e
				break
			end
		end
		matchObject(mismatch, { path = "/info/views" })
		-- same gating verified directly on a partial ctx
		T.eq(directErrors({}, { type = "object", required = { "a" } }, true), {})
		T.eq(directErrors("act", { enum = { "active" } }, true), {})
		T.eq(#directErrors(5, { type = "string" }, true), 1)
	end)
end
