--!strict
-- Tag: chunky semantic status or rarity badge.

local Js = require("../lang/js")
local P = require("./primitives")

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

local function resolveTone(theme: any, props: any): string
	if type(props.tone) == "string" and props.tone ~= "" and theme.tone[props.tone] ~= nil then
		return tostring(props.tone)
	end
	local legacy = props.color
	if legacy == "green" then
		return "success"
	elseif legacy == "red" then
		return "danger"
	elseif legacy == "gray" then
		return "neutral"
	end
	return "neutral"
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local text = if not Js.isNullish(props.text) then tostring(props.text) else ""
	local tone = resolveTone(theme, props)
	return P.badge(theme, {
		name = "Tag",
		text = text,
		tone = tone,
	})
end

return {
	name = "Tag",
	description = "Small bold badge for statuses, tags or rarity; prefer tone over colour.",
	props = {
		{
			"text",
			{ type = "string" },
			required = true,
			description = "Short badge text.",
		},
		{
			"color",
			Js.ordered({ type = "string", enum = Js.array({ "gray", "green", "red" }) }, { "type", "enum" }),
			description = "Legacy colour alias (gray, green, red); prefer tone.",
		},
		{
			"tone",
			Js.ordered({ type = "string", enum = Js.array(COMPONENT_ENUM) }, { "type", "enum" }),
			description = "Semantic tone; pass null for color when using this.",
		},
	},
	component = component,
}
