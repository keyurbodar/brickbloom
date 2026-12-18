--!strict
-- Parser types and runtime guards — port of parser/types.ts.

local Js = require("../js")

export type JSONSchemaProperty = { [string]: any }

-- A JSON Schema object; keywords are added as libraries use them (anyOf: the ActionExpression union).
export type JSONSchemaDef = {
	properties: JSONSchemaProperty?,
	required: { string }?,
	description: string?,
	-- A string, or an array for a union of basic types: `["number", "string"]`.
	type: (string | { string })?,
	anyOf: { JSONSchemaProperty }?,
	[string]: any,
}

-- A function's params and return value as JSON Schema.
export type FunctionSchema = {
	description: string?,
	-- JSON Schema object of the params. Property order is the positional order in programs.
	params: JSONSchemaDef,
	-- JSON Schema of the return value.
	returns: JSONSchemaProperty?,
}

-- The JSON Schema document produced by `library.toJSONSchema()`.
export type LibraryJSONSchema = {
	["$defs"]: { [string]: JSONSchemaDef }?,
	-- Component names as keys. Other `$defs` are data shapes.
	properties: { [string]: any }?,
	functions: { [string]: FunctionSchema }?,
	-- Custom actions, when the library has any. They have no `returns`.
	actions: { [string]: FunctionSchema }?,
}

-- Scalar JSON Schema types we can reliably check a positional literal against.
export type ScalarParamType = "string" | "number" | "boolean"

export type ParamDef = {
	-- Parameter name, e.g. "title", "columns".
	name: string,
	-- Whether the parameter is required by the component.
	required: boolean,
	-- Default value from JSON Schema — used when the required field is missing/null.
	defaultValue: any?,
	-- The raw JSON Schema fragment for this param.
	schema: any?,
}

-- `@Percent(part, total)` -> params [{name: "part"}, {name: "total"}], kept as AST
export type CallDef = {
	kind: "function" | "action",
	params: { ParamDef },
	-- Built-ins coerce their args: the runtime maps them by name, unvalidated.
	builtin: true?,
	-- Lazy built-ins (@Each, Action, @Run, @Set, @Reset) get their args unevaluated.
	lazy: true?,
}

-- "Card" -> its params; callDefs: "Sum" -> built-in CallDef, "Percent" -> library CallDef
export type ParamMap = { [string]: { params: { ParamDef } } } & {
	callDefs: { [string]: CallDef }?,
}

-- A fully resolved component node from the parser.
export type ElementNode = {
	type: "element",
	-- Source variable name (e.g. "header" from `header = TextContent(...)`). Undefined for inline components.
	statementId: string?,
	-- The component call's id: its statement's name, or `name.n` for the nth call inside statement `name`.
	componentId: string?,
	-- Component name as defined in the library (e.g. "Table", "BarChart").
	typeName: string,
	-- Named props produced by positional-to-named mapping in the parser.
	props: { [string]: any },
	-- True when the parser hasn't received all tokens for this node yet (streaming in progress).
	partial: boolean,
	-- False when all props are static literals — evaluation can be skipped.
	hasDynamicProps: boolean?,
}

local function isElementNode(value: any): boolean
	if not Js.truthy(value) or Js.typeof(value) ~= "object" or Js.isArray(value) then
		return false
	end
	local node = value
	return Js.strictEquals(node.type, "element")
		and Js.typeof(node.typeName) == "string"
		and Js.typeof(node.props) == "object"
		and not Js.isNull(node.props)
		and Js.typeof(node.partial) == "boolean"
end

-- Validation error codes for schema-related issues.
export type ValidationErrorCode =
	"missing-required"
	| "null-required"
	| "unknown-component"
	| "inline-reserved"
	| "excess-args"
	| "type-mismatch"
	| "unknown-function"
	| "query-cycle"
	| "no-root"

-- A prop validation error. Components with missing required props are
-- dropped from the output tree and errors are recorded here.
export type ValidationError = {
	-- Machine-readable error code.
	code: ValidationErrorCode,
	-- Component type name, e.g. "Header", "BarChart".
	component: string,
	-- JSON Pointer path within the props object, e.g. "/title", "".
	path: string,
	-- Human-readable error message.
	message: string,
	-- Statement name that triggered the error (e.g. "header", "chart").
	statementId: string?,
	-- "warning" when the program still renders (e.g. the `no-root` fallback); absent means error.
	severity: "warning"?,
}

export type MaterializeCtx = {
	syms: { [string]: any },
	cat: any?,
	errors: { any },
	unres: { string },
	visited: { [string]: boolean },
	partial: boolean,
	-- Tracks which statement is currently being materialized (for error attribution).
	currentStatementId: string?,
	-- Statement IDs not yet reached — delete as they're touched. Remaining = orphaned.
	unreached: { [string]: boolean }?,
	-- Per-pass cache of resolved refs, keyed by `${mode}:${name}`.
	memo: { [string]: any }?,
}

