local G = require("../support/golden")
local Fixture = require("../support/fixture-library")
return function(it)
	it("streaming parse matches lang-core after each recorded chunk and at the end", function()
		local P = require("../../src/OpenUI/lang/parser/parser")
		G.run("streaming", G.load("streaming"), function(c)
			local p = P.createStreamingParser(Fixture.schema, Fixture.root)
			local r = 1
			for i, chunk in c.chunks do
				p.push(chunk, i == #c.chunks)
				local want = c.results[r]
				if want and want.after == i - 1 then
					local diff = G.check({ ok = want.out }, function()
						return p.getResult()
					end)
					if diff then
						return "after chunk " .. (i - 1) .. ": " .. diff
					end
					r += 1
				end
			end
			return G.check(c.final, function()
				return p.getResult(true)
			end)
		end)
	end)
end
