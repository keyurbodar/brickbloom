--!strict
-- Leaderboard: ranked player rows with medals, alternating tints and a capped scroll area.

local Js = require("../lang/js")
local V = require("../render/vnode")
local P = require("./primitives")

local MAX_VISIBLE_ROWS = 10

local function stringProp(value: any): string
	if value == nil or value == Js.null then
		return ""
	end
	return tostring(value)
end

local function formatNumber(value: number): string
	if value == math.floor(value) and math.abs(value) < 1e15 then
		return string.format("%d", value)
	end
	return tostring(value)
end

local function optionalNumber(value: any): number?
	if value == nil or value == Js.null then
		return nil
	end
	local n = tonumber(value)
	if n == nil or n ~= n then
		return nil
	end
	return n
end

type Row = {
	rank: number,
	name: string,
	score: number,
	icon: string?,
}

local function readRows(raw: any): { Row }
	local rows: { Row } = {}
	if type(raw) ~= "table" or raw == Js.null then
		return rows
	end
	for index = 1, #raw do
		local item = raw[index]
		local rank = index
		local name = ""
		local score = 0
		local icon: string? = nil
		if type(item) == "table" and item ~= Js.null then
			if Js.isArray(item) then
				if type(item[1]) == "number" and type(item[2]) == "string" then
					rank = optionalNumber(item[1]) or index
					name = tostring(item[2])
					score = optionalNumber(item[3]) or 0
					if type(item[4]) == "string" then
						icon = item[4]
					end
				else
					rank = index
					if item[1] ~= nil and item[1] ~= Js.null then
						name = tostring(item[1])
					end
					score = optionalNumber(item[2]) or 0
					if type(item[3]) == "string" then
						icon = item[3]
					end
				end
			else
				rank = optionalNumber(item.rank) or index
				if item.name ~= nil and item.name ~= Js.null then
					name = tostring(item.name)
				end
				score = optionalNumber(item.score) or 0
				if type(item.icon) == "string" and item.icon ~= "" then
					icon = item.icon
				end
			end
		elseif item ~= nil and item ~= Js.null then
			name = tostring(item)
		end
		table.insert(rows, {
			rank = rank,
			name = name,
			score = score,
			icon = icon,
		})
	end
	return rows
end

local function rankLabel(rank: number): string
	if rank == 1 then
		return "🥇"
	elseif rank == 2 then
		return "🥈"
	elseif rank == 3 then
		return "🥉"
	end
	return "#" .. formatNumber(rank)
end

