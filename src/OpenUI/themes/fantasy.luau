--!strict
-- Fantasy: warm parchment panels, serif display type and gold primary.

local Util = require("./util")
local rgb = Util.rgb

return {
	name = "fantasy",
	font = {
		display = Util.font("Merriweather", Enum.FontWeight.Heavy),
		heading = Util.font("Merriweather", Enum.FontWeight.Bold),
		body = Util.font("Merriweather", Enum.FontWeight.Regular),
		mono = Util.font("RobotoMono", Enum.FontWeight.Regular),
	},
	text = { xs = 14, sm = 16, md = 18, lg = 24, xl = 30, xxl = 40 },
	space = { xs = 4, sm = 8, md = 12, lg = 18, xl = 26 },
	radius = { sm = 6, md = 12, lg = 16, pill = 999 },
	stroke = { thin = 2, thick = 4 },
	color = {
		backdrop = rgb(26, 15, 5),
		surface = rgb(241, 227, 195),
		surfaceAlt = rgb(232, 213, 174),
		surfaceSunken = rgb(217, 194, 143),
		border = rgb(122, 90, 46),
		shadow = rgb(43, 27, 12),
		text = rgb(46, 28, 12),
		textMuted = rgb(92, 65, 36),
		textOnAccent = rgb(43, 26, 0),
	},
	gradient = {
		surface = Util.sheen(rgb(255, 248, 232), rgb(216, 197, 155)),
		button = Util.sheen(rgb(255, 255, 255), rgb(230, 199, 122)),
	},
	tone = {
		neutral = {
			fill = rgb(107, 82, 54),
			text = rgb(255, 247, 230),
			stroke = rgb(64, 46, 27),
		},
		primary = {
			fill = rgb(227, 179, 65),
			text = rgb(43, 26, 0),
			stroke = rgb(138, 100, 20),
			glow = rgb(252, 226, 154),
		},
		success = {
			fill = rgb(47, 107, 58),
			text = rgb(255, 247, 230),
			stroke = rgb(26, 63, 34),
		},
		warning = {
			fill = rgb(154, 74, 8),
			text = rgb(255, 247, 230),
			stroke = rgb(107, 48, 7),
		},
		danger = {
			fill = rgb(158, 42, 43),
			text = rgb(255, 247, 230),
			stroke = rgb(90, 20, 21),
		},
		info = {
			fill = rgb(44, 95, 124),
			text = rgb(255, 247, 230),
			stroke = rgb(23, 57, 77),
		},
		common = {
			fill = rgb(111, 96, 76),
			text = rgb(255, 247, 230),
			stroke = rgb(75, 64, 52),
		},
		uncommon = {
			fill = rgb(59, 115, 59),
			text = rgb(255, 247, 230),
			stroke = rgb(35, 74, 35),
		},
		rare = {
			fill = rgb(47, 94, 158),
			text = rgb(255, 247, 230),
			stroke = rgb(26, 58, 102),
			glow = rgb(154, 196, 248),
		},
		epic = {
			fill = rgb(107, 58, 140),
			text = rgb(255, 247, 230),
			stroke = rgb(63, 31, 87),
			glow = rgb(205, 165, 240),
		},
		legendary = {
			fill = rgb(201, 138, 18),
			text = rgb(36, 20, 0),
			stroke = rgb(122, 79, 0),
			glow = rgb(252, 226, 154),
		},
		mythic = {
			fill = rgb(156, 47, 107),
			text = rgb(255, 247, 230),
			stroke = rgb(94, 23, 61),
			glow = rgb(244, 171, 214),
		},
		coins = {
			fill = rgb(212, 160, 23),
			text = rgb(43, 26, 0),
			stroke = rgb(133, 97, 0),
			glow = rgb(252, 226, 154),
		},
		gems = {
			fill = rgb(39, 107, 104),
			text = rgb(255, 247, 230),
			stroke = rgb(23, 73, 69),
			glow = rgb(159, 232, 226),
		},
	},
	motion = Util.motion(),
	sound = Util.sounds(),
}
