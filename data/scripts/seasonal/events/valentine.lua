-- Valentine's Day (Feb 14 -> 15): Valentina sells her wares in Greenshore only during the window.
-- Her permanent spawn was removed from data-global/world/world-npc.xml (same position).
Seasonal.content("valentine", {
	npcs = {
		{ name = "Valentina", pos = { x = 32271, y = 32052, z = 7 } },
	},
	onStart = function()
		Game.broadcastMessage("Happy Valentine's Day! Valentina is waiting in Greenshore with gifts for your loved ones.", MESSAGE_EVENT_ADVANCE)
	end,
})
