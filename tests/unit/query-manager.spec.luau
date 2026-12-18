--!strict
local T = require("../t")
local Task = require("../../src/OpenUI/lang/task")
local QueryManager = require("../../src/OpenUI/lang/runtime/queryManager")

-- The TS tests use vitest fake timers and a 5-second interval. Here the same intervals are
-- real time, scaled down so the suite stays fast (0.1s stands in for 5s).
local INTERVAL = 0.1
local WAIT_TIMEOUT = 2

local function node(statementId: string, refreshInterval: number?): any
	return {
		statementId = statementId,
		toolName = "get_data",
		args = {},
		defaults = {},
		deps = nil,
		refreshInterval = refreshInterval or 0,
		complete = true,
	}
end

local function waitFor(predicate: () -> boolean, label: string)
	local start = os.clock()
	while not predicate() and os.clock() - start < WAIT_TIMEOUT do
		Task.wait(0.01)
	end
	T.ok(predicate(), label)
end

return function(it)
	it("fires the refresh timer periodically on a steady mount", function()
		local callCount = 0
		local qm = QueryManager.createQueryManager({
			callTool = function()
				callCount += 1
				return { ok = true }
			end,
		})

		qm.evaluateQueries({ node("q1", INTERVAL) })
		waitFor(function()
			return callCount >= 1
		end, "initial fetch")
		local afterMount = callCount

		waitFor(function()
			return callCount > afterMount
		end, "first refresh tick")

		local afterFirstTick = callCount
		waitFor(function()
			return callCount > afterFirstTick
		end, "second refresh tick")

		qm.dispose()
	end)

	it("re-creates the refresh timer after dispose() + re-evaluate (StrictMode re-attach)", function()
		local callCount = 0
		local qm = QueryManager.createQueryManager({
			callTool = function()
				callCount += 1
				return { ok = true }
			end,
		})

		-- Mount 1
		qm.evaluateQueries({ node("q1", INTERVAL) })
		waitFor(function()
			return callCount >= 1
		end, "mount fetch")

		-- StrictMode cleanup
		qm.dispose()

		-- StrictMode re-attach
		qm.activate()
		qm.evaluateQueries({ node("q1", INTERVAL) })
		local before = callCount

		-- Advance one interval. Before the fix this was a no-op because the
		-- guard `newInterval !== q.refreshInterval` stayed false after dispose
		-- (which cleared the timer but left refreshInterval at 5), so no new
		-- timer was ever set up. After the fix, the timer ticks again.
		waitFor(function()
			return callCount > before
		end, "refresh timer after re-attach")

		qm.dispose()
	end)

	it("clears the timer when the interval is removed", function()
		local callCount = 0
		local qm = QueryManager.createQueryManager({
			callTool = function()
				callCount += 1
				return { ok = true }
			end,
		})

		qm.evaluateQueries({ node("q1", INTERVAL) })
		waitFor(function()
			return callCount >= 1
		end, "mount fetch")

		-- Drop the refresh interval
		qm.evaluateQueries({ node("q1", 0) })
		local before = callCount
		Task.wait(INTERVAL * 6)
		T.eq(callCount, before, "no refresh calls after the interval is removed")

		qm.dispose()
	end)
end
