--!strict
-- Brickbloom: stream OpenUI Lang answers into native Roblox UI.
--
-- Server (ServerScriptService):
--   local OpenUI = require(ReplicatedStorage.OpenUI)
--   local server = OpenUI.Server.new({ relayUrl = "...", secret = HttpService:GetSecret("relay") })
--   server:onAction("BuyItem", function(player, params) ... end)
--   server:ask(player, { { role = "user", content = "what swords do you sell?" } })
--
-- Client (StarterPlayerScripts):
--   local client = OpenUI.Client.new({
--     onAnswer = function(id)
--       return OpenUI.Session.new({ parent = panel, library = OpenUI.library, theme = OpenUI.Themes.fantasy })
--     end,
--   })

local OpenUI = {}

OpenUI.Session = require("@self/render/session")
OpenUI.Themes = require("@self/themes")
OpenUI.Server = require("@self/transport/Server")
OpenUI.Client = require("@self/transport/Client")
OpenUI.Library = require("@self/lang/library")
-- The Brickbloom component library (Panel, Shop, ItemTile, Dialogue, Quest, ...).
OpenUI.library = require("@self/components").library

return OpenUI
