-- Hot Cuisine ("cooking_month" in data/XML/events.xml): Jean Pierre is at home west of the Blue Djinn Fortress.
local POSITION = Position(33066, 32530, 6)
local npcId

local function placeNpc()
	if npcId and Npc(npcId) then
		return
	end
	local npc = Game.createNpc("Jean Pierre", POSITION, false, true)
	if npc then
		npc:setMasterPos(POSITION)
		npcId = npc:getId()
	end
end

local function removeNpc()
	local npc = npcId and Npc(npcId)
	if npc then
		npc:remove()
	end
	npcId = nil
end

-- /event start|stop cooking_month places or removes Jean Pierre at once
EventCommands.cooking_month = {
	start = placeNpc,
	stop = removeNpc,
}

local hotCuisineStartup = GlobalEvent("HotCuisineStartup")
function hotCuisineStartup.onStartup()
	if EventsScheduler.isActive("cooking_month") then
		placeNpc()
		logger.info("[World Change] Hot Cuisine is active (Jean Pierre west of the Blue Djinn Fortress).")
	end
	return true
end
hotCuisineStartup:register()
