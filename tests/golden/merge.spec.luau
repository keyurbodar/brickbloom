local G = require("../support/golden")
return function(it)
	it("mergeStatements matches lang-core", function()
		local M = require("../../src/OpenUI/lang/parser/merge")
		G.run("merge", G.load("merge"), function(c)
			c.src = c.existing
			return G.check(c.out, function()
				return M.mergeStatements(c.existing, c.patch)
			end)
		end)
	end)
end
