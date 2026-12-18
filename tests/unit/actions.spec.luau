--!strict
-- Server-side game action validation tests.
local T = require("../t")
local Json = require("../../src/OpenUI/lang/json")
local Actions = require("../../src/OpenUI/transport/actions")

local function declarations(): any
	return Json.decode([[
		{
			"actions": {
				"Buy": {
					"params": { "itemId": "string", "quantity?": "number" },
					"description": "Buy an item"
				},
				"Sell": {
					"params": { "itemId": "string" },
					"description": "Sell an item"
				},
				"Flag": {
					"params": { "enabled": "boolean" }
				}
			}
		}
	]])
end

return function(it)
	it("validates required and optional params and drops extra keys", function()
		local actions = Actions.new(declarations())

		local ok, clean = actions:validate("Buy", { itemId = "iron_shortsword" })
		T.eq(ok, true)
		T.eq(clean, { itemId = "iron_shortsword" })

		local ok2, clean2 = actions:validate("Buy", {
			itemId = "iron_shortsword",
			quantity = 2,
			admin = true,
			extra = "ignored",
		})
		T.eq(ok2, true)
		T.eq(clean2, { itemId = "iron_shortsword", quantity = 2 })

		local ok3, clean3 = actions:validate("Flag", { enabled = false, extra = 1 })
		T.eq(ok3, true)
		T.eq(clean3, { enabled = false })
	end)

	it("rejects unknown actions", function()
		local actions = Actions.new(declarations())
		local ok, code = actions:validate("GiveCoins", { amount = 1000000 })
		T.eq(ok, false)
		T.eq(code, "unknown_action")

		local ok2, code2 = actions:validate(nil, {})
		T.eq(ok2, false)
		T.eq(code2, "unknown_action")
	end)

	it("rejects missing required params and non-table params", function()
		local actions = Actions.new(declarations())
		local ok, code = actions:validate("Buy", { quantity = 1 })
		T.eq(ok, false)
		T.eq(code, "bad_params")

		local ok2, code2 = actions:validate("Buy", {})
		T.eq(ok2, false)
		T.eq(code2, "bad_params")

		local ok3, code3 = actions:validate("Buy", "iron_shortsword")
		T.eq(ok3, false)
		T.eq(code3, "bad_params")

		local ok4, code4 = actions:validate("Flag", 42)
		T.eq(ok4, false)
		T.eq(code4, "bad_params")
	end)

	it("rejects wrong param types", function()
		local actions = Actions.new(declarations())
		local cases: { any } = {
			{ action = "Buy", params = { itemId = 5 } },
			{ action = "Buy", params = { itemId = true } },
			{ action = "Buy", params = { itemId = "iron_shortsword", quantity = "2" } },
			{ action = "Buy", params = { itemId = "iron_shortsword", quantity = true } },
			{ action = "Flag", params = { enabled = "true" } },
			{ action = "Flag", params = { enabled = 1 } },
		}
		for _, case in ipairs(cases) do
			local ok, code = actions:validate(case.action, case.params)
			T.eq(ok, false, case.action)
			T.eq(code, "bad_params", case.action)
		end
	end)

	it("rejects non-finite and huge numbers", function()
		local actions = Actions.new(declarations())
		local values: { number } = {
			1000000001,
			-1000000001,
			math.huge,
			-math.huge,
			0 / 0,
		}
		for _, value in ipairs(values) do
			local ok, code = actions:validate("Buy", { itemId = "x", quantity = value })
			T.eq(ok, false, "quantity " .. tostring(value))
			T.eq(code, "bad_params", "quantity " .. tostring(value))
		end

		local okLow, cleanLow = actions:validate("Buy", { itemId = "x", quantity = -1e9 })
		T.eq(okLow, true)
		T.eq(cleanLow, { itemId = "x", quantity = -1e9 })

		local okHigh, cleanHigh = actions:validate("Buy", { itemId = "x", quantity = 1e9 })
		T.eq(okHigh, true)
		T.eq(cleanHigh, { itemId = "x", quantity = 1e9 })

		local okZero, cleanZero = actions:validate("Buy", { itemId = "x", quantity = 0 })
		T.eq(okZero, true)
		T.eq(cleanZero, { itemId = "x", quantity = 0 })
	end)

	it("rejects strings longer than 200 characters", function()
		local actions = Actions.new(declarations())
		local okLong, codeLong = actions:validate("Buy", { itemId = string.rep("a", 201) })
		T.eq(okLong, false)
		T.eq(codeLong, "bad_params")

		local okEdge, cleanEdge = actions:validate("Buy", { itemId = string.rep("a", 200) })
		T.eq(okEdge, true)
		T.eq(cleanEdge, { itemId = string.rep("a", 200) })

		local okOpt, codeOpt = actions:validate("Buy", {
			itemId = "x",
			quantity = "a",
		})
		T.eq(okOpt, false)
		T.eq(codeOpt, "bad_params")
	end)

	it("lists action signatures with optional markers and descriptions", function()
		local actions = Actions.new(declarations())
		T.eq(
			actions:prompt(),
			"Buy(itemId: string, quantity?: number) — Buy an item\n"
				.. "Sell(itemId: string) — Sell an item\n"
				.. "Flag(enabled: boolean)"
		)
	end)
end
