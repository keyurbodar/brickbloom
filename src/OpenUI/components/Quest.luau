--!strict
-- Quest: a game-style quest scroll with description, objectives, rewards and an accept button.

local Js = require("../lang/js")
local P = require("./primitives")

local function stringProp(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local title = stringProp(props.title)
	local description = stringProp(props.description)
	local action = props.action
	if action == Js.null then
		action = nil
	end
	local hasAction = action ~= nil
	local disabled = ctx.isStreaming == true

	local objectives = ctx.renderList(props.objectives)
	if objectives == nil then
		objectives = {}
	end
	local rewards = ctx.renderList(props.rewards)
	if rewards == nil then
		rewards = {}
	end

	local children: { any } = {
		P.badge(theme, {
			name = "QuestBadge",
			text = "QUEST",
			tone = "primary",
		}),
		P.text(theme, {
			name = "Title",
			text = title,
			role = "display",
			size = "xl",
			color = theme.color.text,
			wrap = true,
			layoutSize = UDim2.new(1, 0, 0, 0),
		}),
		P.text(theme, {
			name = "Description",
			text = description,
			role = "body",
			size = "md",
			color = theme.color.text,
			wrap = true,
			layoutSize = UDim2.new(1, 0, 0, 0),
		}),
	}

	if #objectives > 0 then
		table.insert(children, P.divider(theme))
		table.insert(
			children,
			P.text(theme, {
				name = "ObjectivesTitle",
				text = "Objectives",
				role = "heading",
				size = "sm",
				color = theme.color.textMuted,
				wrap = false,
				layoutSize = UDim2.new(1, 0, 0, 0),
			})
		)
		table.insert(
			children,
			P.stack(theme, {
				name = "Objectives",
				direction = "column",
				gap = theme.space.sm,
				size = UDim2.new(1, 0, 0, 0),
			}, objectives)
		)
	end

	if #rewards > 0 then
		table.insert(
			children,
			P.text(theme, {
				name = "RewardsTitle",
				text = "Rewards",
				role = "heading",
				size = "sm",
				color = theme.color.textMuted,
				wrap = false,
				layoutSize = UDim2.new(1, 0, 0, 0),
			})
		)
		table.insert(
			children,
			P.stack(theme, {
				name = "Rewards",
				direction = "horizontal",
				gap = theme.space.sm,
				align = "center",
				wrap = true,
				size = UDim2.new(1, 0, 0, 0),
			}, rewards)
		)
	end

	if hasAction then
		table.insert(
			children,
			P.button(theme, ctx, {
				actionKey = "Accept quest",
				name = "AcceptButton",
				label = "Accept Quest",
				variant = "primary",
				size = "lg",
				disabled = disabled,
				onPress = function()
					if disabled or ctx.isStreaming == true then
						return
					end
					ctx.trigger("Accept quest", action)
				end,
			})
		)
	end

	local content = P.stack(theme, {
		name = "QuestContent",
		direction = "column",
		gap = theme.space.md,
		size = UDim2.new(1, 0, 0, 0),
	}, children)

	return P.panel(theme, {
		name = "Quest",
		radius = theme.radius.lg,
		padding = theme.space.lg,
		gradient = theme.gradient.surface,
		shadow = true,
	}, content)
end

return {
	name = "Quest",
	description = "Quest offer or tracker with description, objectives, rewards and an optional accept button.",
	props = {
		{
			"title",
			{ type = "string" },
			required = true,
			description = "Quest name.",
		},
		{
			"description",
			{ type = "string" },
			required = true,
			description = "One or two short sentences explaining the quest.",
		},
		{
			"objectives",
			{
				type = "array",
				items = { ["$ref"] = "#/$defs/Objective" },
			},
			required = true,
			description = "Quest objectives to complete.",
		},
		{
			"rewards",
			{
				type = "array",
				items = { ["$ref"] = "#/$defs/Reward" },
			},
			required = true,
			description = "Rewards granted on completion.",
		},
		{
			"action",
			{ ["$ref"] = "#/$defs/ActionExpression" },
			description = "Optional action for accepting or tracking the quest, usually @ToAssistant.",
		},
	},
	component = component,
}
