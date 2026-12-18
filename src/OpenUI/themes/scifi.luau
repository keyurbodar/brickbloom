--!strict
-- Sci-fi: dark glass surfaces, cyan accents and monospaced labels.

local Util = require("./util")
local rgb = Util.rgb

return {
	name = "scifi",
	font = {
		display = Util.font("Michroma", Enum.FontWeight.Regular),
		heading = Util.font("TitilliumWeb", Enum.FontWeight.Bold),
		body = Util.font("TitilliumWeb", Enum.FontWeight.Regular),
		mono = Util.font("RobotoMono", Enum.FontWeight.Regular),
	},
	text = { xs = 14, sm = 16, md = 18, lg = 22, xl = 28, xxl = 36 },
	space = { xs = 4, sm = 8, md = 12, lg = 16, xl = 24 },
	radius = { sm = 4, md = 12, lg = 16, pill = 999 },
	stroke = { thin = 2, thick = 3 },
	color = {
		backdrop = rgb(0, 6, 12),
		surface = rgb(16, 32, 47),
		surfaceAlt = rgb(22, 43, 62),
		surfaceSunken = rgb(8, 19, 29),
		border = rgb(6, 16, 25),
		shadow = rgb(0, 0, 0),
		text = rgb(230, 246, 255),
		textMuted = rgb(143, 179, 199),
		textOnAccent = rgb(0, 16, 22),
	},
	gradient = {
		surface = Util.sheen(rgb(255, 255, 255), rgb(159, 192, 212)),
		button = Util.sheen(rgb(255, 255, 255), rgb(188, 224, 236)),
	},
	tone = {
		neutral = {
			fill = rgb(43, 66, 87),
			text = rgb(230, 246, 255),
			stroke = rgb(22, 38, 51),
		},
		primary = {
			fill = rgb(34, 211, 238),
			text = rgb(0, 16, 22),
			stroke = rgb(14, 116, 144),
			glow = rgb(125, 236, 252),
		},
		success = {
			fill = rgb(16, 185, 129),
			text = rgb(0, 20, 13),
			stroke = rgb(4, 120, 87),
		},
		warning = {
			fill = rgb(251, 191, 36),
			text = rgb(26, 16, 0),
			stroke = rgb(180, 83, 9),
		},
		danger = {
			fill = rgb(244, 63, 94),
			text = rgb(33, 0, 8),
			stroke = rgb(159, 18, 57),
		},
		info = {
			fill = rgb(29, 78, 216),
			text = rgb(255, 255, 255),
			stroke = rgb(30, 58, 138),
		},
		common = {
			fill = rgb(75, 100, 120),
			text = rgb(230, 246, 255),
			stroke = rgb(44, 61, 75),
		},
		uncommon = {
			fill = rgb(22, 163, 74),
			text = rgb(0, 22, 10),
			stroke = rgb(22, 101, 52),
		},
		rare = {
			fill = rgb(37, 99, 235),
			text = rgb(255, 255, 255),
			stroke = rgb(30, 58, 138),
			glow = rgb(147, 197, 253),
		},
		epic = {
			fill = rgb(168, 85, 247),
			text = rgb(21, 0, 33),
			stroke = rgb(107, 33, 168),
			glow = rgb(216, 180, 254),
		},
		legendary = {
			fill = rgb(253, 224, 71),
			text = rgb(36, 30, 0),
			stroke = rgb(161, 98, 7),
			glow = rgb(254, 240, 138),
		},
		mythic = {
			fill = rgb(244, 114, 182),
			text = rgb(43, 0, 22),
			stroke = rgb(157, 23, 77),
			glow = rgb(251, 207, 232),
		},
		coins = {
			fill = rgb(251, 191, 36),
			text = rgb(26, 16, 0),
			stroke = rgb(180, 83, 9),
			glow = rgb(253, 230, 138),
		},
		gems = {
			fill = rgb(45, 212, 191),
			text = rgb(0, 26, 22),
			stroke = rgb(15, 118, 110),
			glow = rgb(153, 246, 228),
		},
	},
	motion = Util.motion(),
	sound = Util.sounds(),
}
