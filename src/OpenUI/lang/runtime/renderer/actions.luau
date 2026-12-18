--!strict
-- Ported from react-lang 1.2.0 hooks/useOpenUIState.ts.

local Js = require("../../js")
local Builtins = require("../../parser/builtins")
local Types = require("../../parser/types")
local Evaluator = require("../evaluator")

local ACTION_STEPS = Builtins.ACTION_STEPS
local BuiltinActionType = Types.BuiltinActionType

-- A v0.1 action config: `{ type?, params? }`.
export type ActionConfig = {
	type: string?,
	params: { [string]: any }?,
}

-- Trigger an action. Accepts either:
-- - ActionPlan (v0.5): runs steps sequentially (Run, Set, ToAssistant, OpenUrl, Reset, custom)
-- - Legacy action config (v0.1): { type?: string, params?: Record<string, any> }
-- - Nothing: fires ContinueConversation with the label
export type TriggerAction = (userMessage: string, formName: string?, action: any?) -> ()

export type TriggerActionDeps = {
	-- A framed response still streaming: actions wait for the finished bundle.
	bundleBlocked: boolean,
	queryManager: any,
	evaluationContext: any,
	store: any,
	actions: any,
	getFormPayload: (formName: string?) -> any,
	-- Read live on every call.
	onAction: () -> ((event: any) -> ())?,
	-- The current parse result, read live.
	getParseResult: () -> any,
}

local function fireEvent(handler: ((event: any) -> ())?, event: any)
	if handler ~= nil then
		handler(event)
	end
end

local function createTriggerAction(deps: TriggerActionDeps): TriggerAction
	local bundleBlocked = deps.bundleBlocked
	local queryManager = deps.queryManager
	local evaluationContext = deps.evaluationContext
	local store = deps.store
	local actions = deps.actions
	local getFormPayload = deps.getFormPayload
	local onAction = deps.onAction
	local getParseResult = deps.getParseResult

	return function(userMessage: string, formName: string?, action: any?)
		if bundleBlocked then
			return
		end
		local handler = onAction()

		-- Legacy action config path (v0.1 compat) — { type?, params? }
		if Js.truthy(action) and action.steps == nil then
			local formPayload = getFormPayload(formName)
			local actionType = if Js.truthy(action.type)
				then action.type
				else BuiltinActionType.ContinueConversation
			-- Only a real call delivers a custom action; a legacy object cannot pose as one
			if type(actions) == "table" and actions[actionType] ~= nil then
				return
			end
			local paramsSource = if Js.truthy(action.params) then action.params else Js.object({})
			local params = Js.clone(paramsSource)
			-- v0.1 compat — url and context were top-level, not in params
			if Js.truthy(action.url) then
				Js.set(params, "url", action.url)
			end
			if Js.truthy(action.context) then
				Js.set(params, "context", action.context)
			end
			fireEvent(
				handler,
				Js.object({
					type = actionType,
					params = params,
					humanFriendlyMessage = userMessage,
					formState = formPayload,
					formName = formName,
				})
			)
			return
		end

		-- ActionPlan path (v0.5) — sequential steps with halt-on-mutation-failure
		-- Form state is read per step so an earlier @Set in the same plan is visible.
		local actionPlanSteps = if type(action) == "table" then (action :: any).steps else nil
		if Js.truthy(actionPlanSteps) then
			for _, step in ipairs(actionPlanSteps) do
				if step.type == ACTION_STEPS.Run then
					if step.refType == "mutation" then
						local parseResult = getParseResult()
						local mutationStatements = nil
						if parseResult ~= nil and parseResult ~= Js.null then
							mutationStatements = parseResult.mutationStatements
						end
						local mutation = nil
						if type(mutationStatements) == "table" and mutationStatements ~= Js.null then
							for _, candidate in ipairs(mutationStatements) do
								local candidateAny: any = candidate
								if Js.strictEquals(candidateAny.statementId, step.statementId) then
									mutation = candidateAny
									break
								end
							end
						end
						local evaluatedArgs: any
						if mutation ~= nil and Js.truthy(mutation.argsAST) then
							evaluatedArgs = Evaluator.evaluate(mutation.argsAST, evaluationContext)
						else
							evaluatedArgs = Js.object({})
						end
						local ok = queryManager.fireMutation(step.statementId, evaluatedArgs)
						if not Js.truthy(ok) then
							return -- halt on failure
						end
					else
						queryManager.invalidate(Js.array({ step.statementId }))
					end
				elseif step.type == ACTION_STEPS.ToAssistant then
					if handler ~= nil then
						local params = if step.context ~= nil
							then Js.object({ context = step.context })
							else Js.object({})
						handler(Js.object({
							type = BuiltinActionType.ContinueConversation,
							params = params,
							humanFriendlyMessage = step.message,
							formState = getFormPayload(formName),
							formName = formName,
						}))
					end
				elseif step.type == ACTION_STEPS.OpenUrl then
					if handler ~= nil then
						handler(Js.object({
							type = BuiltinActionType.OpenUrl,
							params = Js.object({ url = step.url }),
							humanFriendlyMessage = "",
							formState = getFormPayload(formName),
							formName = formName,
						}))
					end
				elseif step.type == "custom_action" then
					if handler ~= nil then
						handler(Js.object({
							type = step.name,
							params = step.params,
							humanFriendlyMessage = "",
							formState = getFormPayload(formName),
							formName = formName,
						}))
					end
				elseif step.type == ACTION_STEPS.Set then
					if not Js.truthy(step.valueAST) then
						print(
							"[openui] Set action for "
								.. Js.String(step.target)
								.. " has no valueAST — skipping"
						)
					else
						local value = Evaluator.evaluate(step.valueAST, evaluationContext)
						store.set(step.target, value)
					end
				elseif step.type == ACTION_STEPS.Reset then
					local parseResult = getParseResult()
					local decls = Js.object({})
					if parseResult ~= nil and parseResult ~= Js.null then
						decls = Js.coalesce(parseResult.stateDeclarations, Js.object({}))
					end
					if type(step.targets) == "table" then
						for _, target in ipairs(step.targets) do
							store.set(target, Js.coalesce(decls[target], Js.null), { pristine = true })
						end
					end
				end
			end
			return
		end

		-- Default — ContinueConversation with label
		if handler ~= nil then
			handler(Js.object({
				type = BuiltinActionType.ContinueConversation,
				params = Js.object({}),
				humanFriendlyMessage = userMessage,
				formState = getFormPayload(formName),
				formName = formName,
			}))
		end
	end
end

return {
	createTriggerAction = createTriggerAction,
}
