--!strict
-- Brickbloom: stream OpenUI Lang answers into native Roblox UI.
--
-- Server (ServerScriptService):
--   local OpenUI = require(ReplicatedStorage.OpenUI)
--   local server = OpenUI.Server.new({ relayUrl = "...", secret = HttpService:GetSecret("relay") })
--   server:onAction("BuyItem", function(player, params) ... end)
--   server:ask(player, { { role = "user", content = "what swords do you sell?" } })
--
-- Client (StarterPlayerScripts). Build the library from the same action
-- declarations the server uses, so @Buy(...) and friends resolve:
--   local library = OpenUI.Components.create({ actions = Actions })
--   local client = OpenUI.Client.new({
--     onAnswer = function(id)
--       return OpenUI.Session.new({ parent = panel, library = library, theme = OpenUI.Themes.fantasy })
--     end,
--   })

local OpenUI = {}

OpenUI.Session = require("@self/render/session")
OpenUI.Themes = require("@self/themes")
OpenUI.Server = require("@self/transport/Server")
OpenUI.Client = require("@self/transport/Client")
OpenUI.Library = require("@self/lang/library")
-- The Brickbloom component library (Panel, Shop, ItemTile, Dialogue, Quest, ...).
OpenUI.Components = require("@self/components")
OpenUI.library = require("@self/components").library
OpenUI.Assets = require("@self/assets")
OpenUI.Filter = require("@self/transport/filter")
OpenUI.Actions = require("@self/transport/actions")
OpenUI.PanelHost = require("@self/render/panel-host")
OpenUI.AskBar = require("@self/render/ask-bar")
OpenUI.Sound = require("@self/render/sound")
OpenUI.Locale = require("@self/transport/locale")

return OpenUI
