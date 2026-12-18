--!strict
local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local V = require("../../src/OpenUI/lang/utils/validation")
local FieldValidator = require("../../src/OpenUI/lang/runtime/field-validator")

return function(it)
	it("exposes all built-in validators", function()
		local expected = {
			"required",
			"email",
			"url",
			"numeric",
			"min",
			"max",
			"minLength",
			"maxLength",
			"pattern",
		}
		for _, name in expected do
			T.ok(type(V.builtInValidators[name]) == "function", name)
		end
	end)

	it("parses rule strings", function()
		T.eq(V.parseRule("required"), { type = "required" })
		T.eq(V.parseRule("min:8"), { type = "min", arg = 8 })
		T.eq(V.parseRule("minLength:3"), { type = "minLength", arg = 3 })
		T.eq(V.parseRule("pattern:^[a-z]"), { type = "pattern", arg = "^[a-z]" })
		T.eq(V.parseRule("email:x"), { type = "email", arg = "x" })
		T.eq(V.parseRule("min:"), { type = "min", arg = 0 })
		T.eq(V.parseRule("min: 12 "), { type = "min", arg = 12 })
		T.eq(V.parseRule("min:abc"), { type = "min", arg = "abc" })
		T.eq(V.parseRule("min:0x10"), { type = "min", arg = 16 })
		T.eq(V.parseRule("pattern:a:b"), { type = "pattern", arg = "a:b" })
	end)

	it("parses rule arrays and filters non-strings", function()
		T.eq(V.parseRules({ "required", "email" }), {
			{ type = "required" },
			{ type = "email" },
		})
		T.eq(V.parseRules({ "min:8", "maxLength:100" }), {
			{ type = "min", arg = 8 },
			{ type = "maxLength", arg = 100 },
		})
		T.eq(V.parseRules({ "required", 42, Js.null, "email" }), {
			{ type = "required" },
			{ type = "email" },
		})
		T.eq(V.parseRules(nil), {})
		T.eq(V.parseRules(Js.null), {})
		T.eq(V.parseRules("required"), {})
	end)

	it("parses structured rules objects", function()
		local rules = V.parseStructuredRules(
			Js.ordered({ required = true, minLength = 5, email = true }, { "required", "minLength", "email" })
		)
		T.eq(#rules, 3)
		T.eq(rules[1], { type = "required" })
		T.eq(rules[2], { type = "minLength", arg = 5 })
		T.eq(rules[3], { type = "email" })
		T.eq(
			V.parseStructuredRules(Js.ordered({
				required = true,
				email = false,
				max = nil,
				min = Js.null,
				maxLength = 10,
			}, { "required", "email", "max", "min", "maxLength" })),
			{
				{ type = "required" },
				{ type = "maxLength", arg = 10 },
			}
		)
		T.eq(V.parseStructuredRules(nil), {})
		T.eq(V.parseStructuredRules(Js.null), {})
		T.eq(V.parseStructuredRules(Js.array({})), {})
		T.eq(V.parseStructuredRules("string"), {})
		T.eq(V.parseStructuredRules(5), {})
	end)

	it("required follows JS empty and checkbox-group semantics", function()
		local rules = { { type = "required" } }
		T.eq(V.validate("", rules), "This field is required")
		T.eq(V.validate(nil, rules), "This field is required")
		T.eq(V.validate(Js.null, rules), "This field is required")
		T.eq(V.validate(Js.array({}), rules), "This field is required")
		T.eq(V.validate(Js.object({}), rules), "This field is required")
		T.eq(V.validate({ value = "", componentType = "Input" }, rules), "This field is required")
		T.eq(V.validate(" ", rules), nil)
		T.eq(V.validate("x", rules), nil)
		T.eq(V.validate(false, rules), nil)
		T.eq(V.validate(0, rules), nil)
		T.eq(V.validate({ value = "x" }, rules), nil)
		T.eq(V.validate({ a = false, b = false, c = false }, rules), "At least one option is required")
		T.eq(V.validate({ a = false, b = true }, rules), nil)
		T.eq(V.validate({ a = false, b = "no" }, rules), nil)
	end)

	it("email matches the JS regex and skips empties/non-strings", function()
		local rules = { { type = "email" } }
		T.eq(V.validate("a@b.co", rules), nil)
		T.eq(V.validate("a@b..c", rules), nil)
		T.eq(V.validate("a@b.c.d", rules), nil)
		T.eq(V.validate("é@b.c", rules), nil)
		T.eq(V.validate("", rules), nil)
		T.eq(V.validate(Js.null, rules), nil)
		T.eq(V.validate("bad-email", rules), "Please enter a valid email")
		T.eq(V.validate("a b@c.d", rules), "Please enter a valid email")
		T.eq(V.validate("a@b", rules), "Please enter a valid email")
		T.eq(V.validate("@b.c", rules), "Please enter a valid email")
		T.eq(V.validate("a@.c", rules), "Please enter a valid email")
		T.eq(V.validate("a@b.", rules), "Please enter a valid email")
		T.eq(V.validate("a@@b.c", rules), "Please enter a valid email")
		T.eq(V.validate("a@b.c\n", rules), "Please enter a valid email")
		T.eq(V.validate(123, rules), "Please enter a valid email")
	end)

	it("url follows new URL acceptance", function()
		local rules = { { type = "url" } }
		for _, u in
			{
				"https://openui.com/x",
				"http://localhost:3000",
				"HTTP://A.COM",
				"ftp://a",
				"ws://a",
				"mailto:a@b.c",
				"file:///etc",
				"file:/etc",
				"https://a.com/a?b#c",
				"  https://a.com  ",
				"http://[::1]:80",
				"http://user:pass@a.com",
				"http://例え.jp",
			}
		do
			T.eq(V.validate(u, rules), nil, u)
		end
		T.eq(V.validate("", rules), nil)
		T.eq(V.validate(Js.null, rules), nil)
		for _, u in
			{
				"openui.com",
				"//a",
				"https://",
				"http://a b",
				"http://a:99999",
				"http://a:12x",
				"http://[::1",
				"http://[zz]",
				"http://[1::2::3]",
				"123://a",
				"http://a%20b.com",
				"http://a|b.com",
				"file://a b",
				"file://a:b",
			}
		do
			T.eq(V.validate(u, rules), "Please enter a valid URL", u)
		end
		T.eq(V.validate(42, rules), "Please enter a valid URL")
	end)

	it("numeric uses parseFloat and trim like JS", function()
		local rules = { { type = "numeric" } }
		T.eq(V.validate(3, rules), nil)
		T.eq(V.validate("12abc", rules), nil)
		T.eq(V.validate(" 12 ", rules), nil)
		T.eq(V.validate("12e3", rules), nil)
		T.eq(V.validate("Infinity", rules), nil)
		T.eq(V.validate("-Infinity", rules), nil)
		T.eq(V.validate("0x10", rules), nil) -- parseFloat stops at "0"
		T.eq(V.validate("", rules), nil)
		T.eq(V.validate(Js.null, rules), nil)
		T.eq(V.validate(Js.array({}), rules), nil)
		T.eq(V.validate("abc", rules), "Must be a number")
		T.eq(V.validate("  ", rules), "Must be a number")
		T.eq(V.validate(".", rules), "Must be a number")
		T.eq(V.validate(0 / 0, rules), "Must be a number")
		T.eq(V.validate(true, rules), "Must be a number")
	end)

	it("min and max coerce numbers and format messages like JS", function()
		local min = { { type = "min", arg = 5 } }
		local max = { { type = "max", arg = 5 } }
		T.eq(V.validate(4, min), "Must be at least 5")
		T.eq(V.validate(5, min), nil)
		T.eq(V.validate("4.5", min), "Must be at least 5")
		T.eq(V.validate("6abc", min), nil)
		T.eq(V.validate("abc", min), nil)
		T.eq(V.validate(0 / 0, min), nil)
		T.eq(V.validate(4, { { type = "min", arg = "5" } }), "Must be at least 5")
		T.eq(V.validate(4, { { type = "min" } }), "Must be at least NaN")
		T.eq(V.validate(6, max), "Must be no more than 5")
		T.eq(V.validate(5, max), nil)
		T.eq(V.validate("5", max), nil)
		T.eq(V.validate("abc", max), nil)
		T.eq(V.validate(6, { { type = "max", arg = "5" } }), "Must be no more than 5")
		T.eq(V.validate(6, { { type = "max" } }), "Must be no more than NaN")
	end)

	it("length rules count UTF-8 characters", function()
		local min = { { type = "minLength", arg = 3 } }
		local max = { { type = "maxLength", arg = 3 } }
		T.eq(V.validate("ab", min), "Must be at least 3 characters")
		T.eq(V.validate("abc", min), nil)
		T.eq(V.validate("ééé", min), nil)
		T.eq(V.validate("😀😀", min), "Must be at least 3 characters")
		T.eq(V.validate("abcd", max), "Must be no more than 3 characters")
		T.eq(V.validate("😀😀", max), nil)
		T.eq(V.validate("ééé", max), nil)
		T.eq(V.validate(Js.array({}), min), nil)
		T.eq(V.validate(123, min), nil)
		T.eq(V.validate("", min), nil)
		T.eq(V.validate("ab", { { type = "minLength", arg = "3" } }), "Must be at least 3 characters")
		T.eq(V.validate("ab", { { type = "minLength" } }), "Must be at least NaN characters")
		T.eq(V.validate("abcd", { { type = "maxLength" } }), "Must be no more than NaN characters")
	end)

	it("pattern supports the JS regex subset", function()
		local function pat(p: string, v: any)
			return V.validate(v, { { type = "pattern", arg = p } })
		end
		T.eq(pat("^[A-Z]{2}\\d{3}$", "AB123"), nil)
		T.eq(pat("^[A-Z]{2}\\d{3}$", "ab123"), "Invalid format")
		T.eq(pat("^[a-z]+$", "abc"), nil)
		T.eq(pat("^[a-z]+$", "ABC"), "Invalid format")
		T.eq(pat("^(foo|bar)$", "bar"), nil)
		T.eq(pat("^(foo|bar)$", "baz"), "Invalid format")
		T.eq(pat("^(?:ab)+$", "abab"), nil)
		T.eq(pat("colou?r", "color"), nil)
		T.eq(pat("a{2,3}", "aa"), nil)
		T.eq(pat("a{2,}", "aaaaa"), nil)
		T.eq(pat("a{2,}", "a"), "Invalid format")
		T.eq(pat("^\\w+@\\w+\\.\\w+$", "a_b@c.d"), nil)
		T.eq(pat("^\\s+$", " \t\n"), nil)
		T.eq(pat("\\bcat\\b", "a cat."), nil)
		T.eq(pat("\\bcat\\b", "scatter"), "Invalid format")
		T.eq(pat("^a.b$", "a\nb"), "Invalid format")
		T.eq(pat("^abc$", "abc\n"), "Invalid format")
		T.eq(pat("^a+?b$", "aaab"), nil)
		T.eq(pat("^(?=.*\\d)[a-z0-9]+$", "abc1"), nil)
		T.eq(pat("^(?=.*\\d)[a-z0-9]+$", "abcd"), "Invalid format")
		T.eq(pat("^(?!foo).*$", "bar"), nil)
		T.eq(pat("^(?!foo).*$", "foo"), "Invalid format")
		T.eq(pat("\\x41\\u0042\\cC", "AB\3"), nil)
		T.eq(pat("[^0-9]+", "abc"), nil)
		T.eq(pat("[^0-9]+", "a1"), nil) -- unanchored match finds "a"
		T.eq(pat("^[^0-9]+$", "a1"), "Invalid format")
		T.eq(pat("cat", "a cat."), nil)
		T.eq(pat("[-a]+", "-a-"), nil)
		-- Empty values and non-strings pass.
		T.eq(pat("^x$", ""), nil)
		T.eq(pat("^x$", 123), nil)
		T.eq(pat(123 :: any, "x"), nil)
		-- Bad or unsupported regexes pass (TS catches RegExp errors).
		T.eq(pat("[", "x"), nil)
		T.eq(pat("[z-a]", "x"), nil)
		T.eq(pat("*a", "x"), nil)
		T.eq(pat("(?<=a)b", "ab"), nil)
		T.eq(pat("(a)\\1", "aa"), nil)
		T.eq(pat("a{3,2}", "aaa"), nil)
	end)

	it("validate stops on first error and prefers custom validators", function()
		T.eq(
			V.validate("", {
				{ type = "required" },
				{ type = "email" },
			}),
			"This field is required"
		)
		local calls = 0
		local custom = {
			required = function(value: any, arg: any?): string?
				calls += 1
				return if value == "x" then "custom error" else nil
			end,
			only = function(_value: any, arg: any?): string?
				return "got " .. Js.String(arg)
			end,
		}
		T.eq(V.validate("x", { { type = "required" } }, custom), "custom error")
		T.eq(calls, 1)
		T.eq(V.validate("y", { { type = "required" } }, custom), nil)
		T.eq(V.validate("y", { { type = "only", arg = 7 } }, custom), "got 7")
	end)

	local function makeCell()
		local value = Js.object({})
		local cell = {
			get = function()
				return value
			end,
			update = function(updater: any)
				if type(updater) == "function" then
					value = (updater :: (any) -> any)(value)
				else
					value = updater
				end
			end,
		}
		return cell
	end

	it("validates registered fields on submit with the raw field value", function()
		local cell = makeCell()
		local v = FieldValidator.createFieldValidator(cell)
		local email: any = { value = "nope", componentType = "Input" }
		v.registerField("email", { { type = "email" } }, function()
			return email
		end)
		T.eq(v.validateForm(), false)
		T.ok(v.getFieldError("email") ~= nil)
		T.eq(v.getFieldError("email"), "Please enter a valid email")
		email = { value = "a@b.co", componentType = "Input" }
		T.eq(v.validateForm(), true)
		T.eq(v.getFieldError("email"), nil)
		-- Without both marker keys the wrapper object is validated as an object.
		v.registerField("raw", { { type = "email" } }, function()
			return { value = "a@b.co" }
		end)
		T.eq(v.validateForm(), false)
		T.eq(v.getFieldError("raw"), "Please enter a valid email")
		v.unregisterField("raw")
		T.eq(v.validateForm(), true)
	end)

	it("validateField updates and clears a field error", function()
		local cell = makeCell()
		local v = FieldValidator.createFieldValidator(cell)
		local rules = { { type = "required" } }
		T.eq(v.validateField("name", "", rules), false)
		T.eq(v.getFieldError("name"), "This field is required")
		local before = cell.get()
		T.eq(v.validateField("name", "", rules), false)
		T.ok(cell.get() == before, "same error keeps the same record")
		T.eq(v.validateField("name", "x", rules), true)
		T.eq(v.getFieldError("name"), nil)
	end)

	it("clearFieldError keeps the same record when absent", function()
		local cell = makeCell()
		local v = FieldValidator.createFieldValidator(cell)
		local before = cell.get()
		v.clearFieldError("x")
		T.ok(cell.get() == before)
		v.validateField("x", "", { { type = "required" } })
		T.eq(v.getFieldError("x"), "This field is required")
		v.clearFieldError("x")
		T.eq(v.getFieldError("x"), nil)
	end)

	it("validateForm reports every field and clears fixed ones", function()
		local cell = makeCell()
		local v = FieldValidator.createFieldValidator(cell)
		local values: { [string]: any } = { a = "", b = "ok", c = "x" }
		v.registerField("a", { { type = "required" } }, function()
			return values.a
		end)
		v.registerField("b", { { type = "required" } }, function()
			return values.b
		end)
		v.registerField("c", { { type = "email" } }, function()
			return values.c
		end)
		T.eq(v.validateForm(), false)
		T.eq(v.getFieldError("a"), "This field is required")
		T.eq(v.getFieldError("b"), nil)
		T.eq(v.getFieldError("c"), "Please enter a valid email")
		T.eq(table.concat(Js.keys(cell.get()), ","), "a,c")
		values.a = "yes"
		values.c = "c@d.e"
		T.eq(v.validateForm(), true)
		T.eq(v.getFieldError("a"), nil)
		T.eq(v.getFieldError("b"), nil)
		T.eq(v.getFieldError("c"), nil)
		v.unregisterField("b")
		T.eq(v.validateForm(), true)
	end)
end
