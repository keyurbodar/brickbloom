--!strict
-- Markdown -> Roblox RichText helpers for model-written text props.
--
-- Roblox TextLabels render a small RichText subset (<b>, <i>, <u>, <s>, <font>).
-- This module turns the light markdown models emit into that subset, never
-- emitting unbalanced tags: unmatched markers (common while streaming) fall
-- back to literal escaped text. Pure Luau: no Roblox APIs.

local Markdown = {}

export type RichTextOptions = {
	codeColor: string?,
	headingSizes: { [number]: number }?,
}

export type BlockKind = "paragraph" | "heading" | "list" | "code" | "quote"

export type Block = {
	kind: BlockKind,
	text: string,
	level: number?,
	items: { string }?,
}

type InlineNode = {
	kind: string, -- "text" | "code" | "bold" | "italic" | "strike" | "link"
	text: string,
	children: { InlineNode },
}

type Token = {
	kind: string, -- "head" | "text" | "code" | "node" | "delim"
	text: string,
	char: string,
	count: number,
	canOpen: boolean,
	canClose: boolean,
	inline: InlineNode?,
	prev: Token?,
	next: Token?,
}

local ESCAPES: { [string]: string } = {
	["&"] = "&amp;",
	["<"] = "&lt;",
	[">"] = "&gt;",
	['"'] = "&quot;",
	["'"] = "&apos;",
}

function Markdown.escape(s: string): string
	if not string.find(s, "[&<>\"']") then
		return s
	end
	return (string.gsub(s, "[&<>\"']", function(ch: string): string
		return ESCAPES[ch]
	end))
end

local function trim(s: string): string
	return (string.match(s, "^%s*(.-)%s*$") or s)
end

local function splitLines(text: string): { string }
	local normalized = string.gsub(text, "\r\n?", "\n")
	local lines: { string } = {}
	local start = 1
	while true do
		local nl = string.find(normalized, "\n", start, true)
		if not nl then
			table.insert(lines, string.sub(normalized, start))
			break
		end
		table.insert(lines, string.sub(normalized, start, nl - 1))
		start = nl + 1
	end
	return lines
end

-- Strip markdown hard-break syntax at the end of a line: trailing spaces and a
-- trailing backslash before a newline. The newline itself is preserved by the
-- caller.
local function cleanLine(line: string, hasNewline: boolean): string
	local s = string.gsub(line, "[ \t]+$", "")
	if hasNewline and #s > 0 and string.sub(s, -1) == "\\" then
		s = string.sub(s, 1, -2)
		s = string.gsub(s, "[ \t]+$", "")
	end
	return s
end

-- ── Inline parsing ──────────────────────────────────────────────────────────

local function newToken(kind: string): Token
	return {
		kind = kind,
		text = "",
		char = "",
		count = 0,
		canOpen = false,
		canClose = false,
		inline = nil,
		prev = nil,
		next = nil,
	}
end

local function appendToken(head: Token, tail: Token, tok: Token): Token
	tail.next = tok
	tok.prev = tail
	return tok
end

local function appendText(head: Token, tail: Token, text: string): Token
	if text == "" then
		return tail
	end
	if tail.kind == "text" then
		tail.text ..= text
		return tail
	end
	local tok = newToken("text")
	tok.text = text
	return appendToken(head, tail, tok)
end

local function isSpaceByte(b: number?): boolean
	return b == 32 or b == 9 or b == 10 or b == 13
end

local function isPunctByte(b: number?): boolean
	if b == nil then
		return false
	end
	return (b >= 33 and b <= 47) or (b >= 58 and b <= 64) or (b >= 91 and b <= 96) or (b >= 123 and b <= 126)
end

local function isAsciiPunctByte(b: number?): boolean
	return isPunctByte(b)
end

local function textNode(text: string): InlineNode
	return { kind = "text", text = text, children = {} }
end

local function wrapNode(kind: string, children: { InlineNode }): InlineNode
	return { kind = kind, text = "", children = children }
end

