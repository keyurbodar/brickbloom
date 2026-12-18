local G = require("../support/golden")
return function(it)
	it("tokenize matches lang-core", function()
		local Lexer = require("../../src/OpenUI/lang/parser/lexer")
		G.run("lexer", G.load("lexer"), function(c)
			if c.out.ok then
				G.convertOffsets(c.out.ok, G.utf16ToByte(c.src))
			end
			return G.check(c.out, function()
				return Lexer.tokenize(c.src)
			end)
		end)
	end)
end
