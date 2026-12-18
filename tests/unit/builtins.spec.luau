--!strict
local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local B = require("../../src/OpenUI/lang/parser/builtins")
local F = require("../../src/OpenUI/lang/functions")
local Signature = require("../../src/OpenUI/lang/signature")
local Reactive = require("../../src/OpenUI/lang/reactive")

local function arr(...: any): { any }
	return Js.array({ ... })
end

local function call(name: string, args: any): any
	return B.BUILTINS[name].fn(args)
end

local function obj(fields: any): any
	local properties = Js.object({})
	local order = arr()
	local required = arr()
	for _, field in fields do
		properties[field.name] = field.schema
		table.insert(order, field.name)
		if not field.optional then
			table.insert(required, field.name)
		end
	end
	Js.ordered(properties, order)
	return Js.object({
		type = "object",
		properties = properties,
		required = required,
		order = order,
	})
end

return function(it)
	it("toNumber coerces like the TS builtin", function()
		T.eq(B.toNumber(3.5), 3.5)
		T.eq(B.toNumber("42"), 42)
		T.eq(B.toNumber("0x10"), 16)
		T.eq(B.toNumber("abc"), 0)
		T.eq(B.toNumber(""), 0)
		T.eq(B.toNumber(true), 1)
		T.eq(B.toNumber(false), 0)
		T.eq(B.toNumber(Js.null), 0)
		T.eq(B.toNumber(nil), 0)
		T.eq(B.toNumber(Js.object({})), 0)
	end)

	it("Count returns array length or 0", function()
		T.eq(call("Count", { array = arr(1, 2, 3) }), 3)
		T.eq(call("Count", { array = arr() }), 0)
		T.eq(call("Count", { array = "abc" }), 0)
		T.eq(call("Count", {}), 0)
	end)

	it("First and Last return elements or Js.null", function()
		T.eq(call("First", { array = arr(1, 2, 3) }), 1)
		T.eq(call("First", { array = arr(Js.null, 2) }), Js.null)
		T.eq(call("First", { array = arr() }), Js.null)
		T.eq(call("First", { array = "abc" }), Js.null)

		T.eq(call("Last", { array = arr(1, 2, 3) }), 3)
		T.eq(call("Last", { array = arr(1, Js.null) }), Js.null)
		T.eq(call("Last", { array = arr() }), Js.null)
		T.eq(call("Last", { array = "abc" }), Js.null)
	end)

	it("Sum, Avg, Min and Max coerce values", function()
		T.eq(call("Sum", { numbers = arr(1, "2", true, Js.null) }), 4)
		T.eq(call("Sum", { numbers = arr() }), 0)
		T.eq(call("Sum", { numbers = "no" }), 0)

		T.eq(call("Avg", { numbers = arr(1, 2, "6") }), 3)
		T.eq(call("Avg", { numbers = arr() }), 0)
		T.eq(call("Avg", { numbers = arr(1, "2", true, Js.null) }), 1)

		T.eq(call("Min", { numbers = arr(3, "1", 2) }), 1)
		T.eq(call("Min", { numbers = arr() }), 0)
		T.eq(call("Min", { numbers = "no" }), 0)

		T.eq(call("Max", { numbers = arr(3, "1", 2) }), 3)
		T.eq(call("Max", { numbers = arr() }), 0)
		T.eq(call("Max", { numbers = "no" }), 0)
	end)

	it("Sort sorts stably by value or field, asc and desc", function()
		T.eq(call("Sort", { array = arr(3, 11, 2) }), arr(2, 3, 11))
		T.eq(call("Sort", { array = arr(3, 11, 2), field = "", direction = "desc" }), arr(11, 3, 2))
		T.eq(call("Sort", { array = arr("b", "A", "a"), field = "" }), arr("a", "A", "b"))

		local rows = arr(Js.object({ n = "10" }), Js.object({ n = "2" }), Js.object({ n = "a" }))
		T.eq(
			call("Sort", { array = rows, field = "n" }),
			arr(Js.object({ n = "2" }), Js.object({ n = "10" }), Js.object({ n = "a" }))
		)

		local stableRows = arr(
			Js.object({ k = 1, id = "a" }),
			Js.object({ k = 1, id = "b" }),
			Js.object({ k = 0, id = "c" })
		)
		T.eq(
			call("Sort", { array = stableRows, field = "k" }),
			arr(
				Js.object({ k = 0, id = "c" }),
				Js.object({ k = 1, id = "a" }),
				Js.object({ k = 1, id = "b" })
			)
		)

		local nested = arr(
			Js.object({ state = Js.object({ name = "b" }) }),
			Js.object({ state = Js.object({ name = "a" }) })
		)
		T.eq(
			call("Sort", { array = nested, field = "state.name" }),
			arr(
				Js.object({ state = Js.object({ name = "a" }) }),
				Js.object({ state = Js.object({ name = "b" }) })
			)
		)

		local original = arr(2, 1)
		T.eq(call("Sort", { array = original }), arr(1, 2))
		local notArray = Js.object({ x = 1 })
		T.eq(call("Sort", { array = notArray, field = "x" }), notArray)
	end)

	it("Filter supports every operator and field paths", function()
		T.eq(
			call("Filter", {
				array = arr(Js.object({ a = 1 }), Js.object({ a = "1" }), Js.object({ a = Js.null })),
				field = "a",
				operator = "==",
				value = 1,
			}),
			arr(Js.object({ a = 1 }), Js.object({ a = "1" }))
		)
		T.eq(
			call("Filter", {
				array = arr(1, "2", 3, 1),
				field = "",
				operator = "!=",
				value = 1,
			}),
			arr("2", 3)
		)
		T.eq(call("Filter", { array = arr(1, 2, 3), field = "", operator = ">=", value = 2 }), arr(2, 3))
		T.eq(call("Filter", { array = arr(1, 2, 3), field = "", operator = ">", value = 2 }), arr(3))
		T.eq(call("Filter", { array = arr(1, 2, 3), field = "", operator = "<", value = 2 }), arr(1))
		T.eq(call("Filter", { array = arr(1, 2, 3), field = "", operator = "<=", value = 2 }), arr(1, 2))
		T.eq(
			call("Filter", {
				array = arr(Js.object({ a = "x" }), Js.object({ a = "xy" }), Js.object({ a = Js.null })),
				field = "a",
				operator = "contains",
				value = "y",
			}),
			arr(Js.object({ a = "xy" }))
		)
		T.eq(
			call("Filter", {
				array = arr(
					Js.object({ state = Js.object({ score = 2 }) }),
					Js.object({ state = Js.object({ score = 5 }) })
				),
				field = "state.score",
				operator = ">",
				value = 3,
			}),
			arr(Js.object({ state = Js.object({ score = 5 }) }))
		)
		T.eq(call("Filter", { array = arr(1, 2), field = "", operator = "bogus", value = 1 }), arr())
		T.eq(call("Filter", { array = "no", field = "", operator = "==", value = 1 }), arr())
	end)

	it("Round, Abs, Floor and Ceil work on numbers and nested lists", function()
		T.eq(call("Round", { number = 2.5 }), 3)
		T.eq(call("Round", { number = -2.5 }), -2)
		T.eq(call("Round", { number = -1.5 }), -1)
		T.eq(call("Round", { number = 1.2345, decimals = 2 }), 1.23)
		T.eq(call("Round", { number = arr(1.234, -1.235), decimals = 2 }), arr(1.23, -1.24))
		T.eq(call("Round", { number = 1.6, decimals = Js.null }), 2)
		T.eq(call("Round", { number = arr(arr(1.234), 2.345), decimals = 2 }), arr(arr(1.23), 2.35))

		T.eq(call("Abs", { number = -3.5 }), 3.5)
		T.eq(call("Abs", { number = arr(-1, 2, -3.5) }), arr(1, 2, 3.5))
		T.eq(call("Floor", { number = 1.9 }), 1)
		T.eq(call("Floor", { number = arr(1.9, -1.1) }), arr(1, -2))
		T.eq(call("Ceil", { number = 1.1 }), 2)
		T.eq(call("Ceil", { number = arr(1.1, -1.9) }), arr(2, -1))
	end)

	it("Each is lazy and has no fn", function()
		local each = B.BUILTINS.Each
		T.ok(each.lazy)
		T.eq(each.fn, nil)
		T.eq(each.params.order, arr("array", "varName", "template"))
		T.eq(each.params.required, arr("array", "varName", "template"))
		T.eq(B.BUILTIN_CALLS.get("Each").lazy, true)
		T.eq(B.BUILTIN_CALLS.get("Each").kind, "function")
	end)

	it("exports builtins, steps, call defs and reserved calls", function()
		T.eq(B.ACTION_STEPS, {
			Run = "run",
			ToAssistant = "continue_conversation",
			OpenUrl = "open_url",
			Set = "set",
			Reset = "reset",
		})
		T.eq(
			table.concat(Js.keys(B.BUILTINS), ","),
			"Count,First,Last,Sum,Avg,Min,Max,Sort,Filter,Round,Abs,Floor,Ceil,Each"
		)
		T.eq(table.concat(Js.keys(B.BUILTIN_STEPS), ","), "Run,ToAssistant,OpenUrl,Set,Reset")
		T.ok(B.action() == B.action())
		T.ok(B.ACTION_DEFS.ActionExpression == B.action())
		T.ok(B.ACTION_DEFS.OpenUrl == B.steps.OpenUrl.ref)
		T.ok(B.ACTION_DEFS.ToAssistant == B.steps.ToAssistant.ref)

		T.ok(B.isBuiltin("Sum"))
		T.ok(B.isBuiltin("OpenUrl"))
		T.ok(B.isBuiltin("Action"))
		T.ok(not B.isBuiltin("Nope"))
		T.ok(B.isStep("OpenUrl"))
		T.ok(B.isStep("Action"))
		T.ok(not B.isStep("Sum"))
		T.ok(not B.isStep("Custom"))
		T.ok(B.isStep("Custom", { Custom = true }))
		T.eq(B.RESERVED_CALLS, { Query = "Query", Mutation = "Mutation" })
		T.ok(B.isReservedCall("Query"))
		T.ok(B.isReservedCall("Mutation"))
		T.ok(not B.isReservedCall("Run"))

		local sumCall = B.BUILTIN_CALLS.get("Sum")
		T.eq(sumCall.kind, "function")
		T.eq(sumCall.builtin, true)
		T.eq(sumCall.params, arr({ name = "numbers", required = false }))
		T.eq(B.BUILTIN_CALLS.Sum, sumCall)
		T.eq(B.BUILTIN_CALLS.has("Sum"), true)
		T.eq(B.BUILTIN_CALLS.has("Nope"), false)

		local actionCall = B.BUILTIN_CALLS.get("Action")
		T.eq(actionCall.kind, "action")
		T.eq(actionCall.lazy, true)
		T.eq(actionCall.params, arr({ name = "steps", required = true }))
		T.eq(B.getCallDefs(nil), B.BUILTIN_CALLS)
		local customMap = {
			callDefs = {
				get = function()
					return "custom"
				end,
				has = function()
					return true
				end,
			},
		}
		T.ok(B.getCallDefs(customMap) == customMap.callDefs)
	end)

	it("action steps keep TS behavior", function()
		T.eq(
			B.BUILTIN_STEPS.ToAssistant.step({ message = "hi" }),
			{ type = "continue_conversation", message = "hi" }
		)
		local withContext = B.BUILTIN_STEPS.ToAssistant.step({
			message = "Save",
			context = Js.object({ ticket = "T-42" }),
		})
		T.eq(withContext, {
			type = "continue_conversation",
			message = "Save",
			context = Js.object({ ticket = "T-42" }),
		})
		T.eq(table.concat(Js.keys(withContext), ","), "type,message,context")
		local falseContext = B.BUILTIN_STEPS.ToAssistant.step({ message = "hi", context = false })
		T.eq(falseContext.context, false)
		local zeroContext = B.BUILTIN_STEPS.ToAssistant.step({ message = "hi", context = 0 })
		T.eq(zeroContext.context, 0)
		local nullContext = B.BUILTIN_STEPS.ToAssistant.step({ message = "hi", context = Js.null })
		T.eq(nullContext, { type = "continue_conversation", message = "hi" })
		T.eq(nullContext.context, nil)

		T.eq(B.BUILTIN_STEPS.OpenUrl.step({ url = 123 }), { type = "open_url", url = "123" })
		T.eq(B.BUILTIN_STEPS.OpenUrl.step({ url = Js.null }), { type = "open_url", url = "" })

		T.ok(B.BUILTIN_STEPS.Run.lazy)
		T.eq(B.BUILTIN_STEPS.Run.step, nil)
		T.ok(B.BUILTIN_STEPS.Set.lazy)
		T.eq(B.BUILTIN_STEPS.Set.step, nil)
		T.ok(B.BUILTIN_STEPS.Reset.lazy)
		T.eq(B.BUILTIN_STEPS.Reset.step, nil)
	end)

	it("schemas yield the same prompt signatures as TS", function()
		local expected: { [string]: string } = {
			Count = "Count(array: any[]) → number",
			First = "First(array: any[]) → any",
			Last = "Last(array: any[]) → any",
			Sum = "Sum(numbers: number[]) → number",
			Avg = "Avg(numbers: number[]) → number",
			Min = "Min(numbers: number[]) → number",
			Max = "Max(numbers: number[]) → number",
			Sort = 'Sort(array: any[], field: string, direction?: "asc" | "desc") → any[]',
			Filter = 'Filter(array: any[], field: string, operator: "==" | "!=" | ">" | "<" | ">=" | "<=" | "contains", value: any) → any[]',
			Round = "Round(number: number | number[], decimals?: number) → number | number[]",
			Abs = "Abs(number: number | number[]) → number | number[]",
			Floor = "Floor(number: number | number[]) → number | number[]",
			Ceil = "Ceil(number: number | number[]) → number | number[]",
			Each = "Each(array: any[], varName: string, template: any)",
		}
		for name, signature in expected do
			local def = B.BUILTINS[name]
			T.eq(Signature.schemaSignature(def.name, def.params, def.returns), signature, name)
		end
	end)

	it("signature tags, reactivity and functions work", function()
		local stringSchema = Js.object({ type = "string" })
		local reactiveString = Js.object({ type = "string" })
		T.ok(Reactive.reactive(reactiveString) == reactiveString)
		T.ok(Reactive.isReactiveSchema(reactiveString))
		T.ok(not Reactive.isReactiveSchema(stringSchema))
		T.ok(not Reactive.isReactiveSchema(Js.null))

		local params = obj({
			{ name = "value", schema = reactiveString },
			{ name = "label", schema = stringSchema, optional = true },
			{ name = "items", schema = Js.object({ type = "array", items = stringSchema }) },
		})
		T.eq(
			Signature.schemaSignature("Widget", params),
			"Widget(value: $binding<string>, label?: string, items: string[])"
		)

		local shared = Js.object({ type = "number" })
		Signature.tagSchemaId(shared, "Score")
		T.eq(Signature.jsonSchemaNames.get(shared), "Score")
		T.eq(Signature.jsonSchemaNames[shared], "Score")
		T.eq(
			Signature.schemaSignature("Card", obj({ { name = "score", schema = shared } })),
			"Card(score: Score)"
		)
		local clone = Js.clone(shared)
		Signature.copySchemaTags(shared, clone)
		T.eq(
			Signature.schemaSignature("Card", obj({ { name = "score", schema = clone } })),
			"Card(score: Score)"
		)
		T.eq(Signature.jsonSchemaNames[clone], nil)

		local union = Js.object({
			anyOf = arr(Js.object({ type = "string" }), Js.object({ type = "number" })),
		})
		T.eq(#Signature.getUnionOptions(union), 2)
		T.eq(Signature.getZodDef(union), union)
		T.eq(Signature.unwrap(union), union)

		local fn = F.defineFunction({
			name = "Double",
			description = "Doubles a number",
			params = obj({ { name = "n", schema = Js.object({ type = "number" }) } }),
			returns = Js.object({ type = "number" }),
			fn = function(args: any): number
				return args.n * 2
			end,
		})
		T.eq(fn.name, "Double")
		T.eq(fn.fn({ n = 3 }), 6)
		T.throws(function()
			F.defineFunction({
				name = "Bad",
				description = "",
				params = Js.object({ type = "string" }),
			})
		end, "params must be a z.object%(%)")
		T.throws(function()
			Signature.assertV4Schema({ _def = {} }, "Bad")
		end, "Zod 3")
		local v4Ok = pcall(function()
			Signature.assertV4Schema({ _def = {}, _zod = {} }, "Good")
		end)
		T.ok(v4Ok)

		local actionParams = obj({ { name = "text", schema = stringSchema } })
		local actionDef = F.defineAction({
			name = "CopyToClipboard",
			description = "Copies text",
			params = actionParams,
		})
		T.eq(actionDef.name, "CopyToClipboard")
		T.eq(actionDef.ref.type, "object")
		T.eq(actionDef.ref.required, arr("type", "params"))
		T.eq(actionDef.ref.properties.type, { type = "string", const = "CopyToClipboard" })
		T.ok(actionDef.ref.properties.params == actionParams)
	end)
end
