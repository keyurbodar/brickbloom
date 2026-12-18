--!strict
-- The `task` library: the engine global in Roblox, `@lune/task` under Lune (which has no global).
-- Ported code uses `local task = require("../task")` (path relative to the file).
local engineTask = (getfenv() :: any).task
if engineTask ~= nil then
	return engineTask
end
return (require :: any)("@lune/task")
