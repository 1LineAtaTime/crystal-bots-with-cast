-- Winterlight Solstice (Dec 22 -> Jan 10, +7 days of rewards): Percht Island.
-- The island map is boot-only (no unload; the server restarts at every server save) and
-- Game.loadMap loads no spawn files, so the island's monster/NPC spawn files are spawned and
-- respawned from Lua by the overlay helper. It shares coordinates with Orcsoberfest Island:
-- the `area` tag refuses two overlays on the same area.
-- Not done here: the Svargrond boat to the island (no travel NPC exists in the datapack), the
-- queen-room mechanics check and the post-event world bonus week.
local DIR = DATA_DIRECTORY .. "/world/annual_events/winterlight_solstice/"

Seasonal.content("winterlight", {
	overlay = {
		area = "percht_island",
		map = DIR .. "island.otbm",
		monsters = DIR .. "island-monster.xml",
		npcs = DIR .. "island-npc.xml",
	},
	onStart = function()
		Game.broadcastMessage("The Winterlight Solstice has begun! Percht Island has emerged from the mist near Svargrond.", MESSAGE_EVENT_ADVANCE)
	end,
	onEnd = function()
		Game.broadcastMessage("The Winterlight Solstice is over. Percht Island will vanish into the mist at the next server save.", MESSAGE_EVENT_ADVANCE)
	end,
})
