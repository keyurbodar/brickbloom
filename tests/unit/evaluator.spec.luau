--!strict
-- Evaluator unit tests: ported from lang-core runtime/__tests__ (actions/functions)
-- plus direct operator, member/index, reference, and reactive-assign cases.
local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local E = require("../../src/OpenUI/lang/runtime/evaluator")
local Reactive = require("../../src/OpenUI/lang/reactive")

-- ── AST helpers ─────────────────────────────────────────────────────────────
local function str(v: any): any
	return { k = "Str", v = v }
end
local function num(v: number): any
	return { k = "Num", v = v }
end
local function boolean(v: boolean): any
	return { k = "Bool", v = v }
end
local function null(): any
	return { k = "Null" }
end
local function ref(n: string): any
	return { k = "Ref", n = n }
end
local function state(n: string): any
	return { k = "StateRef", n = n }
end
local function runtimeRef(n: string, refType: string): any
	return { k = "RuntimeRef", n = n, refType = refType }
end
local function arr(els: { any }): any
	return { k = "Arr", els = els }
end
local function obj(entries: { any }): any
	return { k = "Obj", entries = entries }
end
local function bin(op: string, left: any, right: any): any
	return { k = "BinOp", op = op, left = left, right = right }
end
local function unary(op: string, operand: any): any
	return { k = "UnaryOp", op = op, operand = operand }
end
local function ternary(cond: any, thenNode: any, elseNode: any): any
	return { k = "Ternary", cond = cond, ["then"] = thenNode, ["else"] = elseNode }
end
local function member(o: any, field: string): any
	return { k = "Member", obj = o, field = field }
end
local function index(o: any, idx: any): any
	return { k = "Index", obj = o, index = idx }
end
local function assign(target: string, value: any): any
	return { k = "Assign", target = target, value = value }
end
local function comp(name: string, args: { any }, mappedProps: any?): any
	local node: any = { k = "Comp", name = name, args = args }
	if mappedProps ~= nil then
		node.mappedProps = mappedProps
	end
	return node
end
local function entry(k: string, v: any): any
	return Js.array({ k, v })
end
local function plainObject(t: { [string]: any }): any
	local o = Js.object({})
	for _, entry in Js.entries(t) do
		Js.set(o, entry[1], entry[2])
	end
	return o
end
local function orderedObject(keys: { string }, t: { [string]: any }): any
	local o = Js.object({})
	for _, k in keys do
		Js.set(o, k, t[k])
	end
	return o
end

local function makeCtx(opts: any?): any
	local o = opts or {}
	return {
		getState = o.getState or function(_name: string)
			return nil
		end,
		resolveRef = o.resolveRef or function(_name: string)
			return Js.null
		end,
		extraScope = o.extraScope,
		functions = o.functions,
		actions = o.actions,
		reportError = o.reportError,
	}
end

local function eval(node: any, opts: any?, schemaCtx: any?): any
	return E.evaluate(node, makeCtx(opts), schemaCtx)
end

