--!strict
-- @openuidev/lang-core/runtime — the kit a framework renderer is built on.

local Actions = require("./renderer/actions")
local Errors = require("./renderer/errors")
local RendererRuntime = require("./renderer/runtime")
local State = require("./renderer/state")
local Tools = require("./renderer/tools")
local Types = require("./renderer/types")
local Reactive = require("../reactive")
local FieldValidatorModule = require("./field-validator")
local RendersSame = require("./renders-same")

-- ── Renderer runtime: one per message ──
export type ActionConfig = Actions.ActionConfig
export type TriggerAction = Actions.TriggerAction
export type RenderFailure = Errors.RenderFailure
export type DefaultValueRequest = State.DefaultValueRequest
export type ToolProviderInput = Tools.ToolProviderInput
export type RendererCallbacks = Types.RendererCallbacks
export type RendererOptions = Types.RendererOptions
export type RendererRuntime = Types.RendererRuntime
export type RendererTree = Types.RendererTree
export type RendererView = Types.RendererView

-- ── View helpers ──
export type FieldErrors = FieldValidatorModule.FieldErrors
export type FieldErrorsCell = FieldValidatorModule.FieldErrorsCell
export type FieldValidator = FieldValidatorModule.FieldValidator

return {
	createRendererRuntime = RendererRuntime.createRendererRuntime,
	reactive = Reactive.reactive,
	createFieldValidator = FieldValidatorModule.createFieldValidator,
	rendersSame = RendersSame.rendersSame,
}
