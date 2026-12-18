--!strict
-- Unit tests for src/OpenUI/components/markdown.luau.

local Markdown = require("../../src/OpenUI/components/markdown")
local T = require("../t")

-- Minimal RichText validator: every tag is closed, properly nested, known to
-- Roblox, and text contains only our escaped entities (never a raw `<` or `>`).
local function validateRichText(s: string): (boolean, string?)
	local stack: { string } = {}

	local function checkSegment(a: number, b: number): (boolean, string?)
		if a > b then
			return true, nil
		end
		local seg = string.sub(s, a, b)
		if string.find(seg, ">", 1, true) then
			return false, "raw > in text: " .. seg
		end
		local idx = 1
		while true do
			local amp = string.find(seg, "&", idx, true)
			if not amp then
				break
			end
			local rest = string.sub(seg, amp)
			local ok = string.sub(rest, 1, 5) == "&amp;"
				or string.sub(rest, 1, 4) == "&lt;"
				or string.sub(rest, 1, 4) == "&gt;"
				or string.sub(rest, 1, 6) == "&quot;"
				or string.sub(rest, 1, 6) == "&apos;"
			if not ok then
				return false, "raw & in text near " .. string.sub(seg, amp, amp + 8)
			end
			idx = amp + 1
		end
		return true, nil
	end

	local pos = 1
	while true do
		local lt = string.find(s, "<", pos, true)
		if not lt then
			return checkSegment(pos, #s)
		end
		local okSeg, segErr = checkSegment(pos, lt - 1)
		if not okSeg then
			return false, segErr
		end
		local gt = string.find(s, ">", lt + 1, true)
		if not gt then
			return false, "unclosed <"
		end
		local tag = string.sub(s, lt + 1, gt - 1)
		if string.find(tag, "<", 1, true) then
			return false, "nested < in tag"
		end
		if string.sub(tag, 1, 1) == "/" then
			local name = string.sub(tag, 2)
			local top = table.remove(stack)
			if top ~= name then
				return false, "mismatched </" .. name .. "> expected </" .. tostring(top) .. ">"
			end
		else
			local name = string.match(tag, "^([%a]+)")
			if name ~= "b" and name ~= "i" and name ~= "u" and name ~= "s" and name ~= "font" then
				return false, "unexpected tag <" .. tag .. ">"
			end
			if name == "font" then
				local isCode = string.match(tag, '^font face="RobotoMono"$') ~= nil
					or string.match(tag, '^font face="RobotoMono" color="#%x%x%x%x%x%x"$') ~= nil
				local isHeading = string.match(tag, '^font size="%d+"$') ~= nil
				if not isCode and not isHeading then
					return false, "bad font tag <" .. tag .. ">"
				end
			end
			table.insert(stack, name)
		end
		pos = gt + 1
	end
end

local function assertRich(md: string, expected: string, opts: Markdown.RichTextOptions?)
	local actual = Markdown.toRichText(md, opts)
	T.eq(actual, expected)
	local ok, err = validateRichText(actual)
	T.ok(ok, "invalid RichText: " .. tostring(err))
end

return function(it)
	-- ── escape ──────────────────────────────────────────────────────────────

	it("escape: ampersand becomes &amp;", function()
		T.eq(Markdown.escape("a & b"), "a &amp; b")
	end)

	it("escape: angle brackets become entities", function()
		T.eq(Markdown.escape("<tag>"), "&lt;tag&gt;")
	end)

	it("escape: double and single quotes", function()
		T.eq(Markdown.escape("say \"hi\" 'there'"), "say &quot;hi&quot; &apos;there&apos;")
	end)

	it("escape: leaves ordinary text and UTF-8 untouched", function()
		T.eq(Markdown.escape("héllo 😀 123"), "héllo 😀 123")
	end)

	it("escape: escapes ampersands before entity-like text", function()
		T.eq(Markdown.escape("&lt;"), "&amp;lt;")
	end)

	-- ── inline formatting ───────────────────────────────────────────────────

	it("toRichText: **bold**", function()
		assertRich("**bold**", "<b>bold</b>")
	end)

	it("toRichText: __bold__", function()
		assertRich("__bold__", "<b>bold</b>")
	end)

	it("toRichText: *italic*", function()
		assertRich("*italic*", "<i>italic</i>")
	end)

	it("toRichText: _italic_", function()
		assertRich("_italic_", "<i>italic</i>")
	end)

	it("toRichText: ~~strike~~", function()
		assertRich("~~strike~~", "<s>strike</s>")
	end)

	it("toRichText: bold containing italic (**bold *italic***)", function()
		assertRich("**bold *italic***", "<b>bold <i>italic</i></b>")
	end)

	it("toRichText: italic containing bold (*italic **bold***)", function()
		assertRich("*italic **bold***", "<i>italic <b>bold</b></i>")
	end)

	it("toRichText: triple emphasis ***both*** is nested", function()
		assertRich("***both***", "<i><b>both</b></i>")
	end)

	it("toRichText: mixed underscore inside bold is literal", function()
		assertRich("**snake_case_name**", "<b>snake_case_name</b>")
	end)

	it("toRichText: intraword underscores do not italicize", function()
		assertRich("call snake_case_name now", "call snake_case_name now")
	end)

	it("toRichText: bold and italic in one line", function()
		assertRich("a **b** c *d* e", "a <b>b</b> c <i>d</i> e")
	end)

	it("toRichText: adjacent bold spans", function()
		assertRich("**a****b**", "<b>a</b><b>b</b>")
	end)

	it("toRichText: strike containing bold", function()
		assertRich("~~a **b** c~~", "<s>a <b>b</b> c</s>")
	end)

	it("toRichText: inline code uses RobotoMono", function()
		assertRich("`code`", '<font face="RobotoMono">code</font>')
	end)

	it("toRichText: inline code uses codeColor when given", function()
		assertRich(
			"`x = 1`",
			'<font face="RobotoMono" color="#ffcc00">x = 1</font>',
			{ codeColor = "#ffcc00" }
		)
	end)

	it("toRichText: codeColor without leading # gets one added", function()
		assertRich("`x`", '<font face="RobotoMono" color="#abc123">x</font>', { codeColor = "abc123" })
	end)

	it("toRichText: invalid codeColor is ignored", function()
		assertRich("`x`", '<font face="RobotoMono">x</font>', { codeColor = 'red" onmouseover="x' })
	end)

	it("toRichText: inline code escapes markup characters", function()
		assertRich("`<b>a & b</b>`", '<font face="RobotoMono">&lt;b&gt;a &amp; b&lt;/b&gt;</font>')
	end)

	it("toRichText: emphasis inside code is literal", function()
		assertRich("`**not bold**`", '<font face="RobotoMono">**not bold**</font>')
	end)

	it("toRichText: double-backtick code span", function()
		assertRich("``a `tick` b``", '<font face="RobotoMono">a `tick` b</font>')
	end)

	it("toRichText: [label](url) renders underlined label and drops url", function()
		assertRich("[Brickbloom](https://example.com/a?b=1&c=2)", "<u>Brickbloom</u>")
	end)

	it("toRichText: link label keeps inline formatting", function()
		assertRich("[**bold** link](https://example.com)", "<u><b>bold</b> link</u>")
	end)

	it("toRichText: escaped markdown markers stay literal", function()
		assertRich("\\*not italic\\* and \\`not code\\`", "*not italic* and `not code`")
	end)

	it("toRichText: user-supplied RichText tags are escaped", function()
		assertRich("**<b>hi</b>**", "<b>&lt;b&gt;hi&lt;/b&gt;</b>")
	end)

	-- ── headings ────────────────────────────────────────────────────────────

	it("toRichText: heading without headingSizes is bold", function()
		assertRich("# Heading", "<b>Heading</b>")
	end)

	it("toRichText: level 1 heading uses headingSizes[1]", function()
		assertRich("# Heading", '<font size="28"><b>Heading</b></font>', { headingSizes = { 28, 22, 18 } })
	end)

	it("toRichText: level 2 and 3 headings use their sizes", function()
		assertRich(
			"## Two\n### Three",
			'<font size="22"><b>Two</b></font>\n<font size="18"><b>Three</b></font>',
			{ headingSizes = { 28, 22, 18 } }
		)
	end)

	it("toRichText: missing size for a level falls back to plain bold", function()
		assertRich(
			"# One\n## Two",
			'<b>One</b>\n<font size="20"><b>Two</b></font>',
			{ headingSizes = { [2] = 20 } }
		)
	end)

	it("toRichText: level 4 heading is not treated as heading", function()
		assertRich("#### Four", "#### Four")
	end)

	it("toRichText: heading parses inline markdown", function()
		assertRich(
			"## Build **fast** with `V.h`",
			'<font size="22"><b>Build <b>fast</b> with <font face="RobotoMono">V.h</font></b></font>',
			{
				headingSizes = { 28, 22, 18 },
			}
		)
	end)

	-- ── lists, quotes, line breaks ──────────────────────────────────────────

	it("toRichText: dash bullet gets bullet prefix", function()
		assertRich("- item", "•  item")
	end)

	it("toRichText: star bullet gets bullet prefix and keeps emphasis inside", function()
		assertRich("* **bold** item", "•  <b>bold</b> item")
	end)

	it("toRichText: numbered list marker is kept", function()
		assertRich("1. first\n2. second", "1. first\n2. second")
	end)

	it("toRichText: blockquote renders italic without marker", function()
		assertRich("> quoted **text**", "<i>quoted <b>text</b></i>")
	end)

	it("toRichText: blockquote without space after > is recognized", function()
		assertRich(">quoted", "<i>quoted</i>")
	end)

	it("toRichText: hard line break with trailing spaces", function()
		assertRich("line1  \nline2", "line1\nline2")
	end)

	it("toRichText: hard line break with trailing backslash", function()
		assertRich("line1\\\nline2", "line1\nline2")
	end)

	it("toRichText: plain newlines and CRLF are preserved", function()
		assertRich("a\r\nb\nc", "a\nb\nc")
	end)

	it("toRichText: empty input is empty", function()
		assertRich("", "")
	end)

	-- ── fenced code ─────────────────────────────────────────────────────────

	it("toRichText: fenced code block renders as escaped mono", function()
		assertRich(
			"```lua\nlocal s = '<b>'\n```",
			'<font face="RobotoMono">local s = &apos;&lt;b&gt;&apos;</font>'
		)
	end)

	it("toRichText: fenced code ignores markdown syntax inside", function()
		assertRich(
			"```\n**not bold** _not italic_\n```",
			'<font face="RobotoMono">**not bold** _not italic_</font>'
		)
	end)

	it("toRichText: fenced code applies codeColor", function()
		assertRich(
			"```\nx\n```",
			'<font face="RobotoMono" color="#00ff88">x</font>',
			{ codeColor = "#00ff88" }
		)
	end)

	it("toRichText: unclosed fence renders remaining lines as code", function()
		assertRich("```\na < b", '<font face="RobotoMono">a &lt; b</font>')
	end)

	it("toRichText: text around fenced code preserves line breaks", function()
		assertRich("before\n```\ncode\n```\nafter", 'before\n<font face="RobotoMono">code</font>\nafter')
	end)

	-- ── unbalanced / streaming markers ──────────────────────────────────────

	it("toRichText: unclosed ** stays literal plain text", function()
		assertRich("**bol", "**bol")
	end)

	it("toRichText: unclosed * stays literal plain text", function()
		assertRich("word *ital", "word *ital")
	end)

	it("toRichText: unclosed ~~ stays literal plain text", function()
		assertRich("~~strike", "~~strike")
	end)

	it("toRichText: unclosed backtick stays literal plain text", function()
		assertRich("`code", "`code")
	end)

	it("toRichText: unclosed link stays literal plain text", function()
		assertRich("[label](https://exa", "[label](https://exa")
	end)

	it("toRichText: bracket label without url stays literal", function()
		assertRich("[label]", "[label]")
	end)

	it("toRichText: closing marker alone stays literal", function()
		assertRich("bol**", "bol**")
	end)

	it("toRichText: hash without space is not a heading", function()
		assertRich("#hashtag", "#hashtag")
	end)

	it("toRichText: unclosed mixed nested markers stay literal", function()
		assertRich("**bold *ital", "**bold *ital")
	end)

	-- ── UTF-8 ───────────────────────────────────────────────────────────────

	it("toRichText: emoji and accents pass through intact", function()
		assertRich("😀 **é**", "😀 <b>é</b>")
	end)

	it("toRichText: UTF-8 inside code and headings", function()
		assertRich("`🔥 déjà vu`", '<font face="RobotoMono">🔥 déjà vu</font>')
	end)

	it("toRichText: emoji inside emphasis markers", function()
		assertRich("*🥳* ~~héllo~~", "<i>🥳</i> <s>héllo</s>")
	end)

	-- ── plain ───────────────────────────────────────────────────────────────

	it("plain: strips emphasis and strike markers", function()
		T.eq(Markdown.plain("**bold** and *italic* and ~~gone~~"), "bold and italic and gone")
	end)

	it("plain: strips inline code backticks", function()
		T.eq(Markdown.plain("use `Build()` now"), "use Build() now")
	end)

	it("plain: link becomes its label", function()
		T.eq(Markdown.plain("see [the docs](https://example.com)"), "see the docs")
	end)

	it("plain: headings, lists and quotes lose markup markers", function()
		T.eq(Markdown.plain("# Heading\n- item\n1. first\n> quote"), "Heading\n•  item\n1. first\nquote")
	end)

	it("plain: fenced code block content is raw text", function()
		T.eq(Markdown.plain("```lua\nlocal x = '<b>'\n```"), "local x = '<b>'")
	end)

	it("plain: keeps unmatched markers literal", function()
		T.eq(Markdown.plain("**bol and `x"), "**bol and `x")
	end)

	it("plain: leaves raw ampersand and angle brackets alone", function()
		T.eq(Markdown.plain("a < b & c > d"), "a < b & c > d")
	end)

	it("plain: preserves emoji and accents", function()
		T.eq(Markdown.plain("😀 **é**"), "😀 é")
	end)

	-- ── blocks ──────────────────────────────────────────────────────────────

	it("blocks: single paragraph", function()
		T.eq(Markdown.blocks("Hello world"), {
			{ kind = "paragraph", text = "Hello world" },
		})
	end)

	it("blocks: multiline paragraph joins lines with newline", function()
		T.eq(Markdown.blocks("line one\nline two"), {
			{ kind = "paragraph", text = "line one\nline two" },
		})
	end)

	it("blocks: heading carries level and raw inline text", function()
		T.eq(Markdown.blocks("## **Bold** title"), {
			{ kind = "heading", level = 2, text = "**Bold** title" },
		})
	end)

	it("blocks: level 3 heading", function()
		T.eq(Markdown.blocks("### Three"), {
			{ kind = "heading", level = 3, text = "Three" },
		})
	end)

	it("blocks: level 4 heading falls through as paragraph", function()
		T.eq(Markdown.blocks("#### Four"), {
			{ kind = "paragraph", text = "#### Four" },
		})
	end)

	it("blocks: bullet lines group into a list with raw markers in items", function()
		T.eq(Markdown.blocks("- one\n* two"), {
			{
				kind = "list",
				items = { "- one", "* two" },
				text = "- one\n* two",
			},
		})
	end)

	it("blocks: numbered lines group into a list", function()
		T.eq(Markdown.blocks("1. first\n2. second"), {
			{
				kind = "list",
				items = { "1. first", "2. second" },
				text = "1. first\n2. second",
			},
		})
	end)

	it("blocks: mixed bullet and numbered lines form one list", function()
		T.eq(Markdown.blocks("- bullet\n1. number"), {
			{
				kind = "list",
				items = { "- bullet", "1. number" },
				text = "- bullet\n1. number",
			},
		})
	end)

	it("blocks: consecutive quote lines group into one quote block", function()
		T.eq(Markdown.blocks("> line one\n> line two"), {
			{ kind = "quote", text = "line one\nline two" },
		})
	end)

	it("blocks: quote without space after >", function()
		T.eq(Markdown.blocks(">quoted"), {
			{ kind = "quote", text = "quoted" },
		})
	end)

	it("blocks: fenced code keeps raw text without fences", function()
		T.eq(Markdown.blocks("```lua\nlocal x = '*not italic*'\n```"), {
			{ kind = "code", text = "local x = '*not italic*'" },
		})
	end)

	it("blocks: fenced code preserves blank lines inside", function()
		T.eq(Markdown.blocks("```\na\n\nb\n```"), {
			{ kind = "code", text = "a\n\nb" },
		})
	end)

	it("blocks: unterminated fence becomes code to end of input", function()
		T.eq(Markdown.blocks("```\nstill code\nmore"), {
			{ kind = "code", text = "still code\nmore" },
		})
	end)

	it("blocks: blank lines separate and are skipped", function()
		T.eq(Markdown.blocks("one\n\ntwo\n\n\n"), {
			{ kind = "paragraph", text = "one" },
			{ kind = "paragraph", text = "two" },
		})
	end)

	it("blocks: paragraph stops before a list", function()
		T.eq(Markdown.blocks("intro text\n- item"), {
			{ kind = "paragraph", text = "intro text" },
			{ kind = "list", items = { "- item" }, text = "- item" },
		})
	end)

	it("blocks: full mixed document in order", function()
		local md = "Intro.\n\n# Head\n\n- a\n- b\n\n> q\n\n```\ncode\n```\n\nOutro."
		T.eq(Markdown.blocks(md), {
			{ kind = "paragraph", text = "Intro." },
			{ kind = "heading", level = 1, text = "Head" },
			{ kind = "list", items = { "- a", "- b" }, text = "- a\n- b" },
			{ kind = "quote", text = "q" },
			{ kind = "code", text = "code" },
			{ kind = "paragraph", text = "Outro." },
		})
	end)

	it("blocks: CRLF line endings are normalized", function()
		T.eq(Markdown.blocks("a\r\nb\r\n\r\n# H"), {
			{ kind = "paragraph", text = "a\nb" },
			{ kind = "heading", level = 1, text = "H" },
		})
	end)

	it("blocks: empty input has no blocks", function()
		T.eq(Markdown.blocks(""), {})
		T.eq(Markdown.blocks("\n\n   \n"), {})
	end)

	-- ── streaming prefix invariant ───────────────────────────────────────────

	it("toRichText: every prefix of a 200+ char sample is valid RichText", function()
		local sample = table.concat({
			"# **Brickbloom** update\n",
			"Here is a `Build()` call with [docs](https://example.com/a?b=1&c=2) and *emphasis*.\n",
			"- Keep **bold** text\n",
			"- Keep _italic_ text\n",
			"1. Ship `**code**` safely\n",
			"> Quote with ~~strike~~ and 😀 émoji\n\n",
			"```lua\n",
			'local s = "<b>not a tag</b>"\n',
			"```\n",
		}, "")
		T.ok(#sample >= 200, "sample should be at least 200 bytes long, got " .. #sample)
		for i = 1, #sample do
			local prefix = string.sub(sample, 1, i)
			local out = Markdown.toRichText(prefix)
			local ok, err = validateRichText(out)
			if not ok then
				error(
					string.format(
						"prefix %d produced invalid RichText: %s\ninput:  %s\noutput: %s",
						i,
						tostring(err),
						string.format("%q", prefix),
						string.format("%q", out)
					),
					2
				)
			end
		end
	end)

	it("toRichText: prefixes with size and color options stay valid", function()
		local sample =
			"**bold *italic* `code`** [link](http://x) 😀\n# Head\n- item\n> quote\n```\na < b\n```"
		local opts: Markdown.RichTextOptions = { codeColor = "#ffcc00", headingSizes = { 30, 24, 20 } }
		for i = 1, #sample do
			local out = Markdown.toRichText(string.sub(sample, 1, i), opts)
			local ok, err = validateRichText(out)
			T.ok(ok, "prefix " .. i .. " invalid: " .. tostring(err))
		end
	end)
end