local function buildRow(theme: any, row: Row, index: number, gap: number): any
	local rank = row.rank
	local rankText = rankLabel(rank)
	local scoreText = formatNumber(row.score)
	local isTinted = index % 2 == 0

	local rankWidth = theme.text.lg * 2
	local scoreWidth =
		math.max(theme.text.md * 2, math.ceil(#scoreText * theme.text.sm * 0.62) + theme.space.xs)
	local children: { any } = {
		P.text(theme, {
			name = "Rank",
			text = rankText,
			role = "heading",
			size = "md",
			color = if rank >= 1 and rank <= 3
				then P.ink(theme, theme.tone.legendary, nil, true)
				else theme.color.textMuted,
			wrap = false,
			layoutSize = UDim2.fromOffset(rankWidth, 0),
			automaticSize = Enum.AutomaticSize.Y,
		}),
	}
	if row.icon ~= nil then
		table.insert(
			children,
			P.icon(theme, {
				name = "Icon",
				glyph = row.icon,
				size = theme.text.md,
				color = theme.color.text,
			})
		)
	end
	-- The name takes whatever rank, icon and score leave, wrapping rather than pushing the score out.
	local nameNode = P.text(theme, {
		name = "Name",
		text = row.name,
		role = "body",
		weight = "semibold",
		size = "sm",
		color = theme.color.text,
		wrap = true,
		layoutSize = UDim2.new(0, 0, 0, 0),
		automaticSize = Enum.AutomaticSize.Y,
	})
	nameNode.children = { V.h("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }) }
	table.insert(children, nameNode)
	table.insert(
		children,
		P.text(theme, {
			name = "Score",
			text = scoreText,
			role = "heading",
			size = "sm",
			color = theme.color.text,
			align = "right",
			wrap = false,
			layoutSize = UDim2.fromOffset(scoreWidth, 0),
			automaticSize = Enum.AutomaticSize.Y,
		})
	)

	local inner = P.stack(theme, {
		name = "RowContent",
		direction = "horizontal",
		gap = gap,
		align = "center",
		size = UDim2.new(1, 0, 0, 0),
	}, children)

	return V.h("Frame", {
		Name = "Row",
		Key = "row:" .. tostring(index),
		BackgroundColor3 = theme.color.surfaceAlt,
		BackgroundTransparency = if isTinted then 0.25 else 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ClipsDescendants = true,
		Active = false,
		LayoutOrder = index,
		Enter = P.enter(theme).Enter,
	}, {
		V.h("UICorner", { CornerRadius = UDim.new(0, theme.radius.sm) }),
		V.h("UIPadding", {
			PaddingTop = UDim.new(0, theme.space.sm),
			PaddingBottom = UDim.new(0, theme.space.sm),
			PaddingLeft = UDim.new(0, theme.space.sm),
			PaddingRight = UDim.new(0, theme.space.sm),
		}),
		inner,
	})
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme
	local title = stringProp(props.title)
	local rows = readRows(props.rows)
	local gap = theme.space.xs

	local children: { any } = {}
	if title ~= "" then
		table.insert(
			children,
			P.text(theme, {
				name = "Title",
				text = title,
				role = "display",
				size = "lg",
				color = theme.color.text,
				wrap = true,
				layoutSize = UDim2.new(1, 0, 0, 0),
			})
		)
	end

	if #rows == 0 then
		table.insert(
			children,
			P.text(theme, {
				name = "Empty",
				text = "No players yet",
				role = "body",
				size = "sm",
				color = theme.color.textMuted,
				wrap = true,
				layoutSize = UDim2.new(1, 0, 0, 0),
			})
		)
	else
		local visibleCount = math.min(#rows, MAX_VISIBLE_ROWS)
		local rowHeight = math.ceil(theme.text.md * 1.35 + theme.space.md * 2)
		local visibleHeight = visibleCount * rowHeight + math.max(0, visibleCount - 1) * gap

		local rowNodes: { any } = {}
		for index, row in ipairs(rows) do
			table.insert(rowNodes, buildRow(theme, row, index, gap))
		end

		local list = V.h("ScrollingFrame", {
			Name = "Rows",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, visibleHeight),
			AutomaticSize = Enum.AutomaticSize.None,
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = theme.space.sm,
			ScrollBarImageColor3 = theme.color.textMuted,
			ScrollBarImageTransparency = 0.35,
			ElasticBehavior = Enum.ElasticBehavior.Never,
			ClipsDescendants = true,
			Active = true,
			Enter = P.enter(theme).Enter,
		}, {
			V.h("UIListLayout", {
				Name = "RowsLayout",
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, gap),
				HorizontalAlignment = Enum.HorizontalAlignment.Left,
			}),
			rowNodes,
		})
		table.insert(children, list)
	end

	local content = P.stack(theme, {
		name = "LeaderboardContent",
		direction = "column",
		gap = theme.space.sm,
		size = UDim2.new(1, 0, 0, 0),
	}, children)

	return P.panel(theme, {
		name = "Leaderboard",
		radius = theme.radius.lg,
		padding = theme.space.md,
		gradient = theme.gradient.surface,
		shadow = true,
	}, content)
end

return {
	name = "Leaderboard",
	description = "Ranked player leaderboard list.",
	props = {
		{
			"rows",
			{
				type = "array",
				items = {
					type = "object",
					properties = Js.ordered({
						rank = {
							type = "number",
							description = "Leaderboard position, 1 is best.",
						},
						name = {
							type = "string",
							description = "Player name.",
						},
						score = {
							type = "number",
							description = "Score or points.",
						},
						icon = {
							type = "string",
							description = "Optional emoji or glyph.",
						},
					}, { "rank", "name", "score", "icon" }),
					required = Js.array({ "rank", "name", "score" }),
				},
				description = "Ranked rows sorted best first.",
			},
			required = true,
			description = "Ranked rows sorted best first.",
		},
		{
			"title",
			{ type = "string" },
			description = "Optional leaderboard title.",
		},
	},
	component = component,
}
