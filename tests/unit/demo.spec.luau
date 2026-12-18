--!strict
-- Demo syntax checks: every Blacksmith script must compile, and the Rojo demo
-- project must be valid JSON.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local T = require("../t")

local SCRIPTS = {
	"examples/blacksmith/server/World.server.luau",
	"examples/blacksmith/server/Main.server.luau",
	"examples/blacksmith/client/Main.client.luau",
}

return function(it)
	for _, path in SCRIPTS do
		it("compiles " .. path, function()
			T.ok(fs.isFile(path), "missing " .. path)
			local source = fs.readFile(path)
			T.ok(#source > 0, "empty " .. path)
			local ok, err = pcall(function()
				luau.compile(source)
			end)
			T.ok(ok, "syntax error in " .. path .. ": " .. tostring(err))
		end)
	end

	it("demo.project.json is valid Rojo JSON", function()
		T.ok(fs.isFile("demo.project.json"), "missing demo.project.json")
		local decoded = serde.decode("json", fs.readFile("demo.project.json"))
		T.ok(type(decoded) == "table", "project must decode to a table")
		local tree = decoded.tree
		T.ok(type(tree) == "table", "project tree must be a table")
		T.ok(
			tree.HttpService and tree.HttpService["$properties"].HttpEnabled == true,
			"HttpService.HttpEnabled must be true"
		)
		T.ok(tree.ReplicatedStorage.OpenUI["$path"] == "src/OpenUI", "OpenUI must map src/OpenUI")
		T.ok(
			tree.ServerScriptService.Blacksmith["$path"] == "examples/blacksmith/server",
			"Blacksmith server must map examples/blacksmith/server"
		)
		T.ok(
			tree.StarterPlayer.StarterPlayerScripts.Blacksmith["$path"] == "examples/blacksmith/client",
			"Blacksmith client must map examples/blacksmith/client"
		)
		T.ok(tree.Workspace.SpawnLocation ~= nil, "Workspace must include a SpawnLocation")
	end)
end