local function pushInline(list: { InlineNode }, node: InlineNode)
	if node.kind == "text" and node.text == "" then
		return
	end
	if node.kind == "text" and #list > 0 and list[#list].kind == "text" then
		list[#list].text ..= node.text
		return
	end
	table.insert(list, node)
end

local function tokenToInline(tok: Token): InlineNode
	if tok.kind == "text" then
		return textNode(tok.text)
	elseif tok.kind == "code" then
		return { kind = "code", text = tok.text, children = {} }
	elseif tok.kind == "node" then
		return tok.inline or textNode("")
	else
		return textNode(string.rep(tok.char, tok.count))
	end
end

local function parseInlineNodes(s: string): { InlineNode }
	local head = newToken("head")
	local tail = head

	-- Try to parse [label](url) at `start` (s[start] == "[").
	local function parseLinkAt(start: number): (string?, number?)
		local i = start + 1
		local depth = 1
		local labelEnd: number? = nil
		while i <= #s do
			local c = string.sub(s, i, i)
			if c == "\\" then
				i += 2
			elseif c == "`" then
				local j = string.find(s, "`", i + 1, true)
				if j then
					i = j + 1
				else
					i += 1
				end
			elseif c == "[" then
				depth += 1
				i += 1
			elseif c == "]" then
				depth -= 1
				if depth == 0 then
					labelEnd = i
					break
				end
				i += 1
			else
				i += 1
			end
		end
		if not labelEnd then
			return nil, nil
		end
		if string.sub(s, labelEnd + 1, labelEnd + 1) ~= "(" then
			return nil, nil
		end
		local j = labelEnd + 2
		local pdepth = 1
		local closePos: number? = nil
		while j <= #s do
			local c = string.sub(s, j, j)
			if c == "\\" then
				j += 2
			elseif c == "(" then
				pdepth += 1
				j += 1
			elseif c == ")" then
				pdepth -= 1
				if pdepth == 0 then
					closePos = j
					break
				end
				j += 1
			else
				j += 1
			end
		end
		if not closePos then
			return nil, nil
		end
		return string.sub(s, start + 1, labelEnd - 1), closePos + 1
	end

	local i = 1
	while i <= #s do
		local c = string.sub(s, i, i)
		if c == "\\" then
			local nextByte = string.byte(s, i + 1)
			if nextByte and isAsciiPunctByte(nextByte) then
				tail = appendText(head, tail, string.sub(s, i + 1, i + 1))
				i += 2
			else
				tail = appendText(head, tail, "\\")
				i += 1
			end
		elseif c == "`" then
			local runEnd = i
			while string.sub(s, runEnd + 1, runEnd + 1) == "`" do
				runEnd += 1
			end
			local runLen = runEnd - i + 1
			local closeStart: number? = nil
			local j = runEnd + 1
			while j <= #s do
				if string.sub(s, j, j) == "`" then
					local k = j
					while string.sub(s, k + 1, k + 1) == "`" do
						k += 1
					end
					if k - j + 1 == runLen then
						closeStart = j
						break
					end
					j = k + 1
				else
					j += 1
				end
			end
			if closeStart then
				local code = string.sub(s, runEnd + 1, closeStart - 1)
				local tok = newToken("code")
				tok.text = code
				tail = appendToken(head, tail, tok)
				i = closeStart + runLen
			else
				tail = appendText(head, tail, string.sub(s, i, runEnd))
				i = runEnd + 1
			end
		elseif c == "[" then
			local label, nextPos = parseLinkAt(i)
			if label ~= nil and nextPos ~= nil then
				local labelNodes = parseInlineNodes(label)
				local linkTok = newToken("node")
				linkTok.inline = wrapNode("link", labelNodes)
				tail = appendToken(head, tail, linkTok)
				i = nextPos
			else
				tail = appendText(head, tail, "[")
				i += 1
			end
		elseif c == "*" or c == "_" or c == "~" then
			local runEnd = i
			while string.sub(s, runEnd + 1, runEnd + 1) == c do
				runEnd += 1
			end
			local count = runEnd - i + 1
			local prevByte = if i > 1 then string.byte(s, i - 1) else nil
			local nextByte = if runEnd < #s then string.byte(s, runEnd + 1) else nil
			local leftFlanking = nextByte ~= nil
				and not isSpaceByte(nextByte)
				and (
					not isPunctByte(nextByte)
					or prevByte == nil
					or isSpaceByte(prevByte)
					or isPunctByte(prevByte)
				)
			local rightFlanking = prevByte ~= nil
				and not isSpaceByte(prevByte)
				and (
					not isPunctByte(prevByte)
					or nextByte == nil
					or isSpaceByte(nextByte)
					or isPunctByte(nextByte)
				)
			local canOpen: boolean
			local canClose: boolean
			if c == "_" then
				canOpen = leftFlanking and (not rightFlanking or isPunctByte(prevByte))
				canClose = rightFlanking and (not leftFlanking or isPunctByte(nextByte))
			else
				canOpen = leftFlanking
				canClose = rightFlanking
			end
			local tok = newToken("delim")
			tok.char = c
			tok.count = count
			tok.canOpen = canOpen
			tok.canClose = canClose
			tail = appendToken(head, tail, tok)
			i = runEnd + 1
		else
			tail = appendText(head, tail, c)
			i += 1
		end
	end

	-- Resolve delimiter pairs into properly nested nodes. Leftover delimiters
	-- stay in the list and render as literal text.
	local cur: Token? = head.next
	while cur ~= nil do
		local nextCur = cur.next
		if cur.kind == "delim" and cur.canClose and cur.count > 0 then
			while cur.count > 0 do
				local opener: Token? = cur.prev
				local found: Token? = nil
				local use = 0
				while opener ~= nil and opener ~= head do
					if
						opener.kind == "delim"
						and opener.char == cur.char
						and opener.canOpen
						and opener.count > 0
					then
						local candidate = 0
						if cur.char == "~" then
							if opener.count >= 2 and cur.count >= 2 then
								candidate = 2
							end
						elseif opener.count >= 2 and cur.count >= 2 then
							candidate = 2
						else
							candidate = 1
						end
						if candidate > 0 then
							found = opener
							use = candidate
							break
						end
					end
					opener = opener.prev
				end
				if not found then
					break
				end
				local matchOpener = found
				matchOpener.count -= use
				cur.count -= use

				local children: { InlineNode } = {}
				local between = matchOpener.next
				while between ~= nil and between ~= cur do
					pushInline(children, tokenToInline(between))
					between = between.next
				end

				-- Remove the consumed tokens between opener and closer.
				matchOpener.next = cur
				cur.prev = matchOpener

				local wrapKind: string
				if cur.char == "~" then
					wrapKind = "strike"
				elseif use == 2 then
					wrapKind = "bold"
				else
					wrapKind = "italic"
				end
				local nodeTok = newToken("node")
				nodeTok.inline = wrapNode(wrapKind, children)
				matchOpener.next = nodeTok
				nodeTok.prev = matchOpener
				nodeTok.next = cur
				cur.prev = nodeTok

				if matchOpener.count == 0 then
					local before = matchOpener.prev
					if before ~= nil then
						before.next = nodeTok
						nodeTok.prev = before
					end
				end

				if cur.count == 0 then
					local before = nodeTok
					local after = cur.next
					before.next = after
					if after ~= nil then
						after.prev = before
					end
					cur = nil
					break
				end
			end
		end
		cur = nextCur
	end

	local result: { InlineNode } = {}
	local t = head.next
	while t ~= nil do
		pushInline(result, tokenToInline(t))
		t = t.next
	end
	return result
end

-- ── Rendering ───────────────────────────────────────────────────────────────

local function codeTagOpen(opts: RichTextOptions?): string
	if opts ~= nil and opts.codeColor ~= nil then
		local color = opts.codeColor
		if string.match(color, "^#?%x%x%x%x%x%x$") then
			if string.sub(color, 1, 1) ~= "#" then
				color = "#" .. color
			end
			return '<font face="RobotoMono" color="' .. color .. '">'
		end
	end
	return '<font face="RobotoMono">'
end

local function renderInlineRich(nodes: { InlineNode }, opts: RichTextOptions?): string
	local parts: { string } = {}
	for _, node in nodes do
		if node.kind == "text" then
			table.insert(parts, Markdown.escape(node.text))
		elseif node.kind == "code" then
			table.insert(parts, codeTagOpen(opts) .. Markdown.escape(node.text) .. "</font>")
		elseif node.kind == "bold" then
			table.insert(parts, "<b>" .. renderInlineRich(node.children, opts) .. "</b>")
		elseif node.kind == "italic" then
			table.insert(parts, "<i>" .. renderInlineRich(node.children, opts) .. "</i>")
		elseif node.kind == "strike" then
			table.insert(parts, "<s>" .. renderInlineRich(node.children, opts) .. "</s>")
		elseif node.kind == "link" then
			table.insert(parts, "<u>" .. renderInlineRich(node.children, opts) .. "</u>")
		end
	end
	return table.concat(parts)
end

local function renderInlinePlain(nodes: { InlineNode }): string
	local parts: { string } = {}
	for _, node in nodes do
		if node.kind == "text" then
			table.insert(parts, node.text)
		elseif node.kind == "code" then
			table.insert(parts, node.text)
		elseif
			node.kind == "bold"
			or node.kind == "italic"
			or node.kind == "strike"
			or node.kind == "link"
		then
			table.insert(parts, renderInlinePlain(node.children))
		end
	end
	return table.concat(parts)
end

-- Line-level syntax helpers. Each returns nil when the line is not that block.
local function parseHeadingLine(line: string): (number?, string?)
	local trimmedLeft = string.match(line, "^%s*(.*)$") or line
	local hashes, _, rest = string.match(trimmedLeft, "^(#+)(%s+)(.*)$")
	if hashes == nil then
		if string.match(trimmedLeft, "^#+$") then
			hashes = trimmedLeft
			rest = ""
		end
	end
	if hashes == nil then
		return nil, nil
	end
	local level = #hashes
	if level < 1 or level > 3 then
		return nil, nil
	end
	return level, rest
end

local function parseBulletLine(line: string): string?
	return string.match(line, "^%s*[-*]%s+(.*)$")
end

local function parseNumberedLine(line: string): (string?, string?)
	local prefix, content = string.match(line, "^%s*(%d+%.%s+)(.*)$")
	return prefix, content
end

local function parseQuoteLine(line: string): string?
	return string.match(line, "^%s*>%s?(.*)$")
end

local function isFenceLine(line: string): boolean
	local t = trim(line)
	return string.sub(t, 1, 3) == "```"
end

local function renderLineRich(line: string, hasNewline: boolean, opts: RichTextOptions?): string
	local cleaned = cleanLine(line, hasNewline)
	local level, headingText = parseHeadingLine(cleaned)
	if level ~= nil and headingText ~= nil then
		local inner = renderInlineRich(parseInlineNodes(headingText), opts)
		local sized = "<b>" .. inner .. "</b>"
		local headingSizes = if opts ~= nil then opts.headingSizes else nil
		if headingSizes ~= nil and headingSizes[level] ~= nil then
			sized = '<font size="' .. tostring(headingSizes[level]) .. '">' .. sized .. "</font>"
		end
		return sized
	end
	local bullet = parseBulletLine(cleaned)
	if bullet ~= nil then
		return "•  " .. renderInlineRich(parseInlineNodes(bullet), opts)
	end
	local numberPrefix, numberContent = parseNumberedLine(cleaned)
	if numberPrefix ~= nil and numberContent ~= nil then
		return numberPrefix .. renderInlineRich(parseInlineNodes(numberContent), opts)
	end
	local quote = parseQuoteLine(cleaned)
	if quote ~= nil then
		return "<i>" .. renderInlineRich(parseInlineNodes(quote), opts) .. "</i>"
	end
	return renderInlineRich(parseInlineNodes(cleaned), opts)
end

local function renderLinePlain(line: string, hasNewline: boolean): string
	local cleaned = cleanLine(line, hasNewline)
	local _, headingText = parseHeadingLine(cleaned)
	if headingText ~= nil then
		return renderInlinePlain(parseInlineNodes(headingText))
	end
	local bullet = parseBulletLine(cleaned)
	if bullet ~= nil then
		return "•  " .. renderInlinePlain(parseInlineNodes(bullet))
	end
	local numberPrefix, numberContent = parseNumberedLine(cleaned)
	if numberPrefix ~= nil and numberContent ~= nil then
		return numberPrefix .. renderInlinePlain(parseInlineNodes(numberContent))
	end
	local quote = parseQuoteLine(cleaned)
	if quote ~= nil then
		return renderInlinePlain(parseInlineNodes(quote))
	end
	return renderInlinePlain(parseInlineNodes(cleaned))
end

function Markdown.toRichText(md: string, opts: RichTextOptions?): string
	local lines = splitLines(md)
	local out: { string } = {}
	local i = 1
	while i <= #lines do
		if isFenceLine(lines[i]) then
			local body: { string } = {}
			i += 1
			while i <= #lines and not isFenceLine(lines[i]) do
				table.insert(body, lines[i])
				i += 1
			end
			if i <= #lines then
				i += 1 -- skip closing fence
			end
			local codeText = table.concat(body, "\n")
			table.insert(out, codeTagOpen(opts) .. Markdown.escape(codeText) .. "</font>")
		else
			table.insert(out, renderLineRich(lines[i], i < #lines, opts))
			i += 1
		end
	end
	return table.concat(out, "\n")
end

function Markdown.plain(md: string): string
	local lines = splitLines(md)
	local out: { string } = {}
	local i = 1
	while i <= #lines do
		if isFenceLine(lines[i]) then
			local body: { string } = {}
			i += 1
			while i <= #lines and not isFenceLine(lines[i]) do
				table.insert(body, lines[i])
				i += 1
			end
			if i <= #lines then
				i += 1
			end
			table.insert(out, table.concat(body, "\n"))
		else
			table.insert(out, renderLinePlain(lines[i], i < #lines))
			i += 1
		end
	end
	return table.concat(out, "\n")
end

-- ── Block parsing ───────────────────────────────────────────────────────────

function Markdown.blocks(md: string): { Block }
	local lines = splitLines(md)
	local blocks: { Block } = {}
	local function pushBlock(block: Block)
		table.insert(blocks, block)
	end
	local i = 1
	while i <= #lines do
		local raw = lines[i]
		local cleaned = cleanLine(raw, i < #lines)
		local t = trim(cleaned)
		if t == "" then
			i += 1
		elseif isFenceLine(raw) then
			local body: { string } = {}
			i += 1
			while i <= #lines and not isFenceLine(lines[i]) do
				table.insert(body, lines[i])
				i += 1
			end
			if i <= #lines then
				i += 1
			end
			pushBlock({ kind = "code", text = table.concat(body, "\n") })
		else
			local level, headingText = parseHeadingLine(cleaned)
			if level ~= nil and headingText ~= nil then
				pushBlock({ kind = "heading", level = level, text = headingText })
				i += 1
			elseif parseBulletLine(t) ~= nil or parseNumberedLine(t) ~= nil then
				local items: { string } = {}
				while i <= #lines do
					local itemLine = cleanLine(lines[i], i < #lines)
					local itemTrimmed = trim(itemLine)
					if itemTrimmed == "" then
						break
					end
					if parseBulletLine(itemTrimmed) == nil and parseNumberedLine(itemTrimmed) == nil then
						break
					end
					table.insert(items, itemTrimmed)
					i += 1
				end
				pushBlock({
					kind = "list",
					items = items,
					text = table.concat(items, "\n"),
				})
			elseif parseQuoteLine(t) ~= nil then
				local quoteLines: { string } = {}
				while i <= #lines do
					local qLine = cleanLine(lines[i], i < #lines)
					local q = parseQuoteLine(qLine)
					if q == nil then
						break
					end
					table.insert(quoteLines, q)
					i += 1
				end
				pushBlock({ kind = "quote", text = table.concat(quoteLines, "\n") })
			else
				local paraLines: { string } = {}
				while i <= #lines do
					local pLine = cleanLine(lines[i], i < #lines)
					local pTrimmed = trim(pLine)
					if pTrimmed == "" then
						break
					end
					if
						isFenceLine(lines[i])
						or parseHeadingLine(pLine) ~= nil
						or parseBulletLine(pLine) ~= nil
						or parseNumberedLine(pLine) ~= nil
						or parseQuoteLine(pLine) ~= nil
					then
						break
					end
					table.insert(paraLines, pLine)
					i += 1
				end
				pushBlock({ kind = "paragraph", text = table.concat(paraLines, "\n") })
			end
		end
	end
	return blocks
end

return Markdown
