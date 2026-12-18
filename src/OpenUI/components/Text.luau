--!strict
-- Text: body or heading copy with light markdown rendered as RichText.

local Js = require("../lang/js")
local P = require("./primitives")

local markdownOk, MarkdownModule = pcall(require, "./markdown")
local Markdown: any = if markdownOk then MarkdownModule else nil

local COMPONENT_ENUM = {
	"neutral",
	"primary",
	"success",
	"warning",
	"danger",
	"info",
	"common",
	"uncommon",
	"rare",
	"epic",
	"legendary",
	"mythic",
}

local function toneColor(theme: any, rawTone: any): any
	if type(rawTone) == "string" and rawTone ~= "neutral" then
		local tone = theme.tone[rawTone]
		if tone ~= nil then
			return tone.glow or tone.fill or theme.color.text
		end
	end
	return theme.color.text
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local rawText = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local rendered = rawText
	local rich = false
	if Markdown ~= nil and type(Markdown.toRichText) == "function" then
		local ok, result = pcall(Markdown.toRichText, rawText)
		if ok and type(result) == "string" then
			rendered = result
			rich = true
		end
	end

	local variant = if type(props.variant) == "string" and props.variant ~= "body"
		then tostring(props.variant)
		else "body"
	local role = if variant == "heading" then "heading" else "body"
	local size = if type(props.size) == "string" then tostring(props.size) else nil
	local color = toneColor(theme, props.tone)

	return P.text(theme, {
		name = "Text",
		text = rendered,
		rich = rich,
		role = role,
		size = size,
		color = color,
		wrap = true,
	})
end

return {
	name = "Text",
	description = "Short run of body copy with light markdown (**bold**, *italic*, lists).",
	props = {
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Short game copy; supports **bold**, *italic* and simple lists.",
		},
		{
			"variant",
			Js.ordered({ type = "string", enum = Js.array({ "body", "heading" }) }, { "type", "enum" }),
			description = "Legacy text role: body or heading (prefer Title for headings).",
		},
		{
			"size",
			Js.ordered({ type = "string", enum = Js.array({ "sm", "md", "lg" }) }, { "type", "enum" }),
			description = "Text size: sm for labels, md for body, lg for emphasis.",
		},
		{
			"tone",
			Js.ordered({ type = "string", enum = Js.array(COMPONENT_ENUM) }, { "type", "enum" }),
			description = "Semantic tone for status or rarity colouring.",
		},
	},
	component = component,
}
