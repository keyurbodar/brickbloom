--!strict
-- Normalizes a player's Roblox LocaleId for the relay `locale` field.
-- Returns a lowercase BCP-47-ish tag, or nil when unavailable/invalid.
local Locale = {}

local MAX_LOCALE_LENGTH = 16

local function isValidLocale(tag: string): boolean
	if #tag == 0 or #tag > MAX_LOCALE_LENGTH then
		return false
	end
	local segments = string.split(tag, "-")
	local first = segments[1]
	if first == nil or #first < 2 or #first > 3 or string.match(first, "^[a-z]+$") == nil then
		return false
	end
	for i = 2, #segments do
		local segment = segments[i]
		if #segment < 2 or #segment > 8 or string.match(segment, "^[a-z0-9]+$") == nil then
			return false
		end
	end
	return true
end

function Locale.forPlayer(player: any): string?
	if player == nil then
		return nil
	end
	local ok, raw = pcall(function()
		return player.LocaleId
	end)
	if not ok or type(raw) ~= "string" then
		return nil
	end
	local trimmed = string.match(raw, "^%s*(.-)%s*$") or raw
	local normalized = string.lower(trimmed)
	if not isValidLocale(normalized) then
		return nil
	end
	return normalized
end

return Locale
