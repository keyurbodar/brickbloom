--!strict
-- The canonical summary/evaluation half of lang-core's conformance.test.ts.
-- Shared by tests/conformance.spec.luau and tests/golden/evaluate.spec.luau.

local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Parser = require("../../src/OpenUI/lang/parser/parser")
local Merge = require("../../src/OpenUI/lang/parser/merge")
local Serialize = require("../../src/OpenUI/lang/parser/serialize")
local Store = require("../../src/OpenUI/lang/runtime/store")
local Evaluator = require("../../src/OpenUI/lang/runtime/evaluator")
local EvaluateTree = require("../../src/OpenUI/lang/runtime/evaluate-tree")
local Reactive = require("../../src/OpenUI/lang/reactive")
local Library = require("../../src/OpenUI/lang/library")
local Fixture = require("./fixture-library")

local Canonical = {}

local spec = Fixture.spec
local schema = Fixture.schema
local root = Fixture.root

-- ─── The test library ───

-- Implementations of library.json's functions, which a client supplies.
local function upper(args: any): any
	local text = args.text
	if Js.isNullish(text) then
		text = ""
	end
	return string.upper(Js.String(text))
end

local FUNCTIONS: { [string]: (any) -> any } = {
	Upper = upper,
}

local functions = Js.object({})
if schema.functions ~= nil then
	for _, name in Js.keys(schema.functions) do
		local f = schema.functions[name]
		local rt = Js.clone(f)
		local fn = FUNCTIONS[name]
		if fn ~= nil then
			Js.set(rt, "fn", fn)
		end
		Js.set(functions, name, rt)
	end
end

-- Names of bindable props from the printed signature (`value?: $binding<string>`).
local bindableProps: { [string]: { [string]: boolean } } = {}
for _, name in Js.keys(spec.components) do
	local signature: string = spec.components[name].signature or ""
	local bindable: { [string]: boolean } = {}
	local i = 1
	while true do
		local at = string.find(signature, "$binding<", i, true)
		if at == nil then
			break
		end
		local j = at - 1
		if string.sub(signature, j, j) == " " then
			j -= 1
		end
		if string.sub(signature, j, j) == ":" then
			j -= 1
		end
		if string.sub(signature, j, j) == "?" then
			j -= 1
		end
		local e = j
		while j >= 1 and string.match(string.sub(signature, j, j), "[%w_]") ~= nil do
			j -= 1
		end
		if j < e then
			bindable[string.sub(signature, j + 1, e)] = true
		end
		i = at + #"$binding<"
	end
	bindableProps[name] = bindable
end

local function propFields(properties: any, bindable: { [string]: boolean }): any
	local fields = Js.array({}) :: { any }
	if properties ~= nil then
		for _, key in Js.keys(properties) do
			local s: any = Js.object({ type = "any" })
			if bindable[key] then
				Reactive.markReactive(s)
			end
			table.insert(fields, Js.array({ key, s }))
		end
	end
	return fields
end

local componentDefs = Js.array({}) :: { any }
for _, name in Js.keys(spec.components) do
	local info = spec.components[name]
	local bindable = bindableProps[name] or {}
	local def = schema["$defs"][name]
	local properties = if def ~= nil then def.properties else nil
	table.insert(
		componentDefs,
		Library.defineComponent({
			name = name,
			description = info.description or "",
			props = propFields(properties, bindable),
			component = Js.null,
		})
	)
end

local actionDefs = Js.array({}) :: { any }
if schema.actions ~= nil then
	for _, name in Js.keys(schema.actions) do
		local a = schema.actions[name]
		local properties = if a.params ~= nil then a.params.properties else nil
		table.insert(
			actionDefs,
			Library.defineAction({
				name = name,
				description = a.description or "",
				params = propFields(properties, {}),
			})
		)
	end
end

local library: any = Library.createLibrary({
	components = componentDefs,
	actions = actionDefs,
	root = root,
})
library.toJSONSchema = function(): any
	return schema
end
Canonical.library = library
Canonical.functions = functions
Canonical.schema = schema
Canonical.root = root

local actionParams: { [string]: { string } } = {}
if schema.actions ~= nil then
	for _, name in Js.keys(schema.actions) do
		local a = schema.actions[name]
		local props = if a.params ~= nil then a.params.properties else nil
		if props ~= nil then
			actionParams[name] = Js.keys(props)
		else
			actionParams[name] = Js.array({}) :: any
		end
	end
end

local function parse(text: string): any
	return Parser.createParser(schema, root).parse(text)
end
Canonical.parse = parse
Canonical.mergeStatements = Merge.mergeStatements

-- ─── Summary (README, "How the tree is summarized") ───

local summarizeAction: (any, any) -> any

local function summarize(v: any, ev: any): any
	if Js.isNullish(v) then
		return Js.null
	end
	if type(v) ~= "table" then
		return v
	end
	if Js.isArray(v) then
		local out = Js.array({}) :: { any }
		for _, x in v do
			table.insert(out, summarize(x, ev))
		end
		return out
	end
	local o = v
	if o.type == "element" then
		local entries = Js.array({}) :: { any }
		for _, entry in Js.entries(o.props or {}) do
			local k = entry[1]
			local s = summarize(entry[2], ev)
			if not Js.isNull(s) then
				table.insert(entries, Js.array({ k, s }))
			end
		end
		return Js.object({
			type = o.typeName,
			props = Js.fromEntries(entries),
		})
	end
	if Js.isArray(o.steps) then
		local actions = Js.array({}) :: { any }
		for _, s in o.steps do
			table.insert(actions, summarizeAction(s, ev))
		end
		return Js.object({ actions = actions })
	end
	if o.__reactive == "assign" then
		return Js.object({ ["$binding"] = o.target })
	end
	local entries = Js.array({}) :: { any }
	for _, entry in Js.entries(o) do
		table.insert(entries, Js.array({ entry[1], summarize(entry[2], ev) }))
	end
	return Js.fromEntries(entries)
