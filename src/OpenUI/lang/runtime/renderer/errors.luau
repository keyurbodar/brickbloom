--!strict
-- Ported from react-lang 1.2.0 hooks/useOpenUIErrors.ts.

local Js = require("../../js")
local Json = require("../../json")
local EnrichErrors = require("../../parser/enrich-errors")

-- A component that failed to render, as an element boundary reports it.
export type RenderFailure = {
	component: string,
	error: any,
}

-- Everything one error report reads, in the order errors are listed.
type ErrorInput = {
	response: string?,
	isStreaming: boolean,
	result: any,
	library: any,
	parseError: any,
	runtimeErrors: { any },
	queryErrors: { any }?,
	settled: boolean,
}

type ErrorReporter = {
	report: (ErrorInput, any) -> (),
	setRenderError: (any, any, boolean) -> boolean,
	clearRenderErrors: () -> (),
}

local RELIABILITY_DOCS_URL = "https://www.openui.com/docs/openui-lang/reliability"

local function renderErrorOf(failure: RenderFailure): any
	local err = failure.error
	local detail: string
	if type(err) == "table" and err ~= Js.null and type(err.message) == "string" then
		detail = err.message
	else
		detail = Js.String(err)
	end
	local component = failure.component
	return Js.object({
		source = "runtime",
		code = "render-error",
		component = component,
		message = "Component " .. Js.String(component) .. " render failed: " .. detail,
	})
end

local function formatErrorsMessage(errors: { any }): string
	local lines: { string } = {}
	for _, err in errors do
		table.insert(lines, `  - {err.source}/{err.code}: {err.message}`)
	end
	local out = {
		`[openui] Rendered with {#errors} error{if #errors == 1 then "" else "s"}:`,
	}
	for _, line in lines do
		table.insert(out, line)
	end
	table.insert(out, `See {RELIABILITY_DOCS_URL} for how to fix and prevent these errors.`)
	return table.concat(out, "\n")
end

local function logError(message: string)
	local env: any = (getfenv :: any)(0)
	if type(env) == "table" and type(env.console) == "table" then
		local errfn: any = env.console.error
		if type(errfn) == "function" then
			(errfn :: any)(message)
			return
		end
	end
	local out: any = print
	out(message)
end

local function createErrorReporter(): ErrorReporter
	local lastErrorKey = ""
	-- One render error per element boundary, listed after the runtime errors.
	local renderErrors: { [any]: any } = {}
	local renderErrorOrder: { any } = {}
	-- Boundaries that failed while streaming and have not rendered since.
	local failedWhileStreaming: { [any]: boolean } = {}
	-- Render errors of those boundaries' first attempts after the stream. react-lang's boundary
	-- retries a failed element after the commit's effects (queries registered, defaults set), so
	-- a failure that only lasts until then never reaches onError. These are listed only once no
	-- commit registers a query the render read before it existed.
	local afterStream: { [any]: boolean } = {}

	local function deleteRenderError(owner: any): boolean
		if renderErrors[owner] == nil then
			return false
		end
		renderErrors[owner] = nil
		for i = 1, #renderErrorOrder do
			if renderErrorOrder[i] == owner then
				table.remove(renderErrorOrder, i)
				break
			end
		end
		return true
	end

	local function clearSet(set: { [any]: boolean })
		for key in set do
			set[key] = nil
		end
	end

	local reporter: ErrorReporter = {
		report = function(input: ErrorInput, onError: any)
			if input.isStreaming then
				-- Clear stale errors so correction-loop consumers receive a clean signal
				-- while the next response is being generated.
				if lastErrorKey ~= "" then
					lastErrorKey = ""
					if Js.truthy(onError) then
						onError(Js.array({}))
					end
				end
				return
			end

			local errors = Js.array({}) :: { any }
			local parseError = input.parseError
			local result = input.result
			local library = input.library
			local response = input.response

			if Js.truthy(parseError) then
				table.insert(errors, parseError)
			end

			-- A missing or unusable entry is reported by the parser as `no-root`.
			if
				Js.truthy(response)
				and not Js.truthy(result and result.meta and result.meta.statementCount)
				and not Js.truthy(parseError)
			then
				local root = Js.coalesce(library.root, "Root")
				table.insert(
					errors,
					Js.object({
						source = "parser",
						code = "parse-failed",
						message = "Response could not be parsed as valid openui-lang",
						hint = `The entire response must be valid openui-lang code starting with root = {Js.String(
							root
						)}(...)`,
					})
				)
			end

			if result and result.meta and result.meta.errors and #result.meta.errors > 0 then
				local enriched = EnrichErrors.enrichErrors(
					result.meta.errors,
					library.toJSONSchema(),
					Js.keys(library.components)
				)
				for _, err in enriched do
					table.insert(errors, err)
				end
			end

			if input.runtimeErrors then
				for _, err in input.runtimeErrors do
					table.insert(errors, err)
				end
			end
			for _, owner in renderErrorOrder do
				local err = renderErrors[owner]
				if err ~= nil and (input.settled or not afterStream[owner]) then
					table.insert(errors, err)
				end
			end
			if input.settled then
				clearSet(afterStream)
			end
			local queryErrors: any = input.queryErrors
			if queryErrors ~= nil and queryErrors ~= Js.null then
				for _, err in queryErrors do
					table.insert(errors, err)
				end
			end

			local errorKey = Json.encode(errors)
			if errorKey == lastErrorKey then
				return
			end

			lastErrorKey = errorKey
			if Js.truthy(onError) then
				onError(errors)
			elseif #errors > 0 then
				logError(formatErrorsMessage(errors))
			end
		end,

		setRenderError = function(owner: any, failure: any, isStreaming: boolean): boolean
			if not Js.truthy(failure) then
				failedWhileStreaming[owner] = nil
				afterStream[owner] = nil
				return deleteRenderError(owner)
			end
			if isStreaming then
				failedWhileStreaming[owner] = true
				afterStream[owner] = nil
				return deleteRenderError(owner)
			end
			if failedWhileStreaming[owner] then
				failedWhileStreaming[owner] = nil
				afterStream[owner] = true
			end
			local err = renderErrorOf(failure)
			local existing = renderErrors[owner]
			if existing ~= nil and existing.message == err.message then
				return false
			end
			if existing == nil then
				table.insert(renderErrorOrder, owner)
			end
			renderErrors[owner] = err
			return true
		end,

		clearRenderErrors = function()
			clearSet(renderErrors)
			table.clear(renderErrorOrder)
			clearSet(failedWhileStreaming)
			clearSet(afterStream)
		end,
	}
	return reporter
end

return {
	createErrorReporter = createErrorReporter,
}
