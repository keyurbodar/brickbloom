--!nonstrict
-- Integration: every example answer in library/examples/*.oui and library/prompt.md renders
-- through the real Brickbloom component library, streams in 16-byte chunks, lays out at
-- 390x844, and has every interactive control exercised against a real Session + mock Roblox.

local fs = require("@lune/fs")
local taskLib = require("@lune/task")
local R = require("../mock/roblox")
local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Evaluator = require("../../src/OpenUI/lang/runtime/evaluator")

-- Install the Roblox datatypes the component modules and themes read at load time.
local g: any = getfenv(0)
local function install(name: string, value: any)
	if rawget(g, name) == nil then
		rawset(g, name, value)
	end
end
install("Color3", R.Color3)
install("Font", R.Font)
install("Enum", R.Enum)
install("UDim2", R.UDim2)
install("UDim", R.UDim)
install("Vector2", R.Vector2)
install("Vector3", R.Vector3)
install("ColorSequence", R.ColorSequence)
install("ColorSequenceKeypoint", R.ColorSequenceKeypoint)
install("NumberSequence", R.NumberSequence)
install("NumberSequenceKeypoint", R.NumberSequenceKeypoint)
install("Rect", R.Rect)
install("TweenInfo", R.TweenInfo)
install("CFrame", R.CFrame)
install("NumberRange", R.NumberRange)
install("BrickColor", R.BrickColor)
install("Instance", R.Instance)
install("game", R.game)
if rawget(g, "task") == nil then
	rawset(g, "task", taskLib)
end

local Themes = require("../../src/OpenUI/themes")
local Components = require("../../src/OpenUI/components")
local Session = require("../../src/OpenUI/render/session")

local library = Components.create({
	actions = Json.decode(fs.readFile("library/games/blacksmith.actions.json")),
})
local theme = Themes.fantasy

local VIEWPORT = R.Vector2.new(390, 844)

local CONTROL_TYPES = {
	Input = true,
	Select = true,
	Toggle = true,
	Slider = true,
	Stepper = true,
}
local ACTION_TYPES = {
	Button = true,
	Choice = true,
	ItemTile = true,
	Confirm = true,
	Quest = true,
	Form = true,
}
local INTERACTIVE_TYPES = {
	Tabs = true,
	Input = true,
	Select = true,
	Toggle = true,
	Slider = true,
	Stepper = true,
	Button = true,
	Choice = true,
	ItemTile = true,
	Confirm = true,
	Quest = true,
	Form = true,
}
local METADATA_TYPES = {
	Tab = true,
	SelectItem = true,
	Series = true,
}

local function priorityOf(typeName: string): number
	if typeName == "Tabs" then
		return 1
	elseif CONTROL_TYPES[typeName] then
		return 2
	elseif typeName == "Form" then
		return 3
	elseif ACTION_TYPES[typeName] then
		return 4
	end
	return 99
end

local function isNullish(v: any): boolean
	return v == nil or v == Js.null
end

local function showValue(v: any): string
	if v == nil then
		return "nil"
	end
	if v == Js.null then
		return "null"
	end
	if type(v) == "string" then
		return string.format("%q", v)
	end
	if type(v) == "table" then
		local ok, s = pcall(Json.encode, v)
		if ok then
			return s
		end
	end
	return tostring(v)
end

local function valueEquals(a: any, b: any): boolean
	if isNullish(a) and isNullish(b) then
		return true
	end
	return Js.deepEqual(a, b)
end

local function unwrapValue(v: any): any
	if type(v) == "table" and v ~= Js.null and v.value ~= nil then
		return v.value
	end
	return v
end

local function storedField(session: any, formName: string?, fieldName: string): (any, any)
	local store = session.view.store
	if formName ~= nil and formName ~= "" then
		local formData = store.get(formName)
		if type(formData) == "table" and formData ~= Js.null then
			local raw = formData[fieldName]
			return unwrapValue(raw), formData
		end
		return nil, formData
	end
	local raw = store.get(fieldName)
	return unwrapValue(raw), raw
end

local function boundTarget(props: any): string?
	local value = props.value
	if
		type(value) == "table"
		and value ~= Js.null
		and value.__reactive == "assign"
		and type(value.target) == "string"
	then
		return value.target
	end
	return nil
end

local function findOwnHost(rec: any, className: string?, name: string?): any
	for _, inst in ipairs(rec.ownHosts) do
		local okClass, cls = pcall(function()
			return inst.ClassName
		end)
		local okName, instName = pcall(function()
			return inst.Name
		end)
		if
			okClass
			and okName
			and (className == nil or cls == className)
			and (name == nil or instName == name)
		then
			return inst
		end
	end
	return nil
end

local function collectTexts(instances: { any }): { string }
	local out: { string } = {}
	local visited: { [any]: boolean } = {}
	local function visit(inst: any)
		if visited[inst] then
			return
		end
		visited[inst] = true
		local okText, isText = pcall(function()
			return inst:IsA("TextLabel") or inst:IsA("TextButton")
		end)
		if okText and isText then
			local okRead, text = pcall(function()
				return inst.Text
			end)
			if okRead and type(text) == "string" then
				table.insert(out, text)
			end
		end
		local okChildren, children = pcall(function()
			return inst:GetChildren()
		end)
		if okChildren then
			for _, child in ipairs(children) do
				visit(child)
			end
		end
	end
	for _, inst in ipairs(instances) do
		visit(inst)
	end
	return out
end

local function textSnapshot(parent: any): { string }
	local out: { string } = {}
	local function visit(inst: any)
		for _, child in ipairs(inst:GetChildren()) do
			local okText, isText = pcall(function()
				return child:IsA("TextLabel") or child:IsA("TextButton")
			end)
			if okText and isText then
				local okRead, text = pcall(function()
					return child.Text
				end)
				if okRead and type(text) == "string" then
					table.insert(out, tostring(child.Name) .. ":" .. text)
				end
			end
			visit(child)
		end
	end
	visit(parent)
	return out
end

local function finiteNonNegative(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge and x >= -1e-6
end

local function finiteNumber(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function readOptionList(items: any): { any }
	local out: { any } = {}
	if type(items) ~= "table" or items == Js.null then
		return out
	end
	local list: { any } = {}
	if Js.isArray(items) or #items > 0 then
		for _, item in ipairs(items) do
			table.insert(list, item)
		end
	else
		table.insert(list, items)
	end
	for _, item in ipairs(list) do
		if type(item) == "table" and item ~= Js.null then
			local source = item.props
			if type(source) ~= "table" or source == Js.null then
				source = item
			end
			local value = source.value
			local label = source.label
			if isNullish(value) and not isNullish(label) then
				value = label
			end
			if isNullish(label) then
				label = value
			end
			if not isNullish(value) then
				table.insert(out, {
					value = tostring(value),
					label = tostring(if label ~= nil then label else value),
					statementId = if type(item) == "table" then item.statementId else nil,
				})
			end
		end
	end
	return out
end

local function expectedComponents(source: string): { any }
	local out: { any } = {}
	local seen: { [string]: boolean } = {}
	for line in string.gmatch(source, "[^\n]+") do
		local stmt, typeName = string.match(line, "^%s*([%a_][%w_]*)%s*=%s*([%a_][%w_]*)%s*%(")
		if stmt ~= nil and typeName ~= nil and library.components[typeName] ~= nil and not seen[stmt] then
			seen[stmt] = true
			table.insert(out, { statement = stmt, typeName = typeName })
		end
	end
	return out
end

local function loadExamples(): { any }
	local out: { any } = {}
	local names = fs.readDir("library/examples")
	table.sort(names)
	for _, name in ipairs(names) do
		if string.sub(name, -4) == ".oui" then
			local path = "library/examples/" .. name
			table.insert(out, { name = path, source = fs.readFile(path) })
		end
	end
	local prompt = fs.readFile("library/prompt.md")
	local fence = string.find(prompt, "```json", 1, true)
	if fence ~= nil then
		local contentStart = string.find(prompt, "\n", fence, true)
		local finish = string.find(prompt, "```", contentStart, true)
		if contentStart ~= nil and finish ~= nil then
			local block = string.sub(prompt, contentStart + 1, finish - 1)
			local decoded = Json.decode(block)
			if type(decoded) == "table" and type(decoded.examples) == "table" then
				for index, source in ipairs(decoded.examples) do
					table.insert(out, {
						name = "library/prompt.md#example-" .. tostring(index),
						source = tostring(source),
					})
				end
			end
		end
	end
	return out
end

local EXAMPLES = loadExamples()

local function runExample(example: any): any
	local expected = expectedComponents(example.source)
	local failures: { any } = {}
	local failureKeys: { [string]: boolean } = {}
	local summary = {
		example = example.name,
		components = "0/" .. tostring(#expected),
		buttonsClicked = 0,
		actionsFired = 0,
		failures = failures,
	}

	local function addFailure(statement: any, message: string, dedupeKey: string?)
		local stmt = if statement == nil or statement == "" then "-" else tostring(statement)
		local key = dedupeKey or (stmt .. "|" .. tostring(message))
		if failureKeys[key] then
			return
		end
		failureKeys[key] = true
		table.insert(failures, { statement = stmt, message = tostring(message) })
	end

	local function statementForError(err: any): string
		if type(err) == "table" then
			if err.statementId ~= nil then
				return tostring(err.statementId)
			end
			if err.component ~= nil then
				local matches: { string } = {}
				for _, exp in ipairs(expected) do
					if exp.typeName == err.component then
						table.insert(matches, exp.statement)
					end
				end
				if #matches == 1 then
					return matches[1]
				end
				return tostring(err.component)
			end
		end
		return "-"
	end

	local parent = R.Instance.new("ScreenGui")
	parent.Name = "ExampleGui"

	local events: { any } = {}
	local errorReports: { any } = {}
	local stateUpdates: { any } = {}
	local callbacks = {
		onAction = function(event: any)
			table.insert(events, event)
		end,
		onStateUpdate = function(state: any)
			table.insert(stateUpdates, state)
		end,
		onError = function(errors: any)
			if type(errors) == "table" then
				for _, err in ipairs(errors) do
					table.insert(errorReports, err)
				end
			elseif errors ~= nil then
				table.insert(errorReports, errors)
			end
		end,
	}
	local host = {
		Instance = R.Instance,
		TweenService = {
			Create = function(_self: any, inst: any, _info: any, goals: any)
				return {
					Play = function()
						for key, value in pairs(goals) do
							inst[key] = value
						end
					end,
				}
			end,
		},
		defer = function(fn: () -> ())
			fn()
		end,
	}

	local session = Session.new({
		parent = parent,
		library = library,
		theme = theme,
		callbacks = callbacks,
		host = host,
		platform = { viewport = VIEWPORT, touch = true, gamepad = false },
	})

	local exState = {
		seen = {} :: { [string]: any },
		metadataSatisfied = {} :: { [string]: boolean },
		processed = {} :: { [string]: boolean },
		expectedFormFields = {} :: { [string]: { [string]: any } },
		buttonsClicked = 0,
		actionsFired = 0,
		componentsSummary = "",
	}

	local function recordFormField(formName: string?, fieldName: string, value: any)
		if formName == nil or formName == "" then
			return
		end
		local bag = exState.expectedFormFields[formName]
		if bag == nil then
			bag = {}
			exState.expectedFormFields[formName] = bag
		end
		bag[fieldName] = value
	end

	local function scan(): (any, any)
		local records: { [string]: any } = {}
		local list: { any } = {}

		local function walk(node: any, formCtx: string?, owner: any)
			if node == nil then
				return
			end
			local vnode = node.vnode
			if vnode.kind == "element" then
				local el = vnode.el
				local props = el.props or {}
				local key = el.statementId
					or el.componentId
					or (tostring(el.typeName) .. "#" .. tostring(#list + 1))
				local rec = {
					key = key,
					typeName = el.typeName,
					statementId = el.statementId,
					componentId = el.componentId,
					props = props,
					el = el,
					ownHosts = {} :: { any },
					formName = formCtx,
					mounted = node,
					vnode = vnode,
				}
				table.insert(list, rec)
				records[key] = rec

				local childForm = formCtx
				if el.typeName == "Form" and type(props.name) == "string" and props.name ~= "" then
					childForm = props.name
				end
				if node.child ~= nil then
					walk(node.child, childForm, rec)
				end

				if el.statementId ~= nil then
					local seen = exState.seen[el.statementId]
					if seen == nil then
						seen = { typeName = el.typeName, everHost = false, hostCount = 0, treeCount = 0 }
						exState.seen[el.statementId] = seen
					end
					seen.typeName = el.typeName
					seen.treeCount += 1
					if #rec.ownHosts > 0 then
						seen.everHost = true
						seen.hostCount = math.max(seen.hostCount, #rec.ownHosts)
					end
				end

				if (el.typeName == "BarChart" or el.typeName == "LineChart") and #rec.ownHosts > 0 then
					local seriesList = props.series
					if type(seriesList) == "table" and seriesList ~= Js.null then
						local texts = collectTexts(rec.ownHosts)
						for _, entry in ipairs(seriesList) do
							if type(entry) == "table" and entry ~= Js.null then
								local entryProps = entry.props
								if type(entryProps) ~= "table" or entryProps == Js.null then
									entryProps = entry
								end
								local entryStatement = entry.statementId
								local name = if type(entryProps) == "table" then entryProps.name else nil
								if type(entryStatement) == "string" and type(name) == "string" then
									local found = false
									for _, text in ipairs(texts) do
										if string.find(text, name, 1, true) ~= nil then
											found = true
											break
										end
									end
									if found then
										exState.metadataSatisfied[entryStatement] = true
									end
								end
							end
						end
					end
				end
			else
				if owner ~= nil and node.instance ~= nil then
					table.insert(owner.ownHosts, node.instance)
				end
				for _, child in ipairs(node.children or {}) do
					walk(child, formCtx, owner)
				end
			end
		end

		walk(session.mounted, nil, nil)
		return records, list
	end

	local function sync()
		pcall(taskLib.wait, 0)
		if not session.destroyed then
			session:render()
		end
		return scan()
	end

	local function fresh(key: string): any
		local records = scan()
		return records[key]
	end

	local function checkLayout(label: string)
		R.Mock.layout(parent, VIEWPORT)
		local records, list = scan()
		local ownerOf: { [any]: any } = {}
		for _, rec in ipairs(list) do
			for _, inst in ipairs(rec.ownHosts) do
				ownerOf[inst] = rec
			end
		end
		local owner = records
		local function visit(inst: any)
			local okGui, isGui = pcall(function()
				return inst:IsA("GuiObject")
			end)
			if okGui and isGui then
				local rec = ownerOf[inst] or owner
				local statement = if rec ~= nil then (rec.statementId or rec.typeName) else "-"
				local okClass, className = pcall(function()
					return inst.ClassName
				end)
				local okName, instName = pcall(function()
					return inst.Name
				end)
				local labelName = tostring(if okClass then className else "?")
					.. " "
					.. showValue(if okName then instName else "?")
				local okAbs, absSize = pcall(function()
					return inst.AbsoluteSize
				end)
				if not okAbs or absSize == nil then
					addFailure(
						statement,
						string.format("layout %s: %s has no AbsoluteSize", label, labelName),
						"layout|" .. statement .. "|" .. labelName .. "|missing-abs"
					)
				else
					local okX, ax = pcall(function()
						return absSize.X
					end)
					local okY, ay = pcall(function()
						return absSize.Y
					end)
					if not okX or not okY or not finiteNonNegative(ax) or not finiteNonNegative(ay) then
						addFailure(
							statement,
							string.format(
								"layout %s: %s has invalid AbsoluteSize (%s, %s)",
								label,
								labelName,
								tostring(if okX then ax else "?"),
								tostring(if okY then ay else "?")
							),
							"layout|" .. statement .. "|" .. labelName .. "|abs"
						)
					end
				end
				local okSize, rawSize = pcall(function()
					return inst.Size
				end)
				if okSize and rawSize ~= nil then
					local okFields, xs, xo, ys, yo = pcall(function()
						return rawSize.X.Scale, rawSize.X.Offset, rawSize.Y.Scale, rawSize.Y.Offset
					end)
					if
						not okFields
						or not finiteNumber(xs)
						or not finiteNumber(xo)
						or not finiteNumber(ys)
						or not finiteNumber(yo)
					then
						addFailure(
							statement,
							string.format(
								"layout %s: %s has NaN/non-finite Size (%s)",
								label,
								labelName,
								tostring(rawSize)
							),
							"layout|" .. statement .. "|" .. labelName .. "|raw"
						)
					end
				end
			end
			local okChildren, children = pcall(function()
				return inst:GetChildren()
			end)
			if okChildren then
				for _, child in ipairs(children) do
					visit(child)
				end
			end
		end
		for _, child in ipairs(parent:GetChildren()) do
			visit(child)
		end
	end

	local function predictAction(actionProp: any, fallbackLabel: string): any
		local expectedEvents: { any } = {}
		local expectedState: { any } = {}
		local overrides: { [string]: any } = {}
		local hasOverride: { [string]: boolean } = {}
		local mutated = false

		local function simulate(ast: any): (any, string?)
			local evalCtx = session.view.evaluationContext
			local clone: any = {}
			for k, v in pairs(evalCtx) do
				clone[k] = v
			end
			clone.getState = function(name: string): any
				if hasOverride[name] then
					return overrides[name]
				end
				return evalCtx.getState(name)
			end
			local ok, value = pcall(Evaluator.evaluate, ast, clone)
			if not ok then
				return nil, Js.errorMessage(value)
			end
			return value, nil
		end

		if isNullish(actionProp) then
			table.insert(expectedEvents, {
				type = "continue_conversation",
				humanFriendlyMessage = fallbackLabel,
				params = Js.object({}),
			})
			return { events = expectedEvents, state = expectedState, mutated = false }
		end

		if type(actionProp) == "table" and type(actionProp.steps) == "table" then
			for _, step in ipairs(actionProp.steps) do
				local stepType = step.type
				if stepType == "set" then
					if step.valueAST ~= nil then
						local value, err = simulate(step.valueAST)
						if err ~= nil then
							addFailure(
								"-",
								"could not evaluate @Set value for "
									.. tostring(step.target)
									.. ": "
									.. tostring(err)
							)
						else
							overrides[step.target] = value
							hasOverride[step.target] = true
							table.insert(expectedState, { target = step.target, value = value })
							mutated = true
						end
					end
				elseif stepType == "reset" then
					local parsed = session.runtime.getParseResult()
					local decls = if type(parsed) == "table" and parsed ~= Js.null
						then parsed.stateDeclarations
						else nil
					if type(step.targets) == "table" then
						for _, target in ipairs(step.targets) do
							local default = if type(decls) == "table" then decls[target] else nil
							if default == nil then
								default = Js.null
							end
							overrides[target] = default
							hasOverride[target] = true
							table.insert(expectedState, { target = target, value = default })
							mutated = true
						end
					end
				elseif stepType == "continue_conversation" then
					local params = if step.context ~= nil
						then Js.object({ context = step.context })
						else Js.object({})
					table.insert(expectedEvents, {
						type = "continue_conversation",
						humanFriendlyMessage = tostring(step.message or ""),
						params = params,
					})
				elseif stepType == "open_url" then
					table.insert(expectedEvents, {
						type = "open_url",
						humanFriendlyMessage = "",
						params = Js.object({ url = tostring(step.url or "") }),
					})
				elseif stepType == "custom_action" then
					table.insert(expectedEvents, {
						type = tostring(step.name),
						humanFriendlyMessage = "",
						params = step.params or Js.object({}),
					})
				end
			end
		end

		return { events = expectedEvents, state = expectedState, mutated = mutated }
	end

	local function summarizeEvents(list: { any }): string
		local parts: { string } = {}
		for _, event in ipairs(list) do
			local typeName = if type(event) == "table" then tostring(event.type) else tostring(event)
			local msg = if type(event) == "table" and event.humanFriendlyMessage ~= nil
				then " msg=" .. showValue(event.humanFriendlyMessage)
				else ""
			local params = if type(event) == "table" then " params=" .. showValue(event.params) else ""
			table.insert(parts, typeName .. msg .. params)
		end
		return "{" .. table.concat(parts, "; ") .. "}"
	end

	local function verifyAction(
		rec: any,
		prediction: any,
		beforeEventCount: number,
		expectedFormName: string?
	): { any }
		local got: { any } = {}
		for i = beforeEventCount + 1, #events do
			table.insert(got, events[i])
		end
		exState.actionsFired += #got
		local statement = rec.statementId or rec.typeName
		local predEvents = prediction.events

		if #got ~= #predEvents then
			addFailure(
				statement,
				string.format(
					"expected %d action event(s), got %d: %s",
					#predEvents,
					#got,
					summarizeEvents(got)
				)
			)
		end

		for index, exp in ipairs(predEvents) do
			local actual = got[index]
			if actual == nil then
				addFailure(
					statement,
					string.format("missing action event %d (%s)", index, tostring(exp.type))
				)
			else
				local label = string.format("action %d (%s)", index, tostring(exp.type))
				if actual.type ~= exp.type then
					addFailure(
						statement,
						label
							.. ": expected type "
							.. showValue(exp.type)
							.. ", got "
							.. showValue(actual.type)
					)
				end
				if
					exp.humanFriendlyMessage ~= nil
					and actual.humanFriendlyMessage ~= exp.humanFriendlyMessage
				then
					addFailure(
						statement,
						label
							.. ": expected message "
							.. showValue(exp.humanFriendlyMessage)
							.. ", got "
							.. showValue(actual.humanFriendlyMessage)
					)
				end
				if exp.params ~= nil and not Js.deepEqual(actual.params, exp.params) then
					addFailure(
						statement,
						label
							.. ": expected params "
							.. showValue(exp.params)
							.. ", got "
							.. showValue(actual.params)
					)
				end
				if expectedFormName ~= nil and actual.formName ~= expectedFormName then
					addFailure(
						statement,
						label
							.. ": expected formName "
							.. showValue(expectedFormName)
							.. ", got "
							.. showValue(actual.formName)
					)
				end
			end
		end

		for _, entry in ipairs(prediction.state) do
			local actual = session.view.store.get(entry.target)
			if not valueEquals(actual, entry.value) then
				addFailure(
					statement,
					string.format(
						"@Set expected %s = %s, got %s",
						tostring(entry.target),
						showValue(entry.value),
						showValue(actual)
					)
				)
			end
		end

		return got
	end

	local function clickAction(
		rec: any,
		key: string,
		actionProp: any,
		fallbackLabel: string,
		expectedFormName: string?,
		buttonName: string
	): { any }
		local prediction = predictAction(actionProp, fallbackLabel)
		local inst = findOwnHost(rec, "TextButton", buttonName)
			or findOwnHost(rec, "ImageButton", buttonName)
			or findOwnHost(rec, "TextButton")
			or findOwnHost(rec, "ImageButton")
		if inst == nil then
			addFailure(
				rec.statementId or rec.typeName,
				"no clickable " .. tostring(buttonName) .. " rendered"
			)
			return {}
		end
		local beforeEvents = #events
		local beforeTexts: { string }? = nil
		if #prediction.state > 0 then
			beforeTexts = textSnapshot(parent)
		end
		exState.buttonsClicked += 1
		R.Mock.click(inst)
		sync()
		local got = verifyAction(rec, prediction, beforeEvents, expectedFormName)
		if beforeTexts ~= nil then
			local afterTexts = textSnapshot(parent)
			if Js.deepEqual(beforeTexts, afterTexts) then
				addFailure(rec.statementId or rec.typeName, "@Set changed state but no UI text updated")
			end
		end
		return got
	end

	local function processInput(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		local inst = findOwnHost(rec, "TextBox", "InputBox") or findOwnHost(rec, "TextBox")
		if inst == nil then
			addFailure(statement, "Input produced no TextBox")
			return
		end
		local fieldName = if not isNullish(rec.props.name) then tostring(rec.props.name) else ""
		local target = boundTarget(rec.props)
		local formName = rec.formName
		local sample = "Harness " .. fieldName .. " value"
		if target ~= nil then
			local old = session.view.store.get(target)
			if old == sample then
				sample = sample .. " 2"
			end
			R.Mock.type(inst, sample, true)
			sync()
			local actual = session.view.store.get(target)
			if not valueEquals(actual, sample) then
				addFailure(
					statement,
					string.format(
						"bound Input %s ($%s) expected state %s, got %s",
						fieldName,
						target,
						showValue(sample),
						showValue(actual)
					)
				)
			end
			local cur = fresh(key)
			local box = cur and findOwnHost(cur, "TextBox", "InputBox")
			if box == nil or box.Text ~= sample then
				addFailure(
					statement,
					string.format(
						"bound Input %s UI TextBox.Text expected %s, got %s",
						fieldName,
						showValue(sample),
						showValue(box and box.Text)
					)
				)
			end
		else
			R.Mock.type(inst, sample, true)
			sync()
			local actual, rawForm = storedField(session, formName, fieldName)
			if not valueEquals(actual, sample) then
				addFailure(
					statement,
					string.format(
						"Input %s expected stored value %s under %s, got %s (form data %s)",
						fieldName,
						showValue(sample),
						if formName ~= nil then "form '" .. formName .. "'" else "top-level",
						showValue(actual),
						showValue(rawForm)
					)
				)
			end
			recordFormField(formName, fieldName, sample)
			local cur = fresh(key)
			local box = cur and findOwnHost(cur, "TextBox", "InputBox")
			if box == nil or box.Text ~= sample then
				addFailure(
					statement,
					string.format(
						"Input %s UI TextBox.Text expected %s, got %s",
						fieldName,
						showValue(sample),
						showValue(box and box.Text)
					)
				)
			end
		end
	end

	local function knobX(rec: any): number?
		if rec == nil then
			return nil
		end
		local knob = findOwnHost(rec, "Frame", "Knob")
		if knob == nil then
			return nil
		end
		local ok, value = pcall(function()
			return knob.Position.X.Offset
		end)
		if ok and type(value) == "number" then
			return value
		end
		return nil
	end

	local function processToggle(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		local inst = findOwnHost(rec, "TextButton", "Toggle") or findOwnHost(rec, "TextButton")
		if inst == nil then
			addFailure(statement, "Toggle produced no clickable TextButton")
			return
		end
		local fieldName = if not isNullish(rec.props.name) then tostring(rec.props.name) else ""
		local target = boundTarget(rec.props)
		local formName = rec.formName
		local beforeValue = if target ~= nil
			then session.view.store.get(target)
			else (storedField(session, formName, fieldName))
		local beforeX = knobX(rec)
		exState.buttonsClicked += 1
		R.Mock.click(inst)
		sync()
		local expected = not (beforeValue == true)
		local actual = if target ~= nil
			then session.view.store.get(target)
			else storedField(session, formName, fieldName)
		if actual ~= expected then
			addFailure(
				statement,
				string.format(
					"Toggle %s%s expected %s after click, got %s",
					fieldName,
					if target ~= nil then " ($" .. target .. ")" else "",
					tostring(expected),
					showValue(actual)
				)
			)
		end
		if target == nil then
			recordFormField(formName, fieldName, expected)
		end
		local cur = fresh(key)
		local afterX = knobX(cur)
		if beforeX ~= nil and afterX ~= nil and beforeX == afterX then
			addFailure(statement, "Toggle knob Position did not update after click")
		end
	end

	local function processSelect(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		local fieldName = if not isNullish(rec.props.name) then tostring(rec.props.name) else ""
		local target = boundTarget(rec.props)
		local formName = rec.formName
		local options = readOptionList(rec.props.items)
		if #options == 0 then
			addFailure(statement, "Select has no options")
			return
		end

		for _, option in ipairs(options) do
			local cur = fresh(key)
			if cur == nil then
				addFailure(statement, "Select disappeared before option " .. option.value)
				return
			end
			local trigger = findOwnHost(cur, "TextButton", "SelectTrigger")
			if trigger == nil then
				addFailure(statement, "Select produced no SelectTrigger")
				return
			end
			local optionButton = findOwnHost(cur, "TextButton", "SelectOption:" .. option.value)
			if optionButton == nil then
				exState.buttonsClicked += 1
				R.Mock.click(trigger)
				sync()
				checkLayout("Select " .. fieldName .. " open")
				cur = fresh(key)
				if cur ~= nil then
					optionButton = findOwnHost(cur, "TextButton", "SelectOption:" .. option.value)
				end
			end
			if optionButton == nil then
				addFailure(
					statement,
					string.format('Select option "%s" did not render when opened', option.value)
				)
			else
				local optionLabel = tostring(optionButton.Text)
				exState.buttonsClicked += 1
				R.Mock.click(optionButton)
				sync()
				local actual
				local rawForm
				if target ~= nil then
					actual = session.view.store.get(target)
					if not valueEquals(actual, option.value) then
						addFailure(
							statement,
							string.format(
								'Select %s ($%s) option "%s" expected state %s, got %s',
								fieldName,
								target,
								option.value,
								showValue(option.value),
								showValue(actual)
							)
						)
					end
				else
					actual, rawForm = storedField(session, formName, fieldName)
					if not valueEquals(actual, option.value) then
						addFailure(
							statement,
							string.format(
								'Select %s option "%s" expected stored value %s under %s, got %s (form data %s)',
								fieldName,
								option.value,
								showValue(option.value),
								if formName ~= nil then "form '" .. formName .. "'" else "top-level",
								showValue(actual),
								showValue(rawForm)
							)
						)
					end
					recordFormField(formName, fieldName, option.value)
				end
				local cur2 = fresh(key)
				local trigger2 = cur2 and findOwnHost(cur2, "TextButton", "SelectTrigger")
				if trigger2 == nil or trigger2.Text ~= option.label then
					addFailure(
						statement,
						string.format(
							"Select %s trigger expected %s after choosing %s, got %s",
							fieldName,
							showValue(option.label),
							option.value,
							showValue(trigger2 and trigger2.Text)
						)
					)
				end
				if option.statementId ~= nil then
					if optionLabel == option.label then
						exState.metadataSatisfied[option.statementId] = true
					else
						addFailure(
							option.statementId,
							string.format(
								"SelectItem option rendered label %s, expected %s",
								showValue(optionLabel),
								showValue(option.label)
							)
						)
					end
				end
			end
		end
	end

	local function processSlider(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		local fieldName = if not isNullish(rec.props.name) then tostring(rec.props.name) else ""
		local target = boundTarget(rec.props)
		local formName = rec.formName
		checkLayout("before Slider " .. fieldName)
		local cur = fresh(key)
		local track = cur and findOwnHost(cur, "Frame", "Track")
		if track == nil then
			addFailure(statement, "Slider produced no Track")
			return
		end
		local beforeValue = if target ~= nil
			then session.view.store.get(target)
			else storedField(session, formName, fieldName)
		local okLayout, absPos, absSize = pcall(function()
			return track.AbsolutePosition, track.AbsoluteSize
		end)
		if
			not okLayout
			or absPos == nil
			or absSize == nil
			or type(absSize.X) ~= "number"
			or absSize.X <= 0
		then
			addFailure(statement, "Slider Track has no laid-out size")
			return
		end
		local min = tonumber(rec.props.min) or 0
		local max = tonumber(rec.props.max) or 100
		if max < min then
			min, max = max, min
		end
		local step = tonumber(rec.props.step) or 1
		if step <= 0 then
			step = 1
		end
		local span = max - min
		local beforeNumber = tonumber(beforeValue)
		local mid = min + span * 0.5
		local fraction = if beforeNumber ~= nil and beforeNumber < mid then 0.8 else 0.2
		local x = absPos.X + absSize.X * fraction
		local y = absPos.Y + absSize.Y * 0.5
		R.Mock.fire(track, "InputBegan", { Position = R.Vector2.new(x, y) }, false)
		sync()
		local actual = if target ~= nil
			then session.view.store.get(target)
			else storedField(session, formName, fieldName)
		local actualNumber = tonumber(actual)
		if actualNumber == nil or actualNumber == beforeNumber then
			addFailure(
				statement,
				string.format(
					"Slider %s track click did not change value (before %s, after %s)",
					fieldName,
					showValue(beforeNumber),
					showValue(actual)
				)
			)
		elseif actualNumber < min - 1e-6 or actualNumber > max + 1e-6 then
			addFailure(
				statement,
				string.format(
					"Slider %s value %s is outside bounds [%s, %s]",
					fieldName,
					showValue(actualNumber),
					tostring(min),
					tostring(max)
				)
			)
		end
		if target == nil then
			recordFormField(formName, fieldName, actual)
		end
		local cur2 = fresh(key)
		local valueLabel = cur2 and findOwnHost(cur2, "TextLabel", "ValueLabel")
		if valueLabel ~= nil then
			local okText, text = pcall(function()
				return valueLabel.Text
			end)
			local labelNumber = if okText then tonumber(text) else nil
			if
				not okText
				or actualNumber == nil
				or labelNumber == nil
				or math.abs(labelNumber - actualNumber) > 1e-6
			then
				addFailure(
					statement,
					string.format(
						"Slider %s ValueLabel expected %s, got %s",
						fieldName,
						showValue(actualNumber),
						showValue(if okText then text else nil)
					)
				)
			end
		end
	end

	local function processStepper(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		local fieldName = if not isNullish(rec.props.name) then tostring(rec.props.name) else ""
		local target = boundTarget(rec.props)
		local formName = rec.formName
		local cur = fresh(key)
		local plus = cur and findOwnHost(cur, "TextButton", "StepperPlus")
		local minus = cur and findOwnHost(cur, "TextButton", "StepperMinus")
		if plus == nil or minus == nil then
			addFailure(statement, "Stepper produced no StepperPlus/StepperMinus")
			return
		end
		local beforeValue = if target ~= nil
			then session.view.store.get(target)
			else storedField(session, formName, fieldName)
		local min = tonumber(rec.props.min) or 0
		local max = tonumber(rec.props.max) or 100
		if max < min then
			min, max = max, min
		end
		local beforeNumber = math.floor((tonumber(beforeValue) or min) + 0.5)
		local usePlus = beforeNumber < max
		if not usePlus and beforeNumber <= min then
			-- both directions clamped: still click plus and expect no change
			usePlus = true
		end
		local button = if usePlus then plus else minus
		local expected = if usePlus then math.min(max, beforeNumber + 1) else math.max(min, beforeNumber - 1)
		exState.buttonsClicked += 1
		R.Mock.click(button)
		sync()
		local actual = if target ~= nil
			then session.view.store.get(target)
			else storedField(session, formName, fieldName)
		if tonumber(actual) ~= expected then
			addFailure(
				statement,
				string.format(
					"Stepper %s expected %s after click, got %s",
					fieldName,
					tostring(expected),
					showValue(actual)
				)
			)
		end
		if target == nil then
			recordFormField(formName, fieldName, expected)
		end
	end

	local drainCurrent: () -> ()

	local function processTabs(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		local tabs: { any } = {}
		local rawTabs = rec.props.tabs
		if type(rawTabs) == "table" and rawTabs ~= Js.null then
			for _, item in ipairs(rawTabs) do
				if type(item) == "table" and item ~= Js.null then
					local tabProps = item.props
					if type(tabProps) ~= "table" or tabProps == Js.null then
						tabProps = item
					end
					table.insert(tabs, {
						label = if not isNullish(tabProps.label) then tostring(tabProps.label) else "",
						children = tabProps.children,
						item = item,
					})
				end
			end
		end
		if #tabs == 0 then
			addFailure(statement, "Tabs has no tabs")
			return
		end
		for index, tab in ipairs(tabs) do
			local cur = fresh(key)
			if cur == nil then
				addFailure(statement, "Tabs disappeared before tab " .. index)
				return
			end
			local button = findOwnHost(cur, "TextButton", "TabButton" .. tostring(index))
			if button == nil then
				addFailure(statement, "Tabs produced no TabButton" .. tostring(index))
			else
				local okText, buttonText = pcall(function()
					return button.Text
				end)
				if okText and buttonText ~= tab.label then
					addFailure(
						statement,
						string.format(
							"TabButton%d text expected %s, got %s",
							index,
							showValue(tab.label),
							showValue(buttonText)
						)
					)
				end
				exState.buttonsClicked += 1
				R.Mock.click(button)
				sync()
				drainCurrent()
				local tabStatement = if type(tab.item) == "table" then tab.item.statementId else nil
				local allOk = true
				if type(tab.children) == "table" and tab.children ~= Js.null then
					for _, child in ipairs(tab.children) do
						local childStatement = if type(child) == "table" then child.statementId else nil
						if type(childStatement) == "string" then
							local seen = exState.seen[childStatement]
							if seen == nil or not seen.everHost then
								allOk = false
								addFailure(
									tabStatement or statement,
									string.format(
										'tab "%s" child component "%s" did not render when selected',
										tab.label,
										childStatement
									)
								)
							end
						end
					end
				end
				if type(tabStatement) == "string" and allOk then
					exState.metadataSatisfied[tabStatement] = true
				end
				checkLayout("tab " .. index)
			end
		end
	end

	local function processForm(rec: any, key: string)
		local statement = rec.statementId or rec.typeName
		if isNullish(rec.props.submit) then
			return
		end
		local formName = if type(rec.props.name) == "string" and rec.props.name ~= ""
			then rec.props.name
			else rec.formName
		local got = clickAction(rec, key, rec.props.submit, "Submit", formName, "FormSubmit")
		local expectedFields = if formName ~= nil then exState.expectedFormFields[formName] else nil
		if expectedFields ~= nil and got[1] ~= nil then
			local event = got[1]
			local formState = event.formState
			local bag = if type(formState) == "table" and formState ~= Js.null
				then formState[formName]
				else nil
			if type(bag) ~= "table" or bag == Js.null then
				addFailure(
					statement,
					string.format(
						"Form submit formState missing form '%s' (got %s)",
						tostring(formName),
						showValue(formState)
					)
				)
			else
				for fieldName, expectedValue in pairs(expectedFields) do
					local stored = unwrapValue(bag[fieldName])
					if not valueEquals(stored, expectedValue) then
						addFailure(
							statement,
							string.format(
								"Form submit formState[%s][%s] expected %s, got %s (bag %s)",
								showValue(formName),
								showValue(fieldName),
								showValue(expectedValue),
								showValue(stored),
								showValue(bag)
							)
						)
					end
				end
			end
		end
	end

	local function processElement(rec: any)
		local key = rec.key
		local typeName = rec.typeName
		if typeName == "Button" then
			local action = if not isNullish(rec.props.action) then rec.props.action else rec.props.share
			local label = if not isNullish(rec.props.label) then tostring(rec.props.label) else ""
			clickAction(rec, key, action, label, rec.formName, "Button")
		elseif typeName == "Choice" then
			local label = if not isNullish(rec.props.text) then tostring(rec.props.text) else ""
			clickAction(rec, key, rec.props.action, label, rec.formName, "ChoiceButton")
		elseif typeName == "ItemTile" then
			local name = if not isNullish(rec.props.name) then tostring(rec.props.name) else ""
			if rec.props.owned == true then
				if findOwnHost(rec, nil, "OwnedBadge") == nil then
					addFailure(rec.statementId or typeName, "owned ItemTile shows no OwnedBadge")
				end
			elseif isNullish(rec.props.action) and isNullish(rec.props.price) then
				-- Nothing to buy (a trade, reward or inventory item): no Buy button.
				if findOwnHost(rec, "TextButton", "BuyButton") ~= nil then
					addFailure(rec.statementId or typeName, "display-only ItemTile shows a BuyButton")
				end
			else
				local stock = tonumber(rec.props.stock)
				if stock ~= nil and stock <= 0 then
					local buy = findOwnHost(rec, "TextButton", "BuyButton")
					if buy == nil then
						addFailure(rec.statementId or typeName, "sold-out ItemTile shows no BuyButton")
					elseif buy.Active == true then
						addFailure(rec.statementId or typeName, "sold-out ItemTile BuyButton is still active")
					end
				else
					clickAction(rec, key, rec.props.action, "Buy " .. name, rec.formName, "BuyButton")
				end
			end
		elseif typeName == "Quest" then
			if not isNullish(rec.props.action) then
				clickAction(rec, key, rec.props.action, "Accept quest", rec.formName, "AcceptButton")
			end
		elseif typeName == "Confirm" then
			clickAction(rec, key, rec.props.confirm, "Confirm", rec.formName, "ConfirmButton")
			local cur = fresh(key)
			if cur ~= nil then
				clickAction(cur, key, cur.props.cancel, "Cancel", cur.formName, "CancelButton")
			end
		elseif typeName == "Form" then
			processForm(rec, key)
		elseif typeName == "Input" then
			processInput(rec, key)
		elseif typeName == "Toggle" then
			processToggle(rec, key)
		elseif typeName == "Select" then
			processSelect(rec, key)
		elseif typeName == "Slider" then
			processSlider(rec, key)
		elseif typeName == "Stepper" then
			processStepper(rec, key)
		elseif typeName == "Tabs" then
			processTabs(rec, key)
		end
	end

	drainCurrent = function()
		local guard = 0
		while true do
			guard += 1
			if guard > 300 then
				addFailure("-", "interaction loop guard exceeded")
				return
			end
			local records, list = scan()
			local best = nil
			local bestPriority = 99
			for _, rec in ipairs(list) do
				if INTERACTIVE_TYPES[rec.typeName] and not exState.processed[rec.key] then
					local priority = priorityOf(rec.typeName)
					if priority < bestPriority then
						best = rec
						bestPriority = priority
					end
				end
			end
			if best == nil then
				return
			end
			exState.processed[best.key] = true
			processElement(best)
		end
	end

	local function checkErrors()
		for _, err in ipairs(errorReports) do
			local stmt = statementForError(err)
			local code = if type(err) == "table" then tostring(err.code or "error") else "error"
			local source = if type(err) == "table" then tostring(err.source or "?") else "?"
			local message = if type(err) == "table" then tostring(err.message or err) else tostring(err)
			addFailure(
				stmt,
				string.format("onError %s/%s: %s", source, code, message),
				stmt .. "|" .. code .. "|" .. message
			)
		end
		local parsed = session.runtime.getParseResult()
		if type(parsed) ~= "table" or parsed == Js.null then
			addFailure("-", "runtime.getParseResult() returned no result after finish")
			return
		end
		local meta = parsed.meta
		if type(meta) ~= "table" or meta == Js.null then
			addFailure("-", "runtime parse result has no meta")
			return
		end
		if type(meta.errors) == "table" then
			for _, err in ipairs(meta.errors) do
				local stmt = statementForError(err)
				local code = tostring(err.code or "validation")
				local message = tostring(err.message or err)
				addFailure(
					stmt,
					string.format("validation %s: %s", code, message),
					stmt .. "|" .. code .. "|" .. message
				)
			end
		end
		if type(meta.unresolved) == "table" and #meta.unresolved > 0 then
			addFailure("-", "unresolved references: " .. table.concat(meta.unresolved, ", "))
		end
		if type(meta.orphaned) == "table" and #meta.orphaned > 0 then
			addFailure("-", "orphaned statements: " .. table.concat(meta.orphaned, ", "))
		end
		if meta.incomplete == true then
			addFailure("-", "parse result is still incomplete after finish")
		end
	end

	local harnessOk, harnessErr = xpcall(function()
		-- Stream in 16-byte chunks; host.defer renders synchronously, keeping each chunk lossless.
		-- A 16-byte slice can land inside a multi-byte UTF-8 glyph (emoji in every example);
		-- end each chunk at the preceding complete character so the partial program stays valid text.
		local source = example.source
		local offset = 1
		while offset <= #source do
			local stop = math.min(#source, offset + 15)
			while stop < #source do
				local nextByte = string.byte(source, stop + 1)
				if nextByte ~= nil and nextByte >= 128 and nextByte < 192 then
					stop -= 1
				else
					break
				end
			end
			if stop < offset then
				stop = math.min(#source, offset + 3)
			end
			session.lastRenderCost = 0
			session:append(string.sub(source, offset, stop))
			offset = stop + 1
		end
		session:finish()
		pcall(taskLib.wait, 0)
		session:render()

		scan()
		checkLayout("initial")
		drainCurrent()
		scan()
		checkLayout("final")

		-- Component statement checks.
		local okCount = 0
		for _, exp in ipairs(expected) do
			local statement = exp.statement
			if METADATA_TYPES[exp.typeName] then
				if exState.metadataSatisfied[statement] then
					okCount += 1
				else
					addFailure(
						statement,
						exp.typeName .. " was not rendered/consumed by its parent component"
					)
				end
			else
				local seen = exState.seen[statement]
				if seen == nil then
					addFailure(statement, exp.typeName .. " statement was never mounted in the rendered tree")
				elseif not seen.everHost then
					addFailure(statement, exp.typeName .. " produced no rendered host instance")
				else
					okCount += 1
				end
			end
		end
		exState.componentsSummary = tostring(okCount) .. "/" .. tostring(#expected)

		for _, exp in ipairs(expected) do
			if
				INTERACTIVE_TYPES[exp.typeName]
				and exState.seen[exp.statement] ~= nil
				and not exState.processed[exp.statement]
			then
				addFailure(exp.statement, exp.typeName .. " interactive component was never exercised")
			end
		end

		checkErrors()
	end, function(err: any)
		local ok, text = pcall(function()
			local message = if type(err) == "string" then err else showValue(err)
			return tostring(message) .. "\n" .. debug.traceback()
		end)
		if ok then
			return text
		end
		return "raw error (" .. type(err) .. "): " .. tostring(err)
	end)
	if not harnessOk then
		addFailure("-", "harness error: " .. tostring(harnessErr))
	end

	summary.components = if exState.componentsSummary ~= ""
		then exState.componentsSummary
		else "0/" .. tostring(#expected)
	summary.buttonsClicked = exState.buttonsClicked
	summary.actionsFired = #events
	summary.failures = failures

	pcall(session.destroy, session)
	pcall(parent.Destroy, parent)
	return summary
end

return function(it)
	local summaries: { any } = {}
	for _, example in ipairs(EXAMPLES) do
		it(example.name, function()
			local summary = runExample(example)
			table.insert(summaries, summary)
			if #summary.failures > 0 then
				local lines: { string } = {}
				for _, failure in ipairs(summary.failures) do
					table.insert(lines, string.format("  [%s] %s", failure.statement, failure.message))
				end
				error(example.name .. " failed:\n" .. table.concat(lines, "\n"), 0)
			end
		end)
	end
	it("examples summary table", function()
		print("| Example | Components | Buttons clicked | Actions fired | Failures |")
		print("| --- | --- | --- | --- | --- |")
		for _, summary in ipairs(summaries) do
			print(
				string.format(
					"| %s | %s | %d | %d | %d |",
					summary.example,
					summary.components,
					summary.buttonsClicked,
					summary.actionsFired,
					#summary.failures
				)
			)
		end
		T.eq(#summaries, #EXAMPLES, "every example ran")
	end)
end
