local G = require("../support/golden")
local Canonical = require("../support/canonical")
return function(it)
	it("evaluated canonical result matches lang-core", function()
		G.run("evaluate", G.load("evaluate"), function(c)
			return G.check(c.out, function() return Canonical.evaluateSource(c.src) end)
		end)
	end)
end
