--!strict
-- Streaming-quality regression gate for every Brickbloom example answer.
-- Asserts, for 1/8/32-character chunks, that the final streamed tree matches a one-shot
-- render and that no instance is destroyed-then-recreated at the same reconciler key.

local T = require("../t")
local Engine = require("../support/engine")
-- Cache the real task shim before the benchmark harness installs its temporary deterministic
-- globals; otherwise a fresh process would keep its fake task for later specs.
require("../../src/OpenUI/lang/task")
local Lib = require("../../tools/bench/streaming-quality-lib")

local examples = Lib.readExamples()
local suiteCache: any = nil

local function suite(): any
	if suiteCache == nil then
		-- The 1-character stream is the expensive full-fidelity run: keep it in Lune, but
		-- use the two coarser chunk sizes in the 5-minute engine task.
		suiteCache = Lib.runSuite({
			examples = examples,
			chunkSizes = if Engine.isEngine() then { 8, 32 } else nil,
		})
	end
	return suiteCache
end

local function formatChurn(event: any): string
	return string.format(
		"key %s (render %d): instance #%d %s %q was destroyed at render %d, recreated as instance #%d %s %q",
		event.key,
		event.render,
		event.oldSerial,
		event.oldClass,
		event.oldName,
		event.oldDestroyedRender,
		event.newSerial,
		event.newClass,
		event.newName
	)
end

return function(it)
	for _, example in examples do
		it("streaming quality: " .. example.name, function()
			local result = suite()
			local failures: { string } = {}
			for _, chunkSize in result.chunkSizes do
				local row = result.byChunkSize[chunkSize][example.name]
				if row == nil then
					table.insert(failures, string.format("%d-char chunks: no measurement row", chunkSize))
					continue
				end
				local problems: { string } = {}
				if row.error ~= nil then
					table.insert(
						problems,
						string.format(
							"stream render error at chunk %s: %s",
							tostring(row.failedAtChunk),
							tostring(row.error)
						)
					)
				end
				if not row.matchesOneshot then
					table.insert(
						problems,
						"matches-oneshot is false: " .. tostring(row.diff or "tree differs")
					)
				end
				if row.churn ~= 0 then
					local details: { string } = {}
					for _, event in row.churnDetails do
						table.insert(details, "  " .. formatChurn(event))
					end
					table.insert(
						problems,
						string.format("churn is %d (expected 0):\n%s", row.churn, table.concat(details, "\n"))
					)
				end
				if #problems > 0 then
					table.insert(
						failures,
						string.format("%d-char chunks:\n  %s", chunkSize, table.concat(problems, "\n  "))
					)
				end
			end
			if #failures > 0 then
				error(
					string.format(
						"example %s failed streaming quality checks:\n%s",
						example.name,
						table.concat(failures, "\n")
					),
					0
				)
			end
			T.ok(true)
		end)
	end
end
