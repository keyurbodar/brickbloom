local G = require("../support/golden")
return function(it)
	it("parseExpression matches lang-core", function()
		local E = require("../../src/OpenUI/lang/parser/expressions")
		G.run("expressions", G.load("expressions"), function(c)
			return G.check(c.out, function() return E.parseExpression(c.tokens) end)
		end)
	end)
end
