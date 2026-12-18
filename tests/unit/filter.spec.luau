--!strict
-- Unit tests for transport/filter.luau: literal-only filtering, streaming
-- statement boundaries, and Roblox TextService fallback behavior.
local fs = (require :: any)("@lune/fs")
local T = require("../t")
local Lexer = require("../../src/OpenUI/lang/parser/lexer")
local Filter = require("../../src/OpenUI/transport/filter")

local function fakeFilter(values: { string }): { string }
	local out: { string } = {}
	for i, value in ipairs(values) do
		local replaced = string.gsub(value, "badword", "#######")
		out[i] = string.upper(replaced)
	end
	return out
end

local function tokenTypes(source: string): { number }
	local out: { number } = {}
	local tokens = Lexer.tokenize(source)
	for i, tok in ipairs(tokens) do
		out[i] = tok.t
	end
	return out
end

local function stringValues(source: string): { string }
	local out: { string } = {}
	local tokens = Lexer.tokenize(source)
	for _, tok in ipairs(tokens) do
		if tok.t == 14 then
			table.insert(out, tok.v)
		end
	end
	return out
end

return function(it)
	it("filters string literals and leaves syntax byte-identical", function()
		local src = 'root = Stack([Text("badword"), Metric("badword count", 42)])\n'
		local calls = 0
		local batch = function(values: { string }): { string }
			calls += 1
			return fakeFilter(values)
		end
		local out = Filter.program(src, batch)
		T.eq(out, 'root = Stack([Text("#######"), Metric("####### COUNT", 42)])\n')
		T.eq(calls, 1, "filterBatch called once per program call")
		T.eq(tokenTypes(out), tokenTypes(src))

		-- Identifiers containing the blocked word are outside literals and unchanged.
		local identSrc = 'badword = Text("badword")\nroot = badword\n'
		local identOut = Filter.program(identSrc, fakeFilter)
		T.eq(identOut, 'badword = Text("#######")\nroot = badword\n')
		T.eq(tokenTypes(identOut), tokenTypes(identSrc))
	end)

	it("leaves tool names, keys, state names and field names verbatim, and filters OpenUrl", function()
		local src = table.concat({
			'$badword = "badword"',
			'tickets = Query("listTickets", { status: "badword", "badword key": "badword" }, { rows: ["badword"] })',
			'newTicket = Mutation("createTicket", { title: "badword" })',
			'go = Button("badword", @OpenUrl("https://example.com/badword"))',
			'field = o."badword"',
			'lookup = o["badword"]',
			'filtered = @Filter(rows, "badword", "contains", "badword")',
			'sorted = @Sort(rows, "badword", "desc")',
			'each = @Each(rows, "badword", Text("badword"))',
			"",
		}, "\n")
		local out = Filter.program(src, fakeFilter)
		local expected = table.concat({
			'$badword = "#######"',
			'tickets = Query("listTickets", { status: "#######", "badword key": "#######" }, { rows: ["#######"] })',
			'newTicket = Mutation("createTicket", { title: "#######" })',
			'go = Button("#######", @OpenUrl("HTTPS://EXAMPLE.COM/#######"))',
			'field = o."badword"',
			'lookup = o["badword"]',
			'filtered = @Filter(rows, "badword", "contains", "#######")',
			'sorted = @Sort(rows, "badword", "desc")',
			'each = @Each(rows, "badword", Text("#######"))',
			"",
		}, "\n")
		T.eq(out, expected)
		T.eq(tokenTypes(out), tokenTypes(src))
	end)

	it("an OpenUrl address cannot smuggle unfiltered text into a Text", function()
		-- The action table is readable, so an exempt URL could be shown with a.steps[0].url.
		local src = 'a = @OpenUrl("badword")\nroot = Panel("P", [Text(a.steps[0].url)])\n'
		local out = Filter.program(src, fakeFilter)
		T.eq(string.find(out, "badword", 1, true), nil)
	end)

	it("round-trips quotes, backslashes, newlines and emoji through valid literals", function()
		local src = [=[root = Text("q\"d\\b\tt\u0041")
emoji = Text("hi 😀 badword")
single = Text('it\'s \\ badword\nnext')
]=]
		local out = Filter.program(src, fakeFilter)
		T.eq(tokenTypes(out), tokenTypes(src))

		local before = stringValues(src)
		local after = stringValues(out)
		T.eq(#after, #before)
		-- Double-quoted escapes, emoji, and single-quoted escapes all decode and re-encode.
		T.eq(after[1], string.upper(before[1]))
		T.eq(after[2], "HI 😀 #######")
		T.eq(after[3], "IT'S \\ #######\nNEXT")

		-- The re-encoded literals are double-quoted and parse back through the lexer.
		local tokens = Lexer.tokenize(out)
		for _, tok in ipairs(tokens) do
			if tok.t == 14 then
				T.ok(type(tok.v) == "string")
			end
		end
	end)

	it("streams completed statements correctly and holds back the incomplete tail", function()
		local streamer = Filter.stream(fakeFilter)
		T.eq(streamer:push('root = Text("bad'), "")
		T.eq(streamer:push('word")\nnext = Text("badword")\n'), 'root = Text("#######")\n')
		T.eq(streamer:finish(), 'next = Text("#######")\n')
		T.eq(streamer:finish(), "")

		-- Newlines inside a multi-line string or brackets do not split a statement.
		local multi = Filter.stream(fakeFilter)
		T.eq(multi:push('a = Text("line one\nline two")\n'), "")
		T.eq(multi:push("b = Stack([\n"), 'a = Text("LINE ONE\\nLINE TWO")\n')
		T.eq(multi:push('Text("badword")\n])\n'), "")
		T.eq(multi:finish(), 'b = Stack([\nText("#######")\n])\n')
	end)

	it("stream result equals program result for 1..7-byte chunkings of sample programs", function()
		local fixtures = {
			"tests/fixtures/1.0/grammar/005-lex-escapes/input.oui",
			"tests/fixtures/1.0/grammar/004-comment-strip/input.oui",
			"tests/fixtures/1.0/entry/006-ternary-root-multiline/input.oui",
			"tests/fixtures/1.0/grammar/003-fence-multiple-joined/input.oui",
			"tests/fixtures/1.0/actions/006-query-rerun-on-state/input.oui",
		}
		for _, path in ipairs(fixtures) do
			local text = fs.readFile(path)
			local expected = Filter.program(text, fakeFilter)
			for chunkSize = 1, 7 do
				local streamer = Filter.stream(fakeFilter)
				local pieces: { string } = {}
				local start = 1
				while start <= #text do
					local chunk = string.sub(text, start, start + chunkSize - 1)
					local piece = streamer:push(chunk)
					if piece ~= "" then
						table.insert(pieces, piece)
					end
					start += chunkSize
				end
				local tail = streamer:finish()
				if tail ~= "" then
					table.insert(pieces, tail)
				end
				T.eq(table.concat(pieces), expected, path .. " chunk size " .. tostring(chunkSize))
			end
		end
	end)

	it("Filter.roblox joins, filters and splits through the injected TextService", function()
		local service: any = { seenText = nil, seenUserId = nil }
		function service:FilterStringAsync(text: string, userId: number): any
			self.seenText = text
			self.seenUserId = userId
			return {
				GetNonChatStringForBroadcastAsync = function(): string
					return string.upper(text)
				end,
			}
		end
		local batch = Filter.roblox({ UserId = 42 }, service, "broadcast")
		T.eq(batch({ "hello", "badword" }), { "HELLO", "BADWORD" })
		T.eq(service.seenUserId, 42)
		T.ok(string.find(service.seenText, "hello", 1, true) ~= nil, "values are joined")
	end)

	it("Filter.roblox falls back to placeholders when TextService errors or splits mismatch", function()
		local failing: any = {
			FilterStringAsync = function()
				error("simulated filter failure")
			end,
		}
		local fallback = Filter.roblox({ UserId = 7 }, failing)
		T.eq(fallback({ "secret", "text" }), { "###", "###" })

		local broadcastFailing: any = {
			FilterStringAsync = function()
				return {
					GetNonChatStringForBroadcastAsync = function()
						error("simulated broadcast failure")
					end,
				}
			end,
		}
		T.eq(Filter.roblox({ UserId = 7 }, broadcastFailing, "broadcast")({ "secret" }), { "###" })

		local mismatch: any = {
			FilterStringAsync = function()
				return {
					GetNonChatStringForBroadcastAsync = function(): string
						return "no separator in result"
					end,
				}
			end,
		}
		-- A lost separator retries value by value; values that still fail become placeholders.
		local perValue: any = {
			FilterStringAsync = function(_self: any, text: string)
				return {
					GetNonChatStringForUserAsync = function(_: any, userId: number): string
						assert(userId == 7, "filters for the viewing player")
						if string.find(text, "\31", 1, true) then
							return "no separator in result"
						end
						if text == "b" then
							error("simulated failure for one value")
						end
						return string.upper(text)
					end,
				}
			end,
		}
		T.eq(Filter.roblox({ UserId = 7 }, perValue)({ "a", "b" }), { "A", "###" })
		T.eq(Filter.roblox({ UserId = 7 }, mismatch)({ "a" }), { "###" })
		T.eq(Filter.roblox({ UserId = 7 }, failing)({}), {})
	end)
end
