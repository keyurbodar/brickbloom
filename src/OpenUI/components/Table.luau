--!strict
-- Table: a chunky game data grid with a header row, alternating row tints and
-- native scrolling for wide or long tables.

local Js = require("../lang/js")
local P = require("./primitives")
local V = require("../render/vnode")

local MAX_VISIBLE_ROWS = 8

local function asList(value: any): { any }
	if value == nil or Js.isNullish(value) then
		return {}
	end
	if type(value) ~= "table" then
		return {}
	end
	return value
end

local function entryProps(entry: any, typeName: string): any
	if type(entry) ~= "table" or entry == Js.null then
		return nil
	end
	if entry.type == "element" and entry.props ~= nil then
		return entry.props
	end
	if entry.typeName == typeName and entry.props ~= nil then
		return entry.props
	end
	return entry
end

local function isArrayRow(row: any): boolean
	if type(row) ~= "table" or row == Js.null then
		return false
	end
	if Js.isArray(row) then
		return true
	end
	local count = #row
	if count == 0 then
		return false
	end
	for key in row do
		if type(key) ~= "number" then
			return false
		end
	end
	return true
end

local function cellText(value: any): string
	if value == nil or Js.isNullish(value) then
		return ""
	end
	local kind = type(value)
	if kind == "number" then
		if value ~= value then
			return "NaN"
		end
		if value == math.huge then
			return "∞"
		end
		if value == -math.huge then
			return "-∞"
		end
		if value == math.floor(value) and math.abs(value) < 1e15 then
			return string.format("%d", value)
		end
		return tostring(value)
	end
	if kind == "string" then
		return value
	end
	if kind == "boolean" then
		return if value then "true" else "false"
	end
	return tostring(value)
end

local function isNumeric(value: any): boolean
	if type(value) == "number" then
		return true
	end
	if type(value) == "string" and value ~= "" then
		return tonumber(value) ~= nil
	end
	return false
end

local function viewportWidth(ctx: any): number
	local platform = if type(ctx) == "table" then ctx.platform else nil
	local viewport = if type(platform) == "table" then platform.viewport else nil
	if viewport ~= nil then
		local ok, width = pcall(function()
			return viewport.X
		end)
		if ok and type(width) == "number" and width > 0 then
			return width
		end
	end
	return 390
end

local function textNode(theme: any, props: any, width: number, height: number)
	local node = P.text(theme, {
		name = props.name or "Cell",
		text = props.text,
		role = props.role or "body",
		size = "sm",
		color = props.color or theme.color.text,
		align = props.align or "left",
		wrap = false,
		layoutSize = UDim2.fromOffset(width, height),
		automaticSize = Enum.AutomaticSize.None,
	})
	local ok, truncate = pcall(function()
		return Enum.TextTruncate.AtEnd
	end)
	if ok and truncate ~= nil then
		node.props.TextTruncate = truncate
	end
	return node
end