end

summarizeAction = function(s: any, ev: any): any
	local kind = s.type
	if kind == "continue_conversation" then
		local args: { any }
		if Js.isNullish(s.context) then
			args = Js.array({ s.message })
		else
			args = Js.array({ s.message, s.context })
		end
		return Js.object({ action = "ToAssistant", args = args })
	elseif kind == "open_url" then
		return Js.object({ action = "OpenUrl", args = Js.array({ s.url }) })
	elseif kind == "set" then
		local value = ev(s.valueAST)
		if Js.isNullish(value) then
			value = Js.null
		end
		return Js.object({ action = "Set", args = Js.array({ s.target, value }) })
	elseif kind == "reset" then
		return Js.object({ action = "Reset", args = s.targets })
	elseif kind == "run" then
		return Js.object({ action = "Run", args = Js.array({ s.statementId }) })
	end
	local params = if not Js.isNullish(s.params) then s.params else Js.object({})
	local keys = actionParams[s.name]
	if keys == nil then
		keys = Js.keys(params)
	end
	local args = Js.array({}) :: { any }
	for _, k in keys do
		table.insert(args, summarize(params[k], ev))
	end
	return Js.object({ action = s.name, args = args })
end

-- ─── Evaluation result ───

local function evaluateResult(result: any): any
	local store = Store.createStore()
	local declarations = result.stateDeclarations
	if Js.isNullish(declarations) then
		declarations = Js.object({})
	end
	store.initialize(declarations, Js.object({}))

	local ctx: any = {}
	ctx.getState = function(name: string): any
		local value = store.get(name)
		if Js.isNullish(value) then
			return Js.null
		end
		return value
	end
	ctx.resolveRef = function(name: string): any
		local queries = result.queryStatements or {}
		for _, q in queries do
			if q.statementId == name then
				if q.defaultsAST then
					return Evaluator.evaluate(q.defaultsAST, ctx)
				end
				return Js.null
			end
		end
		local mutations = result.mutationStatements or {}
		for _, m in mutations do
			if m.statementId == name then
				return Js.object({
					status = "idle",
					data = Js.null,
					error = Js.null,
				})
			end
		end
		return Js.null
	end
	ctx.functions = functions
	ctx.actions = schema.actions

	local runtimeErrors = Js.array({}) :: { any }
	local tree = EvaluateTree.evaluateRoot(result, {
		ctx = ctx,
		library = library,
		store = store,
		errors = runtimeErrors,
	})

	local errorObjects = Js.array({}) :: { any }
	local parserErrors = if result.meta ~= nil and result.meta.errors ~= nil then result.meta.errors else {}
	for _, e in parserErrors do
		local obj = Js.object({ source = "parser" })
		for _, entry in Js.entries(e) do
			local k = entry[1]
			local v = entry[2]
			if v ~= nil then
				Js.set(obj, k, v)
			end
		end
		if Js.truthy(e.path) then
			Js.set(obj, "path", e.path)
		else
			obj.path = nil
		end
		table.insert(errorObjects, obj)
	end
	for _, err in runtimeErrors do
		table.insert(errorObjects, err)
	end

	local errors = Js.array({}) :: { any }
	for _, e in errorObjects do
		local entry: any = { code = e.code }
		if e.statementId ~= nil then
			entry.statementId = e.statementId
		end
		table.insert(errors, Js.object(entry))
	end

	local ev = function(ast: any): any
		return Evaluator.evaluate(ast, ctx)
	end

	local state = result.stateDeclarations
	if Js.isNullish(state) then
		state = Js.object({})
	end
	local unresolved = if result.meta ~= nil and result.meta.unresolved ~= nil
		then result.meta.unresolved
		else Js.array({})
	local orphans = if result.meta ~= nil and result.meta.orphaned ~= nil
		then result.meta.orphaned
		else Js.array({})
	local incomplete = if result.meta ~= nil then result.meta.incomplete else false

	return {
		tree = if tree == nil then Js.null else tree,
		root = summarize(tree, ev),
		errors = errors,
		errorObjects = errorObjects,
		unresolved = unresolved,
		orphans = orphans,
		incomplete = incomplete,
		state = state,
	}
end
Canonical.evaluateResult = evaluateResult

-- The exact object tools/oracle/gen.mjs writes into tests/golden/evaluate.json.
function Canonical.evaluateSource(src: string): any
	local result = evaluateResult(parse(src))
	local tree = result.tree
	local serialized: any = Js.null
	if tree ~= nil and not Js.isNull(tree) then
		local ok, text = pcall(Serialize.jsonToOpenUI, tree, library)
		if ok and text ~= nil then
			serialized = text
		end
	end
	return Js.object({
		tree = tree,
		root = result.root,
		errors = result.errors,
		unresolved = result.unresolved,
		orphans = result.orphans,
		incomplete = result.incomplete,
		state = result.state,
		serialized = serialized,
	})
end

Canonical.json = function(v: any): any
	if v == nil then
		return Js.null
	end
	return Json.roundtrip(v)
end

return Canonical
