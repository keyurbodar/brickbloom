--!strict
-- Cartoon: sunny cream panels, chunky Fredoka display type and thick dark outlines.

local Util = require("./util")
local rgb = Util.rgb

return {
	name = "cartoon",
	font = {
		display = Util.font("FredokaOne", Enum.FontWeight.Bold),
		heading = Util.font("FredokaOne", Enum.FontWeight.Bold),
		body = Util.font("Nunito", Enum.FontWeight.SemiBold),
		mono = Util.font("BuilderMono", Enum.FontWeight.Bold),
	},
	text = { xs = 14, sm = 16, md = 18, lg = 24, xl = 32, xxl = 44 },
	space = { xs = 4, sm = 8, md = 14, lg = 18, xl = 28 },
	radius = { sm = 10, md = 16, lg = 22, pill = 999 },
	stroke = { thin = 3, thick = 5 },
	color = {
		backdrop = rgb(34, 17, 50),
		surface = rgb(255, 246, 224),
		surfaceAlt = rgb(255, 233, 184),
		surfaceSunken = rgb(255, 217, 138),
		border = rgb(43, 27, 58),
		shadow = rgb(43, 27, 58),
		text = rgb(43, 27, 58),
		textMuted = rgb(94, 75, 110),
		textOnAccent = rgb(43, 27, 58),
	},
	gradient = {
		surface = Util.sheen(rgb(255, 255, 255), rgb(255, 226, 170)),
		button = Util.sheen(rgb(255, 255, 255), rgb(224, 212, 244)),
	},
	tone = {
		neutral = {
			fill = rgb(217, 210, 227),
			text = rgb(43, 27, 58),
			stroke = rgb(43, 27, 58),
		},
		primary = {
			fill = rgb(255, 143, 199),
			text = rgb(43, 18, 48),
			stroke = rgb(43, 27, 58),
			glow = rgb(255, 214, 235),
		},
		success = {
			fill = rgb(123, 228, 149),
			text = rgb(13, 43, 24),
			stroke = rgb(43, 27, 58),
		},
		warning = {
			fill = rgb(255, 217, 61),
			text = rgb(43, 34, 0),
			stroke = rgb(43, 27, 58),
		},
		danger = {
			fill = rgb(255, 122, 122),
			text = rgb(50, 16, 16),
			stroke = rgb(43, 27, 58),
		},
		info = {
			fill = rgb(122, 215, 240),
			text = rgb(11, 38, 48),
			stroke = rgb(43, 27, 58),
		},
		common = {
			fill = rgb(191, 182, 204),
			text = rgb(35, 26, 46),
			stroke = rgb(43, 27, 58),
		},
		uncommon = {
			fill = rgb(123, 228, 149),
			text = rgb(13, 43, 24),
			stroke = rgb(43, 27, 58),
		},
		rare = {
			fill = rgb(122, 215, 240),
			text = rgb(11, 38, 48),
			stroke = rgb(43, 27, 58),
			glow = rgb(196, 242, 255),
		},
		epic = {
			fill = rgb(201, 167, 255),
			text = rgb(36, 18, 64),
			stroke = rgb(43, 27, 58),
			glow = rgb(232, 216, 255),
		},
		legendary = {
			fill = rgb(255, 217, 61),
			text = rgb(43, 34, 0),
			stroke = rgb(43, 27, 58),
			glow = rgb(255, 244, 179),
		},
		mythic = {
			fill = rgb(255, 163, 209),
			text = rgb(51, 16, 42),
			stroke = rgb(43, 27, 58),
			glow = rgb(255, 214, 235),
		},
		coins = {
			fill = rgb(255, 217, 61),
			text = rgb(43, 34, 0),
			stroke = rgb(43, 27, 58),
			glow = rgb(255, 244, 179),
		},
		gems = {
			fill = rgb(165, 243, 252),
			text = rgb(8, 44, 51),
			stroke = rgb(43, 27, 58),
			glow = rgb(214, 250, 255),
		},
	},
	motion = Util.motion(0.28),
	sound = Util.sounds(),
}
