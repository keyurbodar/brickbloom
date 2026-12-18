--!strict
-- Shared action declarations for the Blacksmith demo. Keep identical in content
-- to library/games/blacksmith.actions.json (checked by tests/unit/demo.spec.luau).

return {
	actions = {
		Buy = {
			params = {
				itemId = "string",
				["quantity?"] = "number",
			},
			description = "Buy an item from a shop or merchant; pass the item id from the conversation context and optional quantity, default 1.",
		},
		Equip = {
			params = {
				itemId = "string",
			},
			description = "Equip an item the player owns; pass the item id from the conversation context.",
		},
		AcceptQuest = {
			params = {
				questId = "string",
			},
			description = "Accept a quest offer; pass the quest id from the conversation context.",
		},
		Craft = {
			params = {
				recipeId = "string",
			},
			description = "Craft an item using a recipe; pass the recipe id from the conversation context.",
		},
		Teleport = {
			params = {
				placeId = "string",
			},
			description = "Teleport the player to a place or event; pass the place id from the conversation context.",
		},
		Trade = {
			params = {
				offerId = "string",
			},
			description = "Accept a trade offer; pass the offer id from the conversation context.",
		},
	},
}
