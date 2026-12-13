-- The First Dragon (Jan 14 -> Feb 12): Tamoril (data-global/npc/tamoril.lua) only discusses the
-- quest while Seasonal.isActive("first_dragon"); the content already exists, this only announces.
Seasonal.content("first_dragon", {
	onStart = function()
		Game.broadcastMessage("The First Dragon world quest has begun! Seek out Tamoril in Yalahar to learn about the four descendants.", MESSAGE_EVENT_ADVANCE)
	end,
	onEnd = function()
		Game.broadcastMessage("The First Dragon world quest is over until next year. Those who already started may still finish it.", MESSAGE_EVENT_ADVANCE)
	end,
})
