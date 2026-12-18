--!strict
-- Reproducible streaming-quality report for every Brickbloom example answer.
-- Run from the repo root: ~/.rokit/bin/lune run tools/bench/streaming-quality
-- Writes docs/STREAMING.md and prints the same markdown.

local fs = require("@lune/fs")
local Lib = require("./streaming-quality-lib")

local REPORT_PATH = "docs/STREAMING.md"

local function formatFirstVisible(value: number): string
	if value == 0 then
		return "—"
	end
	return tostring(value)
end

local function buildReport(suite: any): string
	local lines: { string } = {}
	local function out(line: string?)
		table.insert(lines, if line == nil then "" else line)
	end

	out("# Streaming quality")
	out()
	out("Run: `~/.rokit/bin/lune run tools/bench/streaming-quality`")
	out()
	out("## Method")
	out()
	out(
		string.format(
			"Every `.oui` answer in `library/examples` (%d files) is streamed into a fresh `Session` with the real `Components.library` (`src/OpenUI/components/init.luau`), `Themes.clean`, and the mock Roblox instances from `tests/mock/roblox.luau`.",
			#suite.examples
		)
	)
	out(
		"Each run splits the answer into fixed-size chunks of 1, 8, or 32 UTF-8 characters, calls `session:append(chunk)` and flushes the deferred frame callback so each chunk produces one render, then calls `session:finish()` for the final non-streaming render."
	)
	out(
		"The harness is deterministic: the session host receives an injected `clock` that advances 0.5 ms per call (below `Session`'s 4 ms slow-render budget, so the delayed-render path never triggers) and an injected `task` table whose `defer`/`delay`/`spawn` callbacks are only queued; matching fake `os.clock`/`task` globals are installed before modules load, `host.defer` is flushed explicitly once per chunk, and no randomness is used."
	)
	out()
	out("Definitions:")
	out()
	out(
		"- **First-visible chunk**: 1-based chunk index whose render first leaves at least one mounted instance under the session parent."
	)
	out(
		"- **Renders**: number of `Session.render` calls during the streamed run (one per chunk that scheduled a frame plus the final `finish()` render)."
	)
	out(
		"- **Churn**: instances destroyed and then recreated at the same logical reconciler key (element `typeName`/`statementId`/`componentId`, explicit `Key`, or child index). Instances are tracked by identity; destroyed-only placeholders (for example the root panel's streaming skeleton) are not churn. Created and destroyed totals are recorded per run alongside this count."
	)
	out(
		"- **Layout shifts**: count of change events where a previously mounted instance's `LayoutOrder` or `Parent` differs from its previous observation after it first appeared (observed after every render)."
	)
	out("- **Final instances**: descendant instances mounted under the session parent after `finish()`.")
	out(
		"- **Matches oneshot**: the final streamed tree equals a fresh one-shot `setResponse(fullAnswer, false)` render, comparing each node's `ClassName`, `Name`, `Text`, and ordered child hierarchy."
	)
	out()

	for _, chunkSize in suite.chunkSizes do
		out(string.format("## %d-character chunks", chunkSize))
		out()
		out(
			"| Example | First-visible chunk | Renders | Churn | Layout shifts | Final instances | Matches oneshot |"
		)
		out("| --- | ---: | ---: | ---: | ---: | ---: | --- |")
		for _, example in suite.examples do
			local row = suite.byChunkSize[chunkSize][example.name]
			local matches = if row.error ~= nil then "error" elseif row.matchesOneshot then "yes" else "no"
			out(
				string.format(
					"| %s | %s | %d | %d | %d | %d | %s |",
					example.name,
					formatFirstVisible(row.firstVisibleChunk),
					row.renders,
					row.churn,
					row.layoutShifts,
					row.finalInstances,
					matches
				)
			)
		end
		out()
	end

	local errors: { string } = {}
	for _, row in suite.rows do
		if row.error ~= nil then
			table.insert(
				errors,
				string.format(
					"- `%s` (%d-character chunks), chunk %s: %s",
					row.name,
					row.chunkSize,
					tostring(row.failedAtChunk),
					tostring(row.error)
				)
			)
		end
	end
	if #errors > 0 then
		out("## Render errors")
		out()
		for _, line in errors do
			out(line)
		end
		out()
	end

	return table.concat(lines, "\n")
end

local suite = Lib.runSuite()
local report = buildReport(suite)
pcall(fs.writeDir, "docs")
fs.writeFile(REPORT_PATH, report)
print(report)
