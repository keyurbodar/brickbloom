--!strict
-- Shared helpers for user-visible component text and numeric props:
-- UTF-8-safe slicing and finite-number parsing.

local TextUtil = {}

local function isAsciiLetterOrDigit(byte: number): boolean
	return (byte >= 48 and byte <= 57) or (byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122)
end

local function upperAscii(text: string): string
	if #text == 1 then
		local byte = string.byte(text, 1)
		if byte >= 97 and byte <= 122 then
			return string.upper(text)
		end
	end
	return text
end

local function isContinuation(byte: number?): boolean
	return byte ~= nil and byte >= 0x80 and byte <= 0xBF
end

-- Byte index just past the character starting at `index`. Invalid bytes count
-- as one character so callers can slice malformed input without erroring.
local function nextCharIndex(text: string, index: number): number
	local b1 = string.byte(text, index)
	if b1 == nil then
		return index + 1
	end
	if b1 < 0x80 then
		return index + 1
	end
	local b2 = string.byte(text, index + 1)
	if b1 >= 0xC2 and b1 <= 0xDF then
		if isContinuation(b2) then
			return index + 2
		end
		return index + 1
	end
	local b3 = string.byte(text, index + 2)
	if b1 >= 0xE0 and b1 <= 0xEF then
		local valid2 = if b1 == 0xE0
			then b2 ~= nil and b2 >= 0xA0 and b2 <= 0xBF
			elseif b1 == 0xED then b2 ~= nil and b2 >= 0x80 and b2 <= 0x9F
			else isContinuation(b2)
		if valid2 and isContinuation(b3) then
			return index + 3
		end
		return index + 1
	end
	local b4 = string.byte(text, index + 3)
	if b1 >= 0xF0 and b1 <= 0xF4 then
		local valid2 = if b1 == 0xF0
			then b2 ~= nil and b2 >= 0x90 and b2 <= 0xBF
			elseif b1 == 0xF4 then b2 ~= nil and b2 >= 0x80 and b2 <= 0x8F
			else isContinuation(b2)
		if valid2 and isContinuation(b3) and isContinuation(b4) then
			return index + 4
		end
		return index + 1
	end
	return index + 1
end

local function charCount(text: string): number
	local valid = utf8.len(text)
	if valid ~= nil then
		return valid
	end
	local count = 0
	local index = 1
	while index <= #text do
		index = nextCharIndex(text, index)
		count += 1
	end
	return count
end

local function prefixChars(text: string, maxChars: number): string
	if maxChars <= 0 then
		return ""
	end
	local count = 0
	local index = 1
	while index <= #text do
		if count >= maxChars then
			return string.sub(text, 1, index - 1)
		end
		index = nextCharIndex(text, index)
		count += 1
	end
	return text
end

-- First UTF-8 codepoint, uppercased only when it is ASCII. Invalid UTF-8 falls
-- back to the first ASCII letter/digit, or "?".
function TextUtil.firstChar(text: string): string
	if text == "" then
		return "?"
	end
	if utf8.len(text) == nil then
		for index = 1, #text do
			local byte = string.byte(text, index)
			if isAsciiLetterOrDigit(byte) then
				return upperAscii(string.char(byte))
			end
		end
		return "?"
	end
	local b1 = string.byte(text, 1)
	local length = 1
	if b1 ~= nil then
		if b1 >= 0xF0 then
			length = 4
		elseif b1 >= 0xE0 then
			length = 3
		elseif b1 >= 0xC0 then
			length = 2
		end
	end
	return upperAscii(string.sub(text, 1, length))
end

-- Codepoint-aware truncation keeping at most `maxChars` characters including
-- the ellipsis. Pass "" to slice without an ellipsis. Defaults to "…".
function TextUtil.truncate(text: string, maxChars: number, ellipsis: string?): string
	if maxChars ~= maxChars then
		return ""
	end
	local limit = math.floor(maxChars)
	if limit <= 0 then
		return ""
	end
	local mark = if ellipsis ~= nil then ellipsis else "…"
	if limit == math.huge then
		return text
	end
	local total = charCount(text)
	if total <= limit then
		return text
	end
	local markChars = charCount(mark)
	if limit <= markChars then
		return mark
	end
	return prefixChars(text, limit - markChars) .. mark
end

-- Numeric prop parsing that treats NaN, infinities and non-numeric values as
-- missing so callers can apply their existing fallback.
function TextUtil.finiteNumber(value: any): number?
	local valueType = type(value)
	local n: number?
	if valueType == "number" then
		n = value
	elseif valueType == "string" then
		n = tonumber(value)
	else
		return nil
	end
	if n == nil or n ~= n or n == math.huge or n == -math.huge then
		return nil
	end
	return n
end

return TextUtil
