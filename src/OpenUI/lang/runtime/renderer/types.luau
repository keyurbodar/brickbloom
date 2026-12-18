--!strict
-- The renderer runtime's public types (implementation in runtime.ts).

-- What one message's runtime is created with. Getters are read live.
export type RendererOptions = {
	-- Fixed for the runtime's life: a new library needs a new runtime.
	library: any,
	-- Restored state (`$`-keys are bindings, other keys forms); re-applied when its content changes.
	initialState: (() -> { [string]: any }?)?,
	-- The app's tool provider; switching to or from null builds a new query manager.
	toolProvider: (() -> any)?,
	-- The app's callbacks, read on every call.
	callbacks: (() -> RendererCallbacks)?,
	-- Optional scheduler override for deterministic tests; defaults to the task library.
	task: any?,
}

export type RendererCallbacks = {
	onAction: ((event: any) -> ())?,
	onStateUpdate: ((state: { [string]: any }) -> ())?,
	-- Current errors; `[]` once they clear. Without it, one console.error.
	onError: ((errors: { any }) -> ())?,
	-- The raw (unevaluated) parse result, once per new result.
	onParseResult: ((result: any) -> ())?,
}

-- What components read. Keeps its identity while text streams in.
export type RendererView = {
	-- Streaming, or a framed response not complete yet: components disable interactions.
	isStreaming: boolean,
	store: any,
	queryManager: any,
	evaluationContext: any,
	triggerAction: any,
	getFieldValue: (formName: any, name: string) -> any,
	setFieldValue: (
		formName: any,
		componentType: any,
		name: string,
		value: any,
		shouldTriggerSaveCallback: boolean?
	) -> (),
	-- Persist a component's default (call from an effect when its inputs change); gated inside.
	applyDefault: (request: any) -> (),
}

-- What the renderer draws.
export type RendererTree = {
	root: any,
	-- A query is waiting for generation or fetching.
	isQueryLoading: boolean,
	-- Failed queries: their fallback values must not be shown as current data.
	queryErrors: { any },
}

export type RendererRuntime = {
	-- Memoized: returns the same objects while nothing changed; commit() acts on the latest render.
	render: (response: string?, isStreaming: boolean) -> { view: RendererView, tree: RendererTree },
	-- Client only: attach queries, listen to the store, commit.
	mount: () -> (),
	-- After each render: sync state, queries, mutations, errors, parse result. Keyed; repeats are no-ops.
	commit: () -> (),
	-- Release the store listeners and the query manager.
	unmount: () -> (),
	-- Store and query notifications: render again.
	subscribe: (listener: () -> ()) -> () -> (),
	-- Refetch the failed queries.
	retry: () -> (),
	-- The current raw parse result (for action handlers).
	getParseResult: () -> any,
	-- A boundary's render failure, or null when it rendered. Ignored while streaming.
	setRenderError: (owner: any, failure: any) -> (),
	-- Server render only: deliver onParseResult and onError for the last render.
	reportOnServer: () -> (),
}

return {}
