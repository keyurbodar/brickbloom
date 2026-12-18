--!strict
-- Engine-run test helper. In the Roblox engine bundle _G.OPENUI_ENGINE is true; in Lune it is
-- false/nil, so mock-deterministic assertions keep running unchanged there.
local Engine = {}

function Engine.isEngine(): boolean
	local g: any = _G
	return g ~= nil and g.OPENUI_ENGINE == true
end

-- Runs fn only on Lune (skips engine-sensitive assertions in the engine run).
function Engine.unlessEngine(fn: () -> ())
	if not Engine.isEngine() then
		fn()
	end
end

return Engine