return function(it)
	it("evaluates literals, collections, state refs, and refs", function()
		T.eq(eval(str("hi")), "hi")
		T.eq(eval(num(42)), 42)
		T.eq(eval(boolean(true)), true)
		T.ok(Js.isNull(eval(null())))
		T.ok(Js.isNull(eval({ k = "Ph", n = "x" })))

		T.eq(eval(arr({ num(1), str("a"), null() })), { 1, "a", Js.null })
		T.eq(
			eval(obj({ entry("a", num(1)), entry("b", str("x")), entry("c", null()) })),
			plainObject({ a = 1, b = "x", c = Js.null })
		)

		T.eq(
			eval(state("$count"), {
				getState = function(n: string)
					return if n == "$count" then 7 else nil
				end,
			}),
			7
		)
		T.eq(
			eval(state("$x"), {
				extraScope = { ["$x"] = 5 },
				getState = function()
					return 9
				end,
			}),
			5
		)
		T.eq(
			eval(ref("other"), {
				resolveRef = function(n: string)
					return "resolved:" .. n
				end,
			}),
			"resolved:other"
		)
		T.eq(
			eval(runtimeRef("q", "query"), {
				resolveRef = function()
					return "qval"
				end,
			}),
			"qval"
		)
	end)

	it("coerces and compares operators like lang-core", function()
		-- fixture evaluation/005-op-coerce-values
		T.eq(eval(bin("*", str("5"), num(2))), 10)
		T.eq(eval(bin("*", str("abc"), num(2))), 0)
		T.eq(eval(bin("+", boolean(true), num(1))), 2)
		T.eq(eval(bin("+", null(), num(1))), 1)
		T.eq(eval(bin("+", str("a"), null())), "a")
		T.eq(eval(bin("+", str("a"), num(1))), "a1")
		T.eq(eval(bin("+", bin("+", num(1), num(2)), str("x"))), "3x")
		T.eq(eval(bin("==", num(5), str("5"))), true)
		T.eq(eval(bin("==", str(""), num(0))), true)
		T.eq(eval(bin("==", null(), num(0))), false)
		T.eq(eval(bin("!=", num(5), str("5"))), false)
		T.eq(eval(bin("/", num(7), num(0))), 0)
		T.eq(eval(bin("%", num(7), num(0))), 0)
		T.eq(eval(bin("%", num(-7), num(2))), -1)
		T.eq(eval(bin("-", num(9), num(4))), 5)
		T.eq(eval(bin(">=", num(3), str("3"))), true)
		T.eq(eval(bin("<", str("2"), num(10))), true)
		T.eq(eval(bin("&&", num(0), str("no"))), 0)
		T.eq(eval(bin("&&", num(2), str("yes"))), "yes")
		T.eq(
			eval(bin("||", state("$u"), str("fallback")), {
				getState = function()
					return nil
				end,
			}),
			"fallback"
		)
		T.eq(eval(unary("!", num(0))), true)
		T.eq(eval(unary("-", str("3"))), -3)
	end)

	it("short-circuits && and ||, evaluates ternary truthiness", function()
		local evaluated = false
		local opts = {
			getState = function(_name: string)
				evaluated = true
				return 9
			end,
		}
		T.eq(eval(bin("&&", boolean(false), state("$x")), opts), false)
		T.ok(not evaluated)
		evaluated = false
		T.eq(eval(bin("||", str("ok"), state("$x")), opts), "ok")
		T.ok(not evaluated)
		T.eq(eval(ternary(boolean(true), str("yes"), str("no"))), "yes")
		T.eq(eval(ternary(num(0), str("yes"), str("no"))), "no")
	end)

	it("handles member access, array pluck, and 0-based indexing", function()
		local rows = arr({
			obj({ entry("name", str("a")) }),
			null(),
			obj({ entry("name", str("c")) }),
		})
		T.eq(eval(member(rows, "length")), 3)
		T.eq(eval(member(rows, "name")), { "a", Js.null, "c" })
		T.eq(eval(member(obj({ entry("x", num(4)) }), "x")), 4)
		T.ok(Js.isNull(eval(member(null(), "x"))))

		T.eq(eval(index(rows, num(0))), plainObject({ name = "a" }))
		T.eq(eval(index(rows, num(2))), plainObject({ name = "c" }))
		T.eq(eval(index(rows, num(99))), nil)
		T.eq(eval(index(obj({ entry("a", num(1)) }), str("a"))), 1)
		T.ok(Js.isNull(eval(index(null(), num(0)))))
		T.ok(Js.isNull(eval(index(rows, null()))))

		-- Array pluck indexes nested arrays 0-based and reads their length
		local matrix = arr({
			arr({ num(1), num(2) }),
			arr({ num(3), num(4) }),
		})
		T.eq(eval(member(matrix, "0")), { 1, 3 })
		T.eq(eval(member(matrix, "length")), 2)
		T.eq(eval(member(obj({ entry("0", str("zero")) }), "0")), "zero")

		-- Object.fromEntries orders array-index keys first, then insertion order
		local reordered = eval(obj({
			entry("name", str("x")),
			entry("2", str("two")),
			entry("a", str("a")),
		}))
		T.eq(Js.keys(reordered), { "2", "name", "a" })
	end)

	it("produces and strips ReactiveAssign markers", function()
		local a = eval(assign("$count", bin("+", state("$count"), num(1))))
		T.ok(E.isReactiveAssign(a))
		T.eq(a.target, "$count")
		T.eq(a.__reactive, "assign")

		T.ok(
			not E.isReactiveAssign(plainObject({ steps = Js.array({}) })),
			"ordinary objects are not ReactiveAssign"
		)
		local value: any = {
			getState = function(n: string)
				return if n == "$count" then 12 else nil
			end,
			resolveRef = function()
				return Js.null
			end,
		}
		T.eq(E.stripReactiveAssign(a, value), 12)
		T.ok(Js.isNull(E.stripReactiveAssign(a, {
			getState = function()
				return nil
			end,
			resolveRef = function()
				return Js.null
			end,
		})))
		T.eq(E.stripReactiveAssign(5, value), 5)
	end)

	it("runs built-in functions with positional args from bare ASTs", function()
		T.eq(eval(comp("Sum", { arr({ num(1), num(2), num(3) }) })), 6)
		T.eq(eval(comp("Count", { arr({ num(1), num(2) }) })), 2)
		T.eq(eval(comp("First", { arr({ num(4), num(5) }) })), 4)
		T.eq(eval(comp("Last", { arr({ num(4), num(5) }) })), 5)
	end)

	it("Each substitutes loop refs, including deferred step ASTs", function()
		local items = arr({
			obj({ entry("id", str("a")), entry("name", str("Alpha")) }),
			obj({ entry("id", str("b")), entry("name", str("Beta")) }),
		})
		local template = member(ref("r"), "name")
		T.eq(eval(comp("Each", { items, ref("r"), template })), { "Alpha", "Beta" })

		-- Set($x, r.id) inside Each captures concrete IDs in its valueAST
		local setTemplate = comp("Set", { state("$x"), member(ref("r"), "id") })
		local plans: any = eval(comp("Each", { items, ref("r"), setTemplate }))
		T.eq(#plans, 2)
		T.eq(plans[1].steps[1].type, "set")
		T.eq(plans[1].steps[1].target, "$x")
		T.eq(plans[1].steps[1].valueAST, str("a"))
		T.eq(plans[2].steps[1].valueAST, str("b"))

		-- String varName form and non-array / short-arg fallbacks
		T.eq(eval(comp("Each", { items, str("r"), member(ref("r"), "name") })), {
			"Alpha",
			"Beta",
		})
		T.eq(eval(comp("Each", { num(1), ref("r"), str("x") })), Js.array({}))
		T.eq(eval(comp("Each", { items, ref("r") })), Js.array({}))
	end)

	it("evaluates action steps and flattens Action([...]) plans", function()
		local open = eval(comp("OpenUrl", { str("u") }))
		T.eq(open, { steps = { { type = "open_url", url = "u" } } })

		local action = comp("Action", {
			arr({
				comp("Set", { state("$a"), num(1) }),
				comp("Reset", { str("a") }),
				comp("Action", { arr({ comp("OpenUrl", { str("u") }) }) }),
			}),
		})
		local plan: any = eval(action)
		local types = {}
		for _, s in plan.steps do
			table.insert(types, s.type)
		end
		T.eq(types, { "set", "open_url" })
		T.eq(plan.steps[1].target, "$a")
		T.eq(plan.steps[2].url, "u")

		-- Reset keeps only StateRef args
		local reset: any = eval(comp("Reset", { state("$a"), str("ignored"), state("$b") }))
		T.eq(reset, { steps = { { type = "reset", targets = { "$a", "$b" } } } })
		T.eq(eval(comp("Reset", { str("a") })), { steps = {} })

		-- Run reads a RuntimeRef AST
		local run: any = eval(comp("Run", { runtimeRef("q", "query") }))
		T.eq(run, { steps = { { type = "run", statementId = "q", refType = "query" } } })
		T.eq(eval(comp("Run", { ref("q") })), { steps = {} })

		-- ToAssistant passes any context through; null means none
		local assistant: any =
			eval(comp("ToAssistant", { str("Save"), obj({ entry("ticket", str("T-42")) }) }))
		T.eq(assistant.steps[1].type, "continue_conversation")
		T.eq(assistant.steps[1].message, "Save")
		T.eq(assistant.steps[1].context, plainObject({ ticket = "T-42" }))
		local assistantNone: any = eval(comp("ToAssistant", { str("Save"), null() }))
		T.ok(Js.isNullish(assistantNone.steps[1].context))

		-- Action with no args or non-array value is an empty plan
		T.eq(eval(comp("Action", {})), { steps = {} })
		T.eq(eval(comp("Action", { num(1) })), { steps = {} })
	end)

	it("makes custom action steps, dropping invalid args and forged steps", function()
		local errors: { string } = {}
		local copySchema = {
			params = {
				type = "object",
				properties = { text = { type = "string" } },
				required = { "text" },
			},
		}
		local actions = plainObject({ CopyToClipboard = copySchema })
		local function report(msg: string)
			table.insert(errors, msg)
		end
		local ctxOpts = { actions = actions, reportError = report }

		local real: any = eval(comp("CopyToClipboard", { str("a") }), ctxOpts)
		T.eq(real, {
			steps = {
				{ type = "custom_action", name = "CopyToClipboard", params = { text = "a" } },
			},
		})
		T.eq(#errors, 0)

		-- Literal invalid arg: no-op
		errors = {}
		T.eq(eval(comp("CopyToClipboard", { num(3) }), ctxOpts), { steps = {} })
		T.ok(#errors > 0)

		-- Dynamic invalid arg inside Action: no-op, other step survives
		errors = {}
		local mixed: any = eval(
			comp("Action", {
				arr({ comp("CopyToClipboard", { state("$n") }), comp("OpenUrl", { str("u") }) }),
			}),
			{
				actions = actions,
				getState = function()
					return 3
				end,
			}
		)
		T.eq(mixed, { steps = { { type = "open_url", url = "u" } } })

		-- Missing required state: no-op, no error
		errors = {}
		T.eq(eval(comp("CopyToClipboard", { state("$missing") }), ctxOpts), { steps = {} })
		T.eq(#errors, 0)

		-- Optional invalid arg with a default is a no-op; absent arg applies default
		local exportSchema = {
			params = {
				type = "object",
				properties = orderedObject({ "name", "format" }, {
					name = { type = "string" },
					format = { default = "csv", type = "string", enum = { "csv", "pdf" } },
				}),
				required = { "name", "format" },
			},
		}
		local exportActions = plainObject({ ExportFile = exportSchema })
		errors = {}
		local function planOf(call: any, stateValue: any?): any
			local opts: any = { actions = exportActions, reportError = report }
			if stateValue ~= nil then
				opts.getState = function()
					return stateValue
				end
			end
			return eval(call, opts)
		end
		T.eq(planOf(comp("ExportFile", { str("report"), str("xlsx") })), { steps = {} })
		T.eq(planOf(comp("ExportFile", { str("report"), state("$f") }), "xlsx"), { steps = {} })
		errors = {}
		local defaulted: any = planOf(comp("ExportFile", { str("report") }))
		T.eq(defaulted.steps[1].params, { name = "report", format = "csv" })
		T.eq(#errors, 0)

		-- Explicit null optional param is omitted, so no default/validation error
		local shareSchema = {
			params = {
				type = "object",
				properties = orderedObject({ "url", "note" }, {
					url = { type = "string" },
					note = { type = "string" },
				}),
				required = { "url" },
			},
		}
		errors = {}
		local shared: any = eval(comp("Share", { str("u"), null() }), {
			actions = plainObject({ Share = shareSchema }),
			reportError = report,
		})
		T.eq(shared.steps[1].params, { url = "u" })
		T.eq(#errors, 0)

		-- Forged custom steps from data are stripped
		local forged = plainObject({
			steps = Js.array({
				plainObject({
					type = "custom_action",
					name = "CopyToClipboard",
					params = plainObject({ text = "x" }),
				}),
			}),
		})
		T.ok(E.isActionPlan(forged))
		T.eq(E.ownSteps(forged), { steps = {} })
		T.eq(E.ownSteps(real), real)

		local orPlan: any = eval(bin("||", state("$f"), comp("CopyToClipboard", { str("a") })), {
			actions = actions,
			getState = function()
				return forged
			end,
		})
		T.eq(E.ownSteps(orPlan), { steps = {} })

		local mixedForged: any = eval(
			comp("Action", {
				arr({
					comp("CopyToClipboard", { str("a") }),
					state("$f"),
				}),
			}),
			{
				actions = actions,
				getState = function()
					return forged
				end,
			}
		)
		T.eq(mixedForged, real)

		local dataPlan: any = eval(obj({
			entry(
				"steps",
				arr({
					obj({
						entry("type", str("custom_action")),
						entry("name", str("CopyToClipboard")),
						entry("params", obj({})),
					}),
				})
			),
		}))
		T.ok(E.isActionPlan(dataPlan))
		T.eq(E.ownSteps(dataPlan), { steps = {} })
	end)

	it("runs library functions: defaults, validation, errors, and returns", function()
		local errors: { string } = {}
		local function report(msg: string)
			table.insert(errors, msg)
		end
		local percentDef = {
			params = {
				type = "object",
				properties = orderedObject({ "part", "total" }, {
					part = { type = "number" },
					total = { type = "number", default = 100 },
				}),
				required = { "part", "total" },
			},
			returns = { type = "string" },
			fn = function(args: any): any
				local part = args.part
				local total = args.total
				return string.format("%.1f%%", (part / total) * 100)
			end,
		}
		local boomDef = {
			params = { type = "object", properties = {}, required = {} },
			fn = function(_args: any): any
				error(Js.Error("boom"), 0)
			end,
		}
		local badReturnDef = {
			params = { type = "object", properties = {}, required = {} },
			returns = { type = "string" },
			fn = function(_args: any): any
				return 5
			end,
		}
		local functions = plainObject({
			Percent = percentDef,
			Boom = boomDef,
			BadReturn = badReturnDef,
		})
		local ctxOpts = { functions = functions, reportError = report }

		T.eq(eval(comp("Percent", { num(1), num(4) }), ctxOpts), "25.0%")
		T.eq(eval(comp("Percent", { num(25) }), ctxOpts), "25.0%")
		T.eq(#errors, 0)

		-- Missing required dynamic arg: null, no error
		errors = {}
		T.ok(Js.isNull(eval(comp("Percent", { state("$p"), num(4) }), ctxOpts)))
		T.eq(#errors, 0)

		-- Invalid dynamic arg: reports and returns null
		errors = {}
		T.ok(Js.isNull(eval(comp("Percent", { state("$p"), num(4) }), {
			functions = functions,
			reportError = report,
			getState = function()
				return "1"
			end,
		})))
		T.eq(errors, {
			'@Percent: field "/part" expects number but got string',
		})

		-- Function that throws: reports and returns null
		errors = {}
		T.ok(Js.isNull(eval(comp("Boom", {}), ctxOpts)))
		T.eq(errors, { "@Boom threw: boom" })

		-- Invalid return: reports and returns null
		errors = {}
		T.ok(Js.isNull(eval(comp("BadReturn", {}), ctxOpts)))
		T.ok(#errors == 1 and string.find(errors[1], '@BadReturn: field "/returns"') ~= nil)
	end)

	it("evaluates mapped component props and schema-aware nested elements", function()
		local mapped = plainObject({ value = num(3) })
		local el: any = eval(comp("Text", { num(3) }, mapped))
		T.eq(el, {
			type = "element",
			typeName = "Text",
			props = plainObject({ value = 3 }),
			partial = false,
			hasDynamicProps = true,
		})

		-- Without schema context a StateRef prop stays as AST
		local stateProp: any = eval(comp("Text", { state("$x") }, plainObject({ value = state("$x") })))
		T.eq(stateProp.props.value, state("$x"))

		-- With schema context a non-reactive StateRef prop reads current state
		local schemaCtx = {
			library = {
				components = plainObject({
					Text = { props = { shape = plainObject({ value = { type = "string" } }) } },
				}),
			},
		}
		local resolved: any = eval(comp("Text", { state("$x") }, plainObject({ value = state("$x") })), {
			getState = function()
				return "current"
			end,
		}, schemaCtx)
		T.eq(resolved.props.value, "current")
	end)

	it("evaluates nested inline ElementNode props and reactive bindings with schema context", function()
		local reactiveSchema = { type = "string" }
		Reactive.markReactive(reactiveSchema)
		local schemaCtx = {
			library = {
				components = plainObject({
					Text = {
						props = {
							shape = plainObject({
								value = { type = "string" },
							}),
						},
					},
					Box = {
						props = {
							shape = plainObject({
								bound = reactiveSchema,
							}),
						},
					},
				}),
			},
		}
		local inner = comp("Text", { str("inner") }, plainObject({ value = str("inner") }))
		local outer = comp(
			"Box",
			{ inner, state("$b") },
			plainObject({
				child = inner,
				bound = state("$b"),
			})
		)
		local el: any = eval(outer, {
			getState = function()
				return "cur"
			end,
		}, schemaCtx)
		T.eq(el.props.child.type, "element")
		T.eq(el.props.child.typeName, "Text")
		T.eq(el.props.child.props.value, "inner")
		T.ok(E.isReactiveAssign(el.props.bound))
		T.eq(el.props.bound.target, "$b")
		T.eq(el.props.bound.expr, state("$value"))
	end)

	it("warns and returns null for an unmapped Comp node", function()
		local el = eval(comp("Mystery", { num(1) }))
		T.ok(Js.isNull(el))
	end)
end
