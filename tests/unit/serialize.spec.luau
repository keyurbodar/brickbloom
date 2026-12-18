--!strict
-- Port of parser/__tests__/serialize.test.ts.

local Json = require("../../src/OpenUI/lang/json")
local Js = require("../../src/OpenUI/lang/js")
local T = require("../t")
local Merge = require("../../src/OpenUI/lang/parser/merge")
local Parser = require("../../src/OpenUI/lang/parser/parser")
local Serialize = require("../../src/OpenUI/lang/parser/serialize")

local jsonToOpenUI = Serialize.jsonToOpenUI

-- ── Fake library for tests ──────────────────────────────────────────────────

-- Minimal fake library that provides toJSONSchema() matching the test schema.
-- Components: Stack(children), Title(text), Table(columns, rows), Card(title, subtitle)
local schemaJson = Json.decode([[{
  "$defs": {
    "Stack": {
      "properties": { "children": { "type": "array" } },
      "required": ["children"]
    },
    "Title": {
      "properties": { "text": { "type": "string" } },
      "required": ["text"]
    },
    "Table": {
      "properties": {
        "columns": { "type": "array" },
        "rows": { "type": "array" }
      },
      "required": ["columns", "rows"]
    },
    "Card": {
      "properties": {
        "title": { "type": "string" },
        "subtitle": { "type": "string" }
      },
      "required": ["title"]
    }
  }
}]])

local library = {
	toJSONSchema = function()
		return schemaJson
	end,
}

-- Build the same ParamMap the parser uses, for parse() calls
local schema = Parser.compileSchema(schemaJson)

-- ── Helpers ──────────────────────────────────────────────────────────────────

local function arr(t: { any }?)
	return Js.array(t or {})
end

local function el(typeName: string, props: { [string]: any }, extra: { [string]: any }?): any
	local node: any = {
		type = "element",
		typeName = typeName,
		props = props,
		partial = false,
		hasDynamicProps = false,
	}
	if extra then
		for k, v in extra do
			node[k] = v
		end
	end
	return node
end

local function contains(s: string, sub: string): boolean
	return string.find(s, sub, 1, true) ~= nil
end

-- Parse openui-lang, serialize back, parse again, compare root trees.
local function roundTrip(input: string)
	local result1 = Parser.parse(input, schema)
	T.ok(result1.root ~= nil and result1.root ~= Js.null, "root not null")
	local serialized = jsonToOpenUI(result1.root, library)
	local result2 = Parser.parse(serialized, schema)
	return { result1 = result1, result2 = result2, serialized = serialized }
end

local function isElNode(v: any): boolean
	return type(v) == "table" and v ~= Js.null and v.type == "element"
end

local function stripDynamic(node: any): any
	local cleanProps: { [string]: any } = {}
	for _, k in Js.keys(node.props) do
		local v = node.props[k]
		if isElNode(v) then
			cleanProps[k] = stripDynamic(v)
		elseif Js.isArray(v) then
			local out = arr({})
			for _, e in v do
				table.insert(out, if isElNode(e) then stripDynamic(e) else e)
			end
			cleanProps[k] = out
		else
			cleanProps[k] = v
		end
	end
	local out: { [string]: any } = {}
	for k, v in node do
		if k ~= "partial" and k ~= "hasDynamicProps" and k ~= "props" then
			out[k] = v
		end
	end
	out.props = cleanProps
	return out
end