-- Error sources across the openui-lang pipeline.
export type OpenUIErrorSource = "parser" | "runtime" | "query" | "mutation"

-- Machine-readable error codes for the openui-lang pipeline.
export type OpenUIErrorCode =
	ValidationErrorCode
	| "runtime-error"
	| "render-error"
	| "parse-exception"
	| "parse-failed"
	| "tool-not-found"
	| "tool-error"
	| "mcp-error"

-- Structured, LLM-friendly error from the openui-lang pipeline.
export type OpenUIError = {
	-- Where the error originated.
	source: OpenUIErrorSource,
	-- Machine-readable error code.
	code: OpenUIErrorCode,
	-- Human/LLM-readable description of what went wrong.
	message: string,
	-- Statement name (e.g. "header", "metrics") — tells the LLM which statement to patch.
	statementId: string?,
	-- Component type name (e.g. "BarChart", "Query").
	component: string?,
	-- Prop path (e.g. "/title").
	path: string?,
	-- Tool name for query/mutation errors (e.g. "get_users", "create_item").
	toolName: string?,
	-- Actionable fix context for the LLM (e.g. available components, correct signature).
	hint: string?,
	-- "warning" when the program still renders; absent means error.
	severity: "warning"?,
}

-- Built-in action types for host app events.
export type BuiltinActionType = "continue_conversation" | "open_url"

local BuiltinActionType = {
	ContinueConversation = "continue_conversation",
	OpenUrl = "open_url",
}

-- A single step in an ActionPlan.
export type ActionStep =
	{ type: "run", statementId: string, refType: "query" | "mutation" }
	| { type: "continue_conversation", message: string, context: any? }
	| { type: "open_url", url: string }
	| { type: "set", target: string, valueAST: any }
	| { type: "reset", targets: { string } }
	| { type: "custom_action", name: string, params: { [string]: any } }

-- An ordered sequence of steps to execute when a button is clicked.
export type ActionPlan = {
	steps: { ActionStep },
}

-- Structured action event fired by interactive components.
export type ActionEvent = {
	-- Action type. See `BuiltinActionType` for built-in types.
	type: string,
	-- Action-specific params (e.g. { url } for OpenUrl, custom params for Custom).
	params: { [string]: any },
	-- Human-readable label for the action (displayed as user message in chat).
	humanFriendlyMessage: string,
	-- Raw form state at the time of the action — all field values.
	formState: { [string]: any }?,
	-- The form name that triggered this action, if any.
	formName: string?,
}

-- Extracted info about a Query() call from the parsed program.
export type QueryStatementInfo = {
	-- Statement name that holds this query (e.g. "metrics").
	statementId: string,
	-- First arg AST — the tool name (should evaluate to a string).
	toolAST: any?,
	-- Second arg AST — the arguments object (may contain $var refs).
	argsAST: any?,
	-- Third arg AST — default data returned before fetch resolves.
	defaultsAST: any?,
	-- Fourth arg AST — refresh interval in seconds.
	refreshAST: any?,
	-- Pre-computed $variable deps from argsAST (extracted at parse time).
	deps: { string }?,
	-- Queries whose results this query's tool name or args read. It runs only once each has a result.
	waitFor: { string }?,
	-- False while the Query() call is still being streamed.
	complete: boolean,
}

-- Extracted info about a Mutation() call from the parsed program.
export type MutationStatementInfo = {
	-- Statement name that holds this mutation (e.g. "createResult").
	statementId: string,
	-- First arg AST — the tool name (should evaluate to a string).
	toolAST: any?,
	-- Second arg AST — the arguments object (may contain $var refs).
	argsAST: any?,
}

-- The output of a single `parser.parse(text)` call.
export type ParseResult = {
	-- The root ElementNode (typically a Root component), or null if parsing hasn't produced one yet.
	root: ElementNode?,
	-- Set when the entry picks a component at runtime (`root = $t ? A : B`); see `evaluateRoot`.
	rootExpression: any?,
	meta: {
		-- True if the parser detected truncated/incomplete input.
		incomplete: boolean,
		-- Names of references used but not yet defined (dropped as null in output).
		unresolved: { string },
		-- Names of value statements defined but not reachable from root.
		orphaned: { string },
		-- Total number of `identifier = Expression` statements parsed.
		statementCount: number,
		-- Prop validation errors.
		errors: { ValidationError },
	},
	-- $variable declarations — maps "$varName" to its materialized default value.
	stateDeclarations: { [string]: any },
	-- Extracted Query() calls with their positional args as AST nodes.
	queryStatements: { QueryStatementInfo },
	-- Extracted Mutation() calls with their positional args as AST nodes.
	mutationStatements: { MutationStatementInfo },
}

return {
	isElementNode = isElementNode,
	BuiltinActionType = BuiltinActionType,
}
