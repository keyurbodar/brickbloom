local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")

return function(it)
	it("formats numbers like JS", function()
		local cases = {
			{ 1, "1" },
			{ -1.5, "-1.5" },
			{ 0.1 + 0.2, "0.30000000000000004" },
			{ 1e21, "1e+21" },
			{ 123456789012345680000, "123456789012345680000" },
			{ 1e-7, "1e-7" },
			{ 0.000001, "0.000001" },
			{ 2 ^ 53, "9007199254740992" },
			{ 1 / 3, "0.3333333333333333" },
			{ 5e-324, "5e-324" },
			{ -0, "0" },
			{ 0 / 0, "NaN" },
			{ math.huge, "Infinity" },
			{ 100, "100" },
			{ 1.25e-5, "0.0000125" },
		}
		for _, c in cases do
			T.eq(Js.numberToString(c[1]), c[2])
		end
	end)
	it("coerces strings to numbers like Number()", function()
		T.eq(Js.Number(""), 0)
		T.eq(Js.Number("  12  "), 12)
		T.eq(Js.Number("0x1f"), 31)
		T.eq(Js.Number("1e3"), 1000)
		T.eq(Js.Number(".5"), 0.5)
		T.eq(Js.Number("5."), 5)
		T.ok(Js.isNaN(Js.Number("abc")))
		T.ok(Js.isNaN(Js.Number("nan")))
		T.ok(Js.isNaN(Js.Number("1,000")))
		T.eq(Js.Number(Js.null), 0)
		T.ok(Js.isNaN(Js.Number(nil)))
		T.eq(Js.Number(true), 1)
	end)
	it("converts values with String()", function()
		T.eq(Js.String(Js.array({ 1, Js.null, "a" })), "1,,a")
		T.eq(Js.String(Js.object({})), "[object Object]")
		T.eq(Js.String(nil), "undefined")
		T.eq(Js.String(Js.null), "null")
	end)
	it("round-trips JSON with order, null and unicode", function()
		local src = '{"b":1,"a":[null,true,{"x":"\\u00e9\\ud83d\\ude00\\n"}],"e":[],"o":{}}'
		local v = Json.decode(src)
		T.eq(table.concat(Js.keys(v), ","), "b,a,e,o")
		T.ok(Js.isNull(v.a[1]))
		T.eq(v.a[3].x, "é😀\n")
		T.ok(Js.isArray(v.e))
		T.ok(not Js.isArray(v.o))
		T.eq(Json.encode(v), '{"b":1,"a":[null,true,{"x":"é😀\\n"}],"e":[],"o":{}}')
	end)
	it("truthiness and equality follow JS", function()
		T.ok(not Js.truthy(0))
		T.ok(not Js.truthy(""))
		T.ok(not Js.truthy(Js.null))
		T.ok(not Js.truthy(0 / 0))
		T.ok(Js.truthy(Js.array({})))
		T.ok(Js.looseEquals(nil, Js.null))
		T.ok(Js.looseEquals("1", 1))
		T.ok(not Js.strictEquals("1", 1))
	end)
	it("compares deeply after a JSON round-trip", function()
		T.ok(Js.deepEqual(Json.decode('{"a":[1,{"b":null}]}'), { a = { 1, { b = Js.null } } }))
		T.ok(not Js.deepEqual(Json.decode('{"a":null}'), Json.decode("{}")))
		T.ok(Js.deepEqual(Json.decode("[]"), {}))
	end)

	it("trims JS whitespace without cutting multibyte characters", function()
		T.eq(Js.trim(" \u{FEFF}\u{A0}hi\u{2028}\u{2029} \n"), "hi")
		-- 🌿 ends in byte BF and ¡ ends in A1/C2-prefixed bytes; neither is whitespace.
		T.eq(Js.trim("🌿"), "🌿")
		T.eq(Js.trimEnd("Herb 🌿  "), "Herb 🌿")
		T.eq(Js.trimStart("  ¡Hola"), "¡Hola")
		T.eq(Js.trim("\u{A0}"), "")
		T.eq(Js.trim(""), "")
	end)
end
