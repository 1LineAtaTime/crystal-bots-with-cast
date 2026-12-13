-- Masquerade Days (all of February): Stan sells the common, uncommon and deluxe costume bags
-- (500 / 1000 / 1500 gp, about 5 hours each) in Venore only during the window.
-- His permanent spawn was removed from data-global/world/world-npc.xml (same position).
Seasonal.content("masquerade", {
	npcs = {
		{ name = "Stan", pos = { x = 32944, y = 32110, z = 6 } },
	},
	onStart = function()
		Game.broadcastMessage("Masquerade Days have begun! Visit Stan in Venore for costume bags.", MESSAGE_EVENT_ADVANCE)
	end,
})
