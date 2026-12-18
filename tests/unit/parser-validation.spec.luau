local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Types = require("../../src/OpenUI/lang/parser/types")
local V = require("../../src/OpenUI/lang/parser/validation")
local EnrichErrors = require("../../src/OpenUI/lang/parser/enrich-errors")

local function newCtx(partial: boolean?, cat: any?): any
	return {
		syms = {},
		cat = cat,
		errors = Js.array({}),
		unres = Js.array({}),
		visited = {},
		partial = partial == true,
	}
end

local function arr(...: any): { any }
	return Js.array({ ... })
end

local function elem(typeName: string?, props: any?, partial: any?): any
	return {
		type = "element",
		typeName = typeName or "CardBox",
		props = props or Js.object({}),
		partial = if partial == nil then false else partial,
	}
end

local function push(component: string, path: string, issue: any, statementId: string?): any
	local c = newCtx()
	c.currentStatementId = statementId
	V.pushValidationIssue(c, component, path, issue)
	return c.errors[1]
end

return function(it)
	it("getScalarTypeInfo reads enum, const and scalar types", function()
		T.eq(V.getScalarTypeInfo({ enum = arr("a", "b") }), { enumValues = arr("a", "b") })
		T.eq(V.getScalarTypeInfo({ const = Js.null }), { enumValues = arr(Js.null) })
		T.eq(V.getScalarTypeInfo({ const = 0 }), { enumValues = arr(0) })
		T.eq(V.getScalarTypeInfo({ type = "string" }), { expectedType = "string" })
		T.eq(V.getScalarTypeInfo({ type = "number" }), { expectedType = "number" })
		T.eq(V.getScalarTypeInfo({ type = "integer" }), { expectedType = "number" })
		T.eq(V.getScalarTypeInfo({ type = "boolean" }), { expectedType = "boolean" })
		T.eq(V.getScalarTypeInfo({ type = "array" }), {})
		T.eq(V.getScalarTypeInfo({}), {})
		-- enum wins over const and type; const wins over type
		T.eq(
			V.getScalarTypeInfo({ enum = arr("x"), const = "y", type = "number" }),
			{ enumValues = arr("x") }
		)
		T.eq(V.getScalarTypeInfo({ const = "y", type = "number" }), { enumValues = arr("y") })
		-- non-array enum is ignored, falling through
		T.eq(V.getScalarTypeInfo({ enum = "x", type = "number" }), { expectedType = "number" })
		T.eq(V.getScalarTypeInfo({ type = "date" }), {})
	end)

	it("getSchemaDefaultValue returns defaults only from objects", function()
		T.eq(V.getSchemaDefaultValue(nil), nil)
		T.eq(V.getSchemaDefaultValue(false), nil)
		T.eq(V.getSchemaDefaultValue(0), nil)
		T.eq(V.getSchemaDefaultValue(""), nil)
		T.eq(V.getSchemaDefaultValue(Js.null), nil)
		T.eq(V.getSchemaDefaultValue("string"), nil)
		T.eq(V.getSchemaDefaultValue(arr(1)), nil)
		T.eq(V.getSchemaDefaultValue({ default = "dark" }), "dark")
		T.eq(V.getSchemaDefaultValue({ default = Js.null }), Js.null)
		T.eq(V.getSchemaDefaultValue({ default = false }), false)
		T.eq(V.getSchemaDefaultValue({ default = 0 }), 0)
		T.eq(V.getSchemaDefaultValue({ default = arr(1, 2) }), arr(1, 2))
	end)

	it("getTypeFromSchema prefers refs, then enum/const, then scalar type", function()
		T.eq(V.getTypeFromSchema(nil), nil)
		T.eq(V.getTypeFromSchema(false), nil)
		T.eq(V.getTypeFromSchema("string"), nil)
		T.eq(V.getTypeFromSchema(arr(1)), nil)
		T.eq(V.getTypeFromSchema({ ["$ref"] = "#/$defs/Card" }), "Card")
		T.eq(V.getTypeFromSchema({ ["$ref"] = "#/$defs/A/B" }), "B")
		T.eq(V.getTypeFromSchema({ ["$ref"] = "" }), nil)
		T.eq(V.getTypeFromSchema({ enum = arr("a", "b") }), '"a"|"b"')
		T.eq(V.getTypeFromSchema({ enum = arr("a", 1, true, Js.null) }), '"a"|1|true|null')
		T.eq(V.getTypeFromSchema({ enum = arr() }), "")
		T.eq(V.getTypeFromSchema({ const = "fixed" }), '"fixed"')
		T.eq(V.getTypeFromSchema({ const = 3 }), "3")
		T.eq(V.getTypeFromSchema({ const = false }), "false")
		T.eq(V.getTypeFromSchema({ type = "string" }), "string")
		T.eq(V.getTypeFromSchema({ type = "integer" }), "number")
		T.eq(V.getTypeFromSchema({ type = "boolean" }), "boolean")
		T.eq(V.getTypeFromSchema({ type = "array" }), "array")
		T.eq(V.getTypeFromSchema({ type = arr("number", "string") }), nil)
		T.eq(V.getTypeFromSchema({ type = "date" }), "date")
		T.eq(V.getTypeFromSchema({ enum = arr("x"), type = "number" }), '"x"')
		T.eq(V.getTypeFromSchema({ ["$ref"] = "#/$defs/Card", enum = arr("x") }), "Card")
	end)

	it("buildParamsSignature marks required params and renders types", function()
		local params = arr(
			{ name = "title", required = true, schema = { type = "string" } },
			{ name = "subtitle", required = false, schema = { type = "string" } },
			{ name = "variant", required = false, schema = { enum = arr("a", "b") } },
			{ name = "icon", required = false },
			{ name = "count", required = true, schema = { type = "integer" } }
		)
		T.eq(
			V.buildParamsSignature("Header", params),
			'Header(title*: string, subtitle: string, variant: "a"|"b", icon, count*: number)'
		)
		T.eq(V.buildParamsSignature("Empty", arr()), "Empty()")
		-- empty enum yields an empty type string, which is falsy and omitted like TS
		T.eq(
			V.buildParamsSignature("Odd", arr({ name = "x", required = false, schema = { enum = arr() } })),
			"Odd(x)"
		)
	end)

	it("resolveInvalidValue applies default, then required, then prune", function()
		T.eq(V.resolveInvalidValue(true, nil), V.INVALID)
		T.eq(V.resolveInvalidValue(false, nil), nil)
		T.eq(V.resolveInvalidValue(true, 5), 5)
		T.eq(V.resolveInvalidValue(false, 0), 0)
		T.eq(V.resolveInvalidValue(true, false), false)
		T.eq(V.resolveInvalidValue(true, Js.null), Js.null)
		T.eq(V.resolveInvalidValue(false, "x"), "x")
		local d = arr(1)
		T.ok(rawequal(V.resolveInvalidValue(true, d), d))
	end)

	it("validateSchemaValue accepts valid nested objects without copying", function()
		local c = newCtx()
		local value = Js.object({ author = "ann", views = 3 })
		local schema = {
			type = "object",
			properties = { author = { type = "string" }, views = { type = "number" } },
			required = arr("author"),
		}
		local out = V.validateSchemaValue(value, schema, "ObjBox", "/info", c)
		T.ok(rawequal(out, value))
		T.eq(#c.errors, 0)
	end)

	it("validateSchemaValue reports leaf mismatches and prunes optional keys", function()
		local c = newCtx()
		local value = Js.object({ author = "ann", views = "lots" })
		local schema = {
			type = "object",
			properties = { author = { type = "string" }, views = { type = "number" } },
			required = arr("author"),
		}
		local out = V.validateSchemaValue(value, schema, "ObjBox", "/p", c)
		T.eq(out, { author = "ann" })
		T.eq(value.views, "lots")
		T.eq(#c.errors, 1)
		T.eq(c.errors[1], {
			code = "type-mismatch",
			component = "ObjBox",
			path = "/p/views",
			message = 'field "/p/views" expects number but got string',
		})
	end)

	it("validateSchemaValue distinguishes missing and null required keys", function()
		local schema = {
			type = "object",
			properties = { author = { type = "string" }, views = { type = "number" } },
			required = arr("author"),
		}
		local missing = newCtx()
		local r1 = V.validateSchemaValue({ views = 3 }, schema, "ObjBox", "/p", missing)
		T.ok(r1 == V.INVALID)
		T.eq(#missing.errors, 1)
		T.eq(missing.errors[1].code, "missing-required")
		T.eq(missing.errors[1].path, "/p/author")
		T.eq(missing.errors[1].message, 'missing required field "/p/author"')

		local nulled = newCtx()
		local r2 = V.validateSchemaValue({ author = Js.null, views = 3 }, schema, "ObjBox", "/p", nulled)
		T.ok(r2 == V.INVALID)
		T.eq(#nulled.errors, 1)
		T.eq(nulled.errors[1].code, "null-required")
		T.eq(nulled.errors[1].path, "/p/author")
		T.eq(nulled.errors[1].message, 'required field "/p/author" cannot be null')
	end)

	it("validateSchemaValue fills absent/null required keys from defaults silently", function()
		local schema = {
			type = "object",
			properties = { theme = { type = "string", default = "dark" } },
			required = arr("theme"),
		}
		local c1 = newCtx()
		T.eq(V.validateSchemaValue({}, schema, "DefBox", "/p", c1), { theme = "dark" })
		T.eq(#c1.errors, 0)
		local c2 = newCtx()
		T.eq(V.validateSchemaValue({ theme = Js.null }, schema, "DefBox", "/p", c2), { theme = "dark" })
		T.eq(#c2.errors, 0)
	end)

	it("validateSchemaValue substitutes defaults on invalid values while keeping errors", function()
		local c = newCtx()
		local schema = {
			type = "object",
			properties = { theme = { type = "string", default = "dark" } },
			required = arr("theme"),
		}
		local out = V.validateSchemaValue({ theme = 5 }, schema, "DefBox", "/p", c)
		T.eq(out, { theme = "dark" })
		T.eq(#c.errors, 1)
		T.eq(c.errors[1].code, "type-mismatch")
		T.eq(c.errors[1].path, "/p/theme")

		local c2 = newCtx()
		local schema2 = {
			type = "object",
			properties = {
				mode = { enum = arr("fast", "slow"), default = "fast" },
				retries = { type = "number", default = 3 },
			},
			required = arr("mode"),
		}
		local out2 =
			V.validateSchemaValue({ mode = "warp", retries = "many" }, schema2, "NestDefBox", "/cfg", c2)
		T.eq(out2, { mode = "fast", retries = 3 })
		T.eq(#c2.errors, 2)
		T.eq(c2.errors[1].message, 'field "/cfg/mode" expects one of ["fast", "slow"] but got "warp"')
		T.eq(c2.errors[2].message, 'field "/cfg/retries" expects number but got string')
	end)

	it("validateSchemaValue propagates INVALID through required edges", function()
		local c = newCtx()
		local schema = {
			type = "object",
			properties = { title = { type = "string" } },
			required = arr("title"),
		}
		local out = V.validateSchemaValue({ title = 5 }, schema, "ReqScalar", "/title", c)
		T.ok(out == V.INVALID)
		T.eq(#c.errors, 1)
		T.eq(c.errors[1].path, "/title/title")
	end)

	it("validateSchemaValue reports container-shape mismatches", function()
		local objectSchema = { type = "object", properties = {} }
		local c1 = newCtx()
		local r1 = V.validateSchemaValue("hello", objectSchema, "X", "/p", c1)
		T.ok(r1 == V.INVALID)
		T.eq(c1.errors[1].message, 'field "/p" expects object but got string')
		local c1b = newCtx()
		V.validateSchemaValue(arr(), objectSchema, "X", "/p", c1b)
		T.eq(c1b.errors[1].message, 'field "/p" expects object but got array')

		local arraySchema = { type = "array", items = { type = "string" } }
		local c2 = newCtx()
		local r2 = V.validateSchemaValue(42, arraySchema, "X", "/p", c2)
		T.ok(r2 == V.INVALID)
		T.eq(c2.errors[1].message, 'field "/p" expects array but got number')
	end)

	it("validateSchemaValue validates arrays, prunes invalid items and keeps indices", function()
		local c = newCtx()
		local schema = { type = "array", items = { type = "string" } }
		local value = arr("a", 2, "c")
		local out = V.validateSchemaValue(value, schema, "TagBox", "/p", c)
		T.eq(out, arr("a", "c"))
		T.eq(value, arr("a", 2, "c"))
		T.eq(#c.errors, 1)
		T.eq(c.errors[1], {
			code = "type-mismatch",
			component = "TagBox",
			path = "/p/1",
			message = 'field "/p/1" expects string but got number',
		})

		-- valid array returns the same reference
		local c2 = newCtx()
		local valid = arr("a", "b")
		T.ok(rawequal(V.validateSchemaValue(valid, schema, "TagBox", "/p", c2), valid))
		T.eq(#c2.errors, 0)

		-- array without items is unchecked
		local c3 = newCtx()
		local mixed = arr(1, "a", true)
		T.ok(rawequal(V.validateSchemaValue(mixed, { type = "array" }, "ListBox", "/p", c3), mixed))
		T.eq(#c3.errors, 0)

		-- tuple-style items array is ignored like TS
		local c4 = newCtx()
		local items = arr({ type = "string" })
		local v4 = arr(5)
		T.ok(rawequal(V.validateSchemaValue(v4, { type = "array", items = items }, "X", "/p", c4), v4))
		T.eq(#c4.errors, 0)
	end)

	it("validateSchemaValue validates object items in arrays", function()
		local c = newCtx()
		local schema = {
			type = "array",
			items = {
				type = "object",
				properties = { label = { type = "string" }, value = { type = "number" } },
				required = arr("label"),
			},
		}
		local good = { label = "a", value = 1 }
		local value = arr(good, { value = 2 }, { label = 1 })
		local out = V.validateSchemaValue(value, schema, "ArrBox", "/p", c)
		T.eq(#out, 1)
		T.eq(out[1], { label = "a", value = 1 })
		T.eq(#c.errors, 2)
		T.eq(c.errors[1].code, "missing-required")
		T.eq(c.errors[1].path, "/p/1/label")
		T.eq(c.errors[2].code, "type-mismatch")
		T.eq(c.errors[2].path, "/p/2/label")
	end)

	it("validateSchemaValue checks leaf scalars, const and enum", function()
		local c1 = newCtx()
		local r1 = V.validateSchemaValue(5, { type = "string" }, "X", "/p", c1)
		T.ok(r1 == V.INVALID)
		T.eq(c1.errors[1].message, 'field "/p" expects string but got number')

		local c2 = newCtx()
		T.eq(V.validateSchemaValue(1.5, { type = "integer" }, "X", "/p", c2), 1.5)
		T.eq(#c2.errors, 0)
		local c3 = newCtx()
		local r3 = V.validateSchemaValue("3", { type = "integer" }, "X", "/p", c3)
		T.ok(r3 == V.INVALID)
		T.eq(c3.errors[1].message, 'field "/p" expects number but got string')

		local c4 = newCtx()
		local r4 = V.validateSchemaValue("loose", { const = "fixed" }, "X", "/p", c4)
		T.ok(r4 == V.INVALID)
		T.eq(c4.errors[1].message, 'field "/p" expects one of ["fixed"] but got "loose"')

		local c5 = newCtx()
		local objValue = { a = 1 }
		T.ok(rawequal(V.validateSchemaValue(objValue, { enum = arr("active") }, "X", "/p", c5), objValue))
		T.eq(#c5.errors, 0)

		local c6 = newCtx()
		local enumSchema = { enum = arr("active", "inactive") }
		T.eq(V.validateSchemaValue("active", enumSchema, "X", "/p", c6), "active")
		T.eq(#c6.errors, 0)
		local c7 = newCtx()
		V.validateSchemaValue(true, enumSchema, "X", "/p", c7)
		T.eq(c7.errors[1].message, 'field "/p" expects one of ["active", "inactive"] but got true')

		local c8 = newCtx()
		T.eq(V.validateSchemaValue("x", { type = "date" }, "X", "/p", c8), "x")
		T.eq(#c8.errors, 0)
	end)

	it("validateSchemaValue skips dynamic AST nodes, nullish values and malformed schemas", function()
		local astValue = { k = "Str", v = "a" }
		local c1 = newCtx()
		T.ok(rawequal(V.validateSchemaValue(astValue, { type = "string" }, "X", "/p", c1), astValue))
		T.eq(#c1.errors, 0)

		local c2 = newCtx()
		T.eq(V.validateSchemaValue(Js.null, { type = "string" }, "X", "/p", c2), Js.null)
		T.eq(V.validateSchemaValue(nil, { type = "string" }, "X", "/p", c2), nil)
		T.eq(#c2.errors, 0)

		for _, badSchema in { nil, "string", false, arr() } do
			local c = newCtx()
			local out = V.validateSchemaValue(5, badSchema, "X", "/p", c)
			T.eq(out, 5)
			T.eq(#c.errors, 0)
		end

		local c3 = newCtx()
		local r3 = V.validateSchemaValue({ a = 1 }, { type = "object", required = "author" }, "X", "/p", c3)
		T.eq(r3, { a = 1 })
		T.eq(#c3.errors, 0)

		local c4 = newCtx()
		local r4 = V.validateSchemaValue({}, { type = "object", required = arr("a") }, "X", "/p", c4)
		T.ok(r4 == V.INVALID)
		T.eq(c4.errors[1].code, "missing-required")
		T.eq(c4.errors[1].path, "/p/a")
	end)

	it("validateSchemaValue gates required keys and enums while partial", function()
		local c1 = newCtx(true)
		local r1 = V.validateSchemaValue({}, { type = "object", required = arr("a") }, "X", "/p", c1)
		T.eq(r1, {})
		T.eq(#c1.errors, 0)

		local c2 = newCtx(true)
		local r2 = V.validateSchemaValue("act", { enum = arr("active") }, "X", "/p", c2)
		T.eq(r2, "act")
		T.eq(#c2.errors, 0)

		local c3 = newCtx(true)
		local r3 = V.validateSchemaValue(5, { type = "string" }, "X", "/p", c3)
		T.ok(r3 == V.INVALID)
		T.eq(#c3.errors, 1)
		T.eq(c3.errors[1].message, 'field "/p" expects string but got number')
	end)

	it("validateSchemaValue position-checks component elements in data slots", function()
		local card = elem("CardBox")
		local c1 = newCtx()
		local r1 = V.validateSchemaValue(card, { type = "string" }, "X", "/p", c1)
		T.ok(r1 == V.INVALID)
		T.eq(c1.errors[1].message, 'field "/p" expects string but got component "CardBox"')

		local c2 = newCtx()
		V.validateSchemaValue(card, { enum = arr("a", "b") }, "X", "/p", c2)
		T.eq(c2.errors[1].message, 'field "/p" expects a literal value but got component "CardBox"')

		local c3 = newCtx()
		V.validateSchemaValue(card, { const = "x" }, "X", "/p", c3)
		T.eq(c3.errors[1].message, 'field "/p" expects a literal value but got component "CardBox"')

		local c4 = newCtx()
		T.ok(rawequal(V.validateSchemaValue(card, {}, "X", "/p", c4), card))
		T.eq(#c4.errors, 0)

		local c5 = newCtx()
		T.ok(rawequal(V.validateSchemaValue(card, { ["$ref"] = "#/$defs/CardBox" }, "X", "/p", c5), card))
		T.eq(#c5.errors, 0)

		local c6 = newCtx()
		local composite = { anyOf = arr({ type = "string" }) }
		T.ok(rawequal(V.validateSchemaValue(card, composite, "X", "/p", c6), card))
		T.eq(#c6.errors, 0)
	end)

	it("validateSchemaValue rejects data in component-only slots", function()
		local cat = { CardBox = { params = arr() }, Box2 = { params = arr() } }
		local schema = { anyOf = arr({ ["$ref"] = "#/$defs/CardBox" }, { ["$ref"] = "#/$defs/Box2" }) }

		local cases: { any } = {
			{ { text = "a" }, "plain object" },
			{ "b", "string" },
			{ 3, "number" },
			{ arr(elem("CardBox")), "array" },
		}
		for _, case in cases do
			local c = newCtx(false, cat)
			local r = V.validateSchemaValue(case[1], schema, "SlotBox", "/children/1", c)
			T.ok(r == V.INVALID)
			T.eq(#c.errors, 1)
			T.eq(c.errors[1].message, 'field "/children/1" expects CardBox | Box2 but got ' .. case[2])
		end

		-- single $ref slot
		local c1 = newCtx(false, cat)
		local single = { ["$ref"] = "#/$defs/CardBox" }
		V.validateSchemaValue("b", single, "SlotBox", "/p", c1)
		T.eq(c1.errors[1].message, 'field "/p" expects CardBox but got string')

		-- oneOf slot and Map-like cat with :get
		local mapCat = {
			get = function(_, name: string)
				return if name == "CardBox" then { params = arr() } else nil
			end,
		}
		local c2 = newCtx(false, mapCat)
		local oneOf = { oneOf = arr({ ["$ref"] = "#/$defs/CardBox" }) }
		V.validateSchemaValue(3, oneOf, "SlotBox", "/p", c2)
		T.eq(c2.errors[1].message, 'field "/p" expects CardBox but got number')

		-- non-ref option makes the slot not component-only
		local c3 = newCtx(false, cat)
		local openSlot = { anyOf = arr({ ["$ref"] = "#/$defs/CardBox" }, { type = "string" }) }
		local value = { text = "a" }
		T.ok(rawequal(V.validateSchemaValue(value, openSlot, "SlotBox", "/p", c3), value))
		T.eq(#c3.errors, 0)

		-- ref to a non-component def is not a component slot
		local c4 = newCtx(false, cat)
		local nonComp = { ["$ref"] = "#/$defs/__schema0" }
		T.ok(rawequal(V.validateSchemaValue(value, nonComp, "SlotBox", "/p", c4), value))
		T.eq(#c4.errors, 0)
	end)

	it("pushValidationIssue formats every issue code identically", function()
		T.eq(
			push("X", "/a", { code = "type-mismatch", expected = "string", actual = "number" }).message,
			'field "/a" expects string but got number'
		)
		T.eq(
			push("Header", "/title", { code = "missing-required", signature = "Header(title*: string)" }).message,
			'missing required field "/title" — signature: Header(title*: string)'
		)
		T.eq(
			push("Header", "/title", { code = "missing-required" }).message,
			'missing required field "/title"'
		)
		T.eq(
			push("ChartBox", "/labels", { code = "null-required", signature = "ChartBox(labels*: array)" }).message,
			'required field "/labels" cannot be null — signature: ChartBox(labels*: array)'
		)
		T.eq(
			push("ChartBox", "/labels", { code = "null-required" }).message,
			'required field "/labels" cannot be null'
		)
		T.eq(
			push("Nope", "", { code = "unknown-component", available = arr("A", "B") }).message,
			'Unknown component "Nope" — not found in catalog or builtins. Available components: A, B'
		)
		T.eq(
			push("Nope", "", { code = "unknown-component" }).message,
			'Unknown component "Nope" — not found in catalog or builtins'
		)
		T.eq(
			push("Nope", "", { code = "unknown-component", available = arr() }).message,
			'Unknown component "Nope" — not found in catalog or builtins'
		)
		T.eq(
			push("Root", "", { code = "inline-reserved" }).message,
			"Root() must be declared as a top-level statement, not used inline as a value"
		)
		T.eq(
			push("Comp", "", { code = "excess-args", declared = 2, got = 4 }).message,
			"Comp takes 2 arg(s), got 4 (2 excess dropped)"
		)
		T.eq(
			push("Comp", "", { code = "excess-args", declared = 3, got = 1 }).message,
			"Comp takes 3 arg(s), got 1 (-2 excess dropped)"
		)
		T.eq(
			push("Nope", "", { code = "unknown-function" }).message,
			'Unknown function "@Nope": not a built-in or action step. The call evaluates to null'
		)
		T.eq(
			push("Query", "", { code = "query-cycle", cycle = arr("a", "b") }).message,
			"Queries a, b read each other's results, so none of them can run first. They do not run"
		)
		T.eq(
			push("Root", "", { code = "no-root", reason = "not-component" }).message,
			"root does not evaluate to a component"
		)
		T.eq(
			push("Root", "", { code = "no-root", reason = "missing" }).message,
			"No root statement, and no statement calls the root component Root"
		)
		T.eq(push("", "", { code = "no-root", reason = "missing" }).message, "No root statement")
		T.eq(
			push("Root", "", { code = "no-root", reason = "fallback" }).message,
			"No root statement. Rendering the first statement that calls the root component Root"
		)
	end)

	it("pushValidationIssue carries statementId and fallback severity", function()
		local e = push("Root", "", { code = "no-root", reason = "fallback" }, "root")
		T.eq(e, {
			code = "no-root",
			component = "Root",
			path = "",
			message = "No root statement. Rendering the first statement that calls the root component Root",
			statementId = "root",
			severity = "warning",
		})
		T.eq(e.statementId, "root")
		T.eq(e.severity, "warning")

		local normal = push("X", "/p", { code = "no-root", reason = "missing" }, "stmt")
		T.eq(normal.statementId, "stmt")
		T.eq(normal.severity, nil)
	end)

	it("enrichErrors builds hints for each error family", function()
		local schema = {
			["$defs"] = {
				Header = {
					properties = Js.ordered({
						title = { type = "string" },
						icon = { type = "string" },
					}, { "title", "icon" }),
					required = arr("title"),
				},
				Plain = {
					properties = Js.ordered({ icon = {}, title = {} }, { "icon", "title" }),
				},
				NoProps = {},
			},
		}
		local validationErrors = arr({
			code = "missing-required",
			component = "Header",
			path = "/title",
			message = 'missing required field "/title"',
			statementId = "header",
		}, {
			code = "null-required",
			component = "Plain",
			path = "/title",
			message = 'required field "/title" cannot be null',
		}, {
			code = "missing-required",
			component = "NoProps",
			path = "/x",
			message = "m",
		}, {
			code = "missing-required",
			component = "Missing",
			path = "/x",
			message = "m",
		}, {
			code = "unknown-component",
			component = "Nope",
			path = "",
			message = "u",
		}, {
			code = "inline-reserved",
			component = "Root",
			path = "",
			message = "i",
			severity = "warning",
		}, {
			code = "type-mismatch",
			component = "Header",
			path = "/title",
			message = "t",
		})
		local out = EnrichErrors.enrichErrors(validationErrors, schema, arr("Header", "Card"))
		T.eq(#out, 7)
		T.eq(out[1], {
			source = "parser",
			code = "missing-required",
			message = 'missing required field "/title"',
			component = "Header",
			path = "/title",
			statementId = "header",
			hint = "Signature: Header(title*, icon) — * marks required",
		})
		T.eq(out[2], {
			source = "parser",
			code = "null-required",
			message = 'required field "/title" cannot be null',
			component = "Plain",
			path = "/title",
			hint = "Signature: Plain(icon, title) — * marks required",
		})
		T.eq(out[3], {
			source = "parser",
			code = "missing-required",
			message = "m",
			component = "NoProps",
			path = "/x",
		})
		T.eq(out[3].hint, nil)
		T.eq(out[4], {
			source = "parser",
			code = "missing-required",
			message = "m",
			component = "Missing",
			path = "/x",
		})
		T.eq(out[4].hint, nil)
		T.eq(out[5], {
			source = "parser",
			code = "unknown-component",
			message = "u",
			component = "Nope",
			hint = "Available components: Header, Card",
		})
		T.eq(out[5].path, nil)
		T.eq(out[6], {
			source = "parser",
			code = "inline-reserved",
			message = "i",
			component = "Root",
			severity = "warning",
			hint = "Declare as a top-level statement: myVar = Root(...)",
		})
		T.eq(out[6].path, nil)
		T.eq(out[7], {
			source = "parser",
			code = "type-mismatch",
			message = "t",
			component = "Header",
			path = "/title",
		})
		T.eq(out[7].hint, nil)
	end)

	it("enrichErrors omits unknown-component hint when no component names are given", function()
		local out = EnrichErrors.enrichErrors(
			arr({
				code = "unknown-component",
				component = "Nope",
				path = "",
				message = "u",
			}),
			{},
			arr()
		)
		T.eq(out[1], {
			source = "parser",
			code = "unknown-component",
			message = "u",
			component = "Nope",
		})
		T.eq(out[1].hint, nil)
	end)

	it("types exports and isElementNode match TS", function()
		T.eq(Types.BuiltinActionType.ContinueConversation, "continue_conversation")
		T.eq(Types.BuiltinActionType.OpenUrl, "open_url")
		T.ok(Types.isElementNode(elem("CardBox")))
		T.ok(Types.isElementNode(elem("CardBox", arr())))
		T.ok(not Types.isElementNode(nil))
		T.ok(not Types.isElementNode(Js.null))
		T.ok(not Types.isElementNode(5))
		T.ok(not Types.isElementNode("x"))
		T.ok(not Types.isElementNode(arr()))
		T.ok(not Types.isElementNode({ typeName = "X", props = {}, partial = false }))
		T.ok(not Types.isElementNode({ type = "other", typeName = "X", props = {}, partial = false }))
		T.ok(not Types.isElementNode({ type = "element", typeName = 1, props = {}, partial = false }))
		T.ok(not Types.isElementNode({ type = "element", typeName = "X", partial = false }))
		T.ok(not Types.isElementNode({ type = "element", typeName = "X", props = Js.null, partial = false }))
		T.ok(not Types.isElementNode({ type = "element", typeName = "X", props = "p", partial = false }))
		T.ok(not Types.isElementNode({ type = "element", typeName = "X", props = {}, partial = "false" }))
	end)
end
