--!strict
local T = require("../t")
local FakeTask = require("../support/fake-task")
local QueryManager = require("../../src/OpenUI/lang/runtime/queryManager")

-- The TS tests use vitest fake timers and a 5-second interval. Here the same intervals are
-- driven by an injected fake scheduler, so the suite never depends on wall-clock time.
local INTERVAL = 0.1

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

local function newManager(toolProvider: any): (any, any)
	local scheduler = FakeTask.new()
	local qm = QueryManager.createQueryManager(toolProvider, { task = scheduler })
	return qm, scheduler
end

return function(it)
	it("fires the refresh timer periodically on a steady mount", function()
		local callCount = 0
		local qm, scheduler = newManager({
			callTool = function()
				callCount += 1
				return { ok = true }
			end,
		})

		qm.evaluateQueries({ node("q1", INTERVAL) })
		T.eq(callCount, 1, "initial fetch")

		scheduler:advance(INTERVAL)
		T.eq(callCount, 2, "first refresh tick")

		scheduler:advance(INTERVAL)
		T.eq(callCount, 3, "second refresh tick")

		qm.dispose()
	end)

	it("re-creates the refresh timer after dispose() + re-evaluate (StrictMode re-attach)", function()
		local callCount = 0
		local qm, scheduler = newManager({
			callTool = function()
				callCount += 1
				return { ok = true }
			end,
		})

		-- Mount 1
		qm.evaluateQueries({ node("q1", INTERVAL) })
		T.eq(callCount, 1, "mount fetch")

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
		scheduler:advance(INTERVAL)
		T.eq(callCount, before + 1, "refresh timer after re-attach")

		qm.dispose()
	end)

	it("clears the timer when the interval is removed", function()
		local callCount = 0
		local qm, scheduler = newManager({
			callTool = function()
				callCount += 1
				return { ok = true }
			end,
		})

		qm.evaluateQueries({ node("q1", INTERVAL) })
		T.eq(callCount, 1, "mount fetch")

		-- Drop the refresh interval
		qm.evaluateQueries({ node("q1", 0) })
		local before = callCount
		scheduler:advance(INTERVAL * 6)
		T.eq(callCount, before, "no refresh calls after the interval is removed")

		qm.dispose()
	end)
end