local function rowFrame(theme: any, name: string, width: number, height: number, options: any, cells: { any })
	return V.h("Frame", {
		Name = name,
		BackgroundColor3 = options.color,
		BackgroundTransparency = options.transparency or 0,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(width, height),
		ClipsDescendants = true,
		Active = false,
	}, {
		V.h("UIListLayout", {
			Name = "Layout",
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, theme.space.sm),
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
		V.h("UIPadding", {
			PaddingLeft = UDim.new(0, theme.space.sm),
			PaddingRight = UDim.new(0, theme.space.sm),
		}),
		cells,
	})
end

local function emptyView(ctx: any)
	local theme = ctx.theme
	local content = P.stack(theme, {
		name = "TableEmpty",
		direction = "column",
		gap = theme.space.sm,
	}, {
		P.text(theme, {
			name = "Empty",
			text = "No data",
			role = "body",
			size = "md",
			color = theme.color.textMuted,
			align = "center",
		}),
	})
	return P.panel(theme, {
		name = "Table",
		padding = theme.space.lg,
		radius = theme.radius.md,
	}, content)
end

local function component(props: any, ctx: any): any
	local theme = ctx.theme

	local columns: { any } = {}
	for _, raw in ipairs(asList(props.columns)) do
		local entry = entryProps(raw, "Col")
		if type(entry) == "table" then
			local key = nil
			if entry.key ~= nil and not Js.isNullish(entry.key) then
				key = tostring(entry.key)
			end
			table.insert(columns, {
				label = if entry.label ~= nil and not Js.isNullish(entry.label)
					then tostring(entry.label)
					else "",
				data = asList(entry.data),
				key = key,
			})
		end
	end
	if #columns == 0 then
		return emptyView(ctx)
	end

	local rowsInput = asList(props.rows)
	local useRows = #rowsInput > 0
	local cells: { { any } } = {}
	local rowCount = 0

	if useRows then
		rowCount = #rowsInput
		for ci, column in ipairs(columns) do
			local columnCells: { any } = {}
			for ri = 1, rowCount do
				local row = rowsInput[ri]
				local value = nil
				if type(row) == "table" and row ~= Js.null then
					if isArrayRow(row) then
						value = row[ci]
					elseif column.key ~= nil then
						value = row[column.key]
					end
				end
				if value == nil or Js.isNullish(value) then
					if #column.data >= ri then
						value = column.data[ri]
					end
				end
				columnCells[ri] = value
			end
			cells[ci] = columnCells
		end
	else
		for _, column in ipairs(columns) do
			if #column.data > rowCount then
				rowCount = #column.data
			end
		end
		for ci, column in ipairs(columns) do
			local columnCells: { any } = {}
			for ri = 1, rowCount do
				columnCells[ri] = column.data[ri]
			end
			cells[ci] = columnCells
		end
	end

	if rowCount == 0 then
		return emptyView(ctx)
	end

	local viewport = viewportWidth(ctx)
	local horizontalPadding = theme.space.sm * 2
	local columnGap = theme.space.sm
	local available = math.max(theme.space.xl * 5, viewport - theme.space.lg * 2)

	local headerHeight = theme.space.xl + theme.space.lg
	local rowHeight = headerHeight + theme.space.xs

	local charWidth = theme.text.sm * 0.6
	local minColumn = theme.space.xl * 2 + theme.space.lg
	local maxColumn = theme.space.xl * 8
	local widths: { number } = {}
	local totalWidth = 0

	for ci, column in ipairs(columns) do
		local longest = #column.label
		for ri = 1, rowCount do
			local text = cellText(cells[ci][ri])
			if #text > longest then
				longest = #text
			end
		end
		local width = math.clamp(theme.space.xl + longest * charWidth, minColumn, maxColumn)
		widths[ci] = width
		totalWidth += width
	end

	totalWidth += columnGap * (#columns - 1) + horizontalPadding * 2
	if totalWidth < available then
		local extra = math.floor((available - totalWidth) / #columns)
		for ci = 1, #columns do
			widths[ci] += extra
		end
		totalWidth += extra * #columns
		local remainder = available - totalWidth
		if remainder > 0 then
			widths[#columns] += remainder
			totalWidth += remainder
		end
	end

	local headerCells: { any } = {}
	for ci, column in ipairs(columns) do
		table.insert(
			headerCells,
			textNode(theme, {
				name = "HeaderText",
				text = column.label,
				role = "heading",
				color = theme.color.text,
				align = "left",
			}, widths[ci], headerHeight)
		)
	end
	local header = rowFrame(theme, "Header", totalWidth, headerHeight, {
		color = theme.color.surfaceAlt,
		transparency = 0,
	}, headerCells)

	local rowNodes: { any } = {}
	for ri = 1, rowCount do
		local rowCells: { any } = {}
		for ci = 1, #columns do
			local value = cells[ci][ri]
			table.insert(
				rowCells,
				textNode(theme, {
					name = "Cell",
					text = cellText(value),
					role = "body",
					color = theme.color.text,
					align = if isNumeric(value) then "right" else "left",
				}, widths[ci], rowHeight)
			)
		end
		local even = ri % 2 == 0
		table.insert(
			rowNodes,
			rowFrame(theme, "Row", totalWidth, rowHeight, {
				color = if even then theme.color.surfaceAlt else theme.color.surface,
				transparency = if even then 0.2 else 0,
			}, rowCells)
		)
	end

	local visibleRows = math.min(rowCount, MAX_VISIBLE_ROWS)
	local tableHeight = headerHeight + visibleRows * rowHeight
	local totalHeight = headerHeight + rowCount * rowHeight

	local content = V.h("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(totalWidth, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ClipsDescendants = false,
	}, {
		V.h("UIListLayout", {
			Name = "Layout",
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		header,
		rowNodes,
	})

	local scroll = V.h("ScrollingFrame", {
		Name = "Scroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.fromOffset(totalWidth, totalHeight),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.XY,
		ScrollBarThickness = theme.space.sm,
		ScrollBarImageColor3 = theme.color.border,
		ClipsDescendants = true,
		Active = true,
	}, content)

	return P.panel(theme, {
		name = "Table",
		padding = 0,
		radius = theme.radius.md,
		size = UDim2.new(1, 0, 0, tableHeight),
		automaticSize = Enum.AutomaticSize.None,
		clipsDescendants = true,
	}, scroll)
end

return {
	name = "Table",
	description = "Table of columns, optionally filled from row objects via Col keys.",
	props = {
		{
			"columns",
			{
				type = "array",
				items = { ["$ref"] = "#/$defs/Col" },
			},
			required = true,
			description = "Table columns in display order.",
		},
		{
			"rows",
			{
				type = "array",
				items = { type = "object" },
			},
			description = "Optional row objects; columns with a key read that field from each row.",
		},
	},
	component = component,
}
