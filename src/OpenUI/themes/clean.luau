--!strict
-- Clean: a crisp, modern slate game UI with Builder Sans and a bright blue accent.

local Util = require("./util")
local rgb = Util.rgb

return {
	name = "clean",
	font = {
		display = Util.font("BuilderSans", Enum.FontWeight.Heavy),
		heading = Util.font("GothamSSm", Enum.FontWeight.Bold),
		body = Util.font("BuilderSans", Enum.FontWeight.Medium),
		mono = Util.font("RobotoMono", Enum.FontWeight.Regular),
	},
	text = { xs = 14, sm = 16, md = 18, lg = 22, xl = 28, xxl = 36 },
	space = { xs = 4, sm = 8, md = 12, lg = 16, xl = 24 },
	radius = { sm = 8, md = 14, lg = 18, pill = 999 },
	stroke = { thin = 2, thick = 4 },
	color = {
		backdrop = rgb(0, 0, 0),
		surface = rgb(27, 31, 42),
		surfaceAlt = rgb(37, 43, 58),
		surfaceSunken = rgb(18, 22, 32),
		border = rgb(15, 18, 27),
		shadow = rgb(0, 0, 0),
		text = rgb(255, 255, 255),
		textMuted = rgb(184, 192, 212),
		textOnAccent = rgb(8, 17, 31),
	},
	gradient = {
		surface = Util.sheen(rgb(255, 255, 255), rgb(205, 212, 226)),
		button = Util.sheen(rgb(255, 255, 255), rgb(220, 226, 240)),
	},
	tone = {
		neutral = {
			fill = rgb(58, 66, 86),
			text = rgb(255, 255, 255),
			stroke = rgb(36, 42, 56),
		},
		primary = {
			fill = rgb(37, 99, 235),
			text = rgb(255, 255, 255),
			stroke = rgb(30, 64, 175),
		},
		success = {
			fill = rgb(21, 128, 61),
			text = rgb(255, 255, 255),
			stroke = rgb(20, 83, 45),
		},
		warning = {
			fill = rgb(245, 158, 11),
			text = rgb(31, 19, 0),
			stroke = rgb(146, 64, 14),
		},
		danger = {
			fill = rgb(220, 38, 38),
			text = rgb(255, 255, 255),
			stroke = rgb(127, 29, 29),
		},
		info = {
			fill = rgb(3, 105, 161),
			text = rgb(255, 255, 255),
			stroke = rgb(12, 74, 110),
		},
		common = {
			fill = rgb(71, 85, 105),
			text = rgb(255, 255, 255),
			stroke = rgb(51, 65, 85),
		},
		uncommon = {
			fill = rgb(21, 128, 61),
			text = rgb(255, 255, 255),
			stroke = rgb(20, 83, 45),
		},
		rare = {
			fill = rgb(29, 78, 216),
			text = rgb(255, 255, 255),
			stroke = rgb(30, 58, 138),
			glow = rgb(147, 197, 253),
		},
		epic = {
			fill = rgb(126, 34, 206),
			text = rgb(255, 255, 255),
			stroke = rgb(88, 28, 135),
			glow = rgb(216, 180, 254),
		},
		legendary = {
			fill = rgb(250, 204, 21),
			text = rgb(42, 28, 0),
			stroke = rgb(161, 98, 7),
			glow = rgb(254, 240, 138),
		},
		mythic = {
			fill = rgb(162, 28, 175),
			text = rgb(255, 255, 255),
			stroke = rgb(112, 26, 117),
			glow = rgb(240, 171, 252),
		},
		coins = {
			fill = rgb(245, 158, 11),
			text = rgb(42, 23, 0),
			stroke = rgb(146, 64, 14),
			glow = rgb(253, 230, 138),
		},
		gems = {
			fill = rgb(14, 116, 144),
			text = rgb(255, 255, 255),
			stroke = rgb(22, 78, 99),
			glow = rgb(165, 243, 252),
		},
	},
	motion = Util.motion(),
	sound = Util.sounds(),
}