return function(it)
	-- ── Basic serialization ────────────────────────────────────────────────

	it("writes @ before library functions and actions", function()
		local callSchema = Json.decode([[{
		  "$defs": {
		    "Btn": {
		      "properties": {
		        "label": {},
		        "action": {}
		      },
		      "required": ["label"]
		    }
		  },
		  "functions": {
		    "Upper": {
		      "params": {
		        "properties": { "s": { "type": "string" } },
		        "required": ["s"]
		      }
		    }
		  },
		  "actions": {
		    "Copy": {
		      "params": {
		        "properties": { "t": { "type": "string" } },
		        "required": ["t"]
		      }
		    }
		  }
		}]])
		local lib = {
			toJSONSchema = function()
				return callSchema
			end,
		}
		local src = 'root = Btn(@Upper($name), @Copy("x"))'
		local root = Parser.createParser(lib.toJSONSchema(), "Btn").parse(src).root
		T.eq(jsonToOpenUI(root, lib), src)
	end)

	it("serializes a simple component", function()
		local node = el("Title", { text = "Hello" })
		T.eq(jsonToOpenUI(node, library), 'root = Title("Hello")')
	end)

	it("uses statementId as root name", function()
		local node = el("Title", { text = "Hi" }, { statementId = "header" })
		T.eq(jsonToOpenUI(node, library), 'header = Title("Hi")')
	end)

	it("extracts children with statementId as separate statements", function()
		local child = el("Title", { text = "Hello" }, { statementId = "header" })
		local root = el("Stack", { children = arr({ child }) }, { statementId = "root" })
		local result = jsonToOpenUI(root, library)
		T.ok(contains(result, "root = Stack([header])"), result)
		T.ok(contains(result, 'header = Title("Hello")'), result)
	end)

	it("inlines components without statementId", function()
		local child = el("Title", { text = "Inline" })
		local root = el("Stack", { children = arr({ child }) })
		T.eq(jsonToOpenUI(root, library), 'root = Stack([Title("Inline")])')
	end)

	-- ── Value types ────────────────────────────────────────────────────────

	it("serializes strings with escaping", function()
		local node = el("Title", { text = 'Hello "world"' })
		T.eq(jsonToOpenUI(node, library), 'root = Title("Hello \\"world\\"")')
	end)

	it("serializes numbers", function()
		local node = el("Table", { columns = arr({ 42 }), rows = arr({ arr({ 3.14 }) }) })
		local result = jsonToOpenUI(node, library)
		T.ok(contains(result, "42"), result)
		T.ok(contains(result, "3.14"), result)
	end)

	it("serializes booleans", function()
		local node = el("Table", { columns = arr({ true }), rows = arr({ arr({ false }) }) })
		local result = jsonToOpenUI(node, library)
		T.ok(contains(result, "true"), result)
		T.ok(contains(result, "false"), result)
	end)

	it("serializes null", function()
		local node = el("Table", { columns = arr({ Js.null }), rows = arr({ arr({}) }) })
		local result = jsonToOpenUI(node, library)
		T.ok(contains(result, "null"), result)
	end)

	it("serializes plain objects", function()
		local obj = Js.ordered({ name = "col1", key = "id" }, { "name", "key" })
		local node = el("Table", { columns = arr({ obj }), rows = arr({}) })
		local result = jsonToOpenUI(node, library)
		T.ok(contains(result, '{name: "col1", key: "id"}'), result)
	end)

	-- ── Positional arg ordering ────────────────────────────────────────────

	it("maps props to positional args via ParamMap", function()
		local node = el("Table", { columns = arr({ "A", "B" }), rows = arr({ arr({ 1, 2 }) }) })
		T.eq(jsonToOpenUI(node, library), 'root = Table(["A", "B"], [[1, 2]])')
	end)

	it("trims trailing optional args", function()
		local node = el("Card", { title = "Hello" })
		T.eq(jsonToOpenUI(node, library), 'root = Card("Hello")')
	end)

	it("fills middle gaps with null", function()
		local node = el("Table", { rows = arr({ arr({ 1, 2 }) }) })
		T.eq(jsonToOpenUI(node, library), "root = Table(null, [[1, 2]])")
	end)

	-- ── AST node serialization ─────────────────────────────────────────────

	it("serializes StateRef", function()
		local node = el("Title", { text = { k = "StateRef", n = "$name" } }, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), "root = Title($name)")
	end)

	it("serializes RuntimeRef", function()
		local node = el(
			"Title",
			{ text = { k = "RuntimeRef", n = "queryData", refType = "query" } },
			{ hasDynamicProps = true }
		)
		T.eq(jsonToOpenUI(node, library), "root = Title(queryData)")
	end)

	it("serializes BinOp with correct precedence", function()
		local node = el("Title", {
			text = {
				k = "BinOp",
				op = "*",
				left = {
					k = "BinOp",
					op = "+",
					left = { k = "StateRef", n = "$a" },
					right = { k = "StateRef", n = "$b" },
				},
				right = { k = "StateRef", n = "$c" },
			},
		}, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), "root = Title(($a + $b) * $c)")
	end)

	it("serializes Ternary", function()
		local node = el("Title", {
			text = {
				k = "Ternary",
				cond = { k = "StateRef", n = "$active" },
				["then"] = { k = "Str", v = "Yes" },
				["else"] = { k = "Str", v = "No" },
			},
		}, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), 'root = Title($active ? "Yes" : "No")')
	end)

	it("serializes Member access", function()
		local node = el("Title", {
			text = {
				k = "Member",
				obj = { k = "RuntimeRef", n = "data", refType = "query" },
				field = "name",
			},
		}, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), "root = Title(data.name)")
	end)

	it("serializes Index access", function()
		local node = el("Title", {
			text = {
				k = "Index",
				obj = { k = "RuntimeRef", n = "items", refType = "query" },
				index = { k = "Num", v = 0 },
			},
		}, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), "root = Title(items[0])")
	end)

	it("serializes UnaryOp", function()
		local node = el("Title", {
			text = {
				k = "UnaryOp",
				op = "!",
				operand = { k = "StateRef", n = "$flag" },
			},
		}, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), "root = Title(!$flag)")
	end)

	-- ── Builtin serialization ──────────────────────────────────────────────

	it("serializes builtins with @ prefix", function()
		local node = el("Title", {
			text = {
				k = "Comp",
				name = "Count",
				args = arr({ { k = "RuntimeRef", n = "items", refType = "query" } }),
			},
		}, { hasDynamicProps = true })
		T.eq(jsonToOpenUI(node, library), "root = Title(@Count(items))")
	end)

	it("serializes Action without @ prefix", function()
		local node = el("Title", {
			text = {
				k = "Comp",
				name = "Action",
				args = arr({
					{
						k = "Arr",
						els = arr({
							{
								k = "Comp",
								name = "Run",
								args = arr({ { k = "Ref", n = "myQuery" } }),
							},
						}),
					},
				}),
			},
		}, { hasDynamicProps = true })
		local result = jsonToOpenUI(node, library)
		T.ok(contains(result, "Action([@Run(myQuery)])"), result)
	end)

	-- ── State declarations ─────────────────────────────────────────────────

	it("includes non-null state declarations", function()
		local node = el("Title", { text = "Hi" })
		local result = jsonToOpenUI(node, library, {
			stateDeclarations = { ["$count"] = 0, ["$name"] = "default" },
		})
		T.ok(contains(result, "$count = 0"), result)
		T.ok(contains(result, '$name = "default"'), result)
	end)

	it("omits null state declarations", function()
		local node = el("Title", { text = "Hi" })
		local result = jsonToOpenUI(node, library, {
			stateDeclarations = { ["$filter"] = Js.null },
		})
		T.ok(not contains(result, "$filter"), result)
	end)

	-- ── Round-trip tests ───────────────────────────────────────────────────

	it("round-trips a simple component", function()
		local r = roundTrip('root = Title("Hello")')
		T.eq(stripDynamic(r.result2.root), stripDynamic(r.result1.root))
	end)

	it("round-trips nested components", function()
		local r =
			roundTrip('root = Stack([header, tbl])\nheader = Title("Hi")\ntbl = Table(["A", "B"], [[1, 2]])')
		T.eq(stripDynamic(r.result2.root), stripDynamic(r.result1.root))
	end)

	it("round-trips with optional args", function()
		local r = roundTrip('root = Card("Main Title")')
		T.eq(stripDynamic(r.result2.root), stripDynamic(r.result1.root))
	end)

	-- ── Integration with mergeStatements ───────────────────────────────────

	it("serialized output works as a merge patch", function()
		local existing = 'root = Stack([header])\nheader = Title("Old")'
		local modifiedChild = el("Title", { text = "New" }, { statementId = "header" })
		local modifiedRoot = el("Stack", { children = arr({ modifiedChild }) }, {
			statementId = "root",
		})

		local patch = jsonToOpenUI(modifiedRoot, library)
		local merged = Merge.mergeStatements(existing, patch)

		T.eq(merged, 'root = Stack([header])\nheader = Title("New")')

		local result = Parser.parse(merged, schema)
		T.ok(result.root ~= nil and result.root ~= Js.null, "root not null")
		T.eq(result.root.typeName, "Stack")
		local children = result.root.props.children
		T.eq(children[1].props.text, "New")
	end)

	-- ── Edge cases ─────────────────────────────────────────────────────────

	it("handles empty children array", function()
		local node = el("Stack", { children = arr({}) })
		T.eq(jsonToOpenUI(node, library), "root = Stack([])")
	end)

	it("handles partial nodes", function()
		local node = el("Title", { text = "Streaming" }, { partial = true })
		T.eq(jsonToOpenUI(node, library), 'root = Title("Streaming")')
	end)

	it("handles duplicate statementIds without infinite loop", function()
		local child = el("Title", { text = "Same" }, { statementId = "shared" })
		local root = el("Stack", { children = arr({ child, child }) })
		local result = jsonToOpenUI(root, library)
		-- Should reference "shared" twice but only define once
		T.ok(contains(result, "Stack([shared, shared])"), result)
		local count = 0
		local start = 1
		while true do
			local a = string.find(result, "shared = Title", start, true)
			if not a then
				break
			end
			count += 1
			start = a + 1
		end
		T.eq(count, 1)
	end)
end
