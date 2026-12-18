--!strict
-- Player locale normalization tests with fake players.
local T = require("../t")
local Locale = require("../../src/OpenUI/transport/locale")

local function player(localeId: any): any
	return { LocaleId = localeId }
end

return function(it)
	it("normalizes LocaleId to lowercase", function()
		T.eq(Locale.forPlayer(player("pt-BR")), "pt-br")
		T.eq(Locale.forPlayer(player("pt-br")), "pt-br")
		T.eq(Locale.forPlayer(player("EN-US")), "en-us")
		T.eq(Locale.forPlayer(player("zh-CN")), "zh-cn")
		T.eq(Locale.forPlayer(player(" es-es ")), "es-es")
		T.eq(Locale.forPlayer(player("ja")), "ja")
	end)

	it("returns nil for missing, empty, or invalid locales", function()
		T.eq(Locale.forPlayer(player(nil)), nil)
		T.eq(Locale.forPlayer({}), nil)
		T.eq(Locale.forPlayer(player("")), nil)
		T.eq(Locale.forPlayer(player("   ")), nil)
		T.eq(Locale.forPlayer(player(42)), nil)
		T.eq(Locale.forPlayer(player("english")), nil)
		T.eq(Locale.forPlayer(player("pt_br")), nil)
		T.eq(Locale.forPlayer(player("pt-br-")), nil)
		T.eq(Locale.forPlayer(player("e")), nil)
		T.eq(Locale.forPlayer(player("abcdefghij-abcdefgh")), nil)
		T.eq(Locale.forPlayer(nil), nil)
	end)

	it("is pcall-guarded when LocaleId access throws", function()
		local throwing = setmetatable({}, {
			__index = function()
				error("boom")
			end,
		})
		T.eq(Locale.forPlayer(throwing), nil)
	end)
end
