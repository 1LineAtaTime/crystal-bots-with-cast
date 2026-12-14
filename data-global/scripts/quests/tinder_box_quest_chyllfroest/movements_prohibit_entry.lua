-- The Chyllfroest Mini World Change window: the seasonal calendar's `mwc_chyllfroest` (Apr 1 ->
-- May 1, server save to server save) when it is loaded, else the old calendar-day check.
local function chyllfroestOpen()
	if Seasonal then
		return Seasonal.isActive("mwc_chyllfroest")
	end
	local currentDate = os.date("*t")
	return not (currentDate.month < 4 or currentDate.month > 5 or (currentDate.month == 5 and currentDate.day > 1))
end

local movements_prohibit_entry = MoveEvent()

function movements_prohibit_entry.onStepIn(creature, item, position, fromPosition)
	local player = creature:getPlayer()
	if not player then
		return false
	end

	if not chyllfroestOpen() then
		player:teleportTo(Position(32063, 31091, 7))
		player:getPosition():sendMagicEffect(CONST_ME_TELEPORT)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "You cannot pass here outside the period from April 1st to May 1st.")
		return true
	end

	return true
end

movements_prohibit_entry:type("stepin")
movements_prohibit_entry:aid(50000)
movements_prohibit_entry:register()
