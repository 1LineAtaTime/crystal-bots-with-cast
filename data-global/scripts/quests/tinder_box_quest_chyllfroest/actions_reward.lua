-- The Chyllfroest Mini World Change window: the seasonal calendar's `mwc_chyllfroest` (Apr 1 ->
-- May 1, server save to server save) when it is loaded, else the old calendar-day check.
local function chyllfroestOpen()
	if Seasonal then
		return Seasonal.isActive("mwc_chyllfroest")
	end
	local currentDate = os.date("*t")
	return not (currentDate.month < 4 or currentDate.month > 5 or (currentDate.month == 5 and currentDate.day > 1))
end

local tinderReward = Action()

function tinderReward.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	local currentTime = os.time()

	if not chyllfroestOpen() then
		return player:sendCancelMessage("This can only be used between 1st of April and 1st of May.")
	end

	if player:getStorageValue(Storage.Quest.U10_37.TinderBoxQuestChyllfroest.Reward) >= currentTime then
		return player:sendCancelMessage("The pile of bones is empty.")
	end

	player:addItem(20357, 1)
	player:setStorageValue(Storage.Quest.U10_37.TinderBoxQuestChyllfroest.Reward, currentTime + 72000)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "You have found a tinder box.")

	return true
end

tinderReward:uid(3263)
tinderReward:register()
