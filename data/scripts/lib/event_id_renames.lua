-- Fork only, one-time migration: eight events took the ids upstream gave
-- them (zimbadev/crystalserver#1212). A GM override (/event start|stop) saved under an old id (KV
-- eventscheduler.override.<old id>) moves to the new id at the first start of this build and the old
-- key is removed, so the work is done once. Runs as the scripts load, before EVENT_BOOT_COMMANDS and
-- before any event's onStartup. Player KV needs nothing: no player key carries one of these ids
-- (Cake already used "a_piece_of_cake", Hot Cuisine "hotcuisinequest", the others storages).
local renamed = {
	piece_of_cake = "a_piece_of_cake",
	first_dragon = "the_first_dragon",
	month_of_pranks = "april_month_of_pranks",
	cooking_month = "hot_cuisine",
	mwc_chyllfroest = "chyllfroest",
	bonus_xp_skill = "xp_skill_event",
	bonus_double_skill = "double_skill_event",
	bonus_rapid_respawn = "rapid_respawn",
}

local overrides = kv.scoped("eventscheduler"):scoped("override")
local now = os.time()
for old, new in pairs(renamed) do
	local value = overrides:get(old)
	if value ~= nil then
		overrides:remove(old)
		local event = EventsScheduler.getEvent(new)
		local result = "dropped"
		if type(value) ~= "table" or not event then
			result = "dropped (unreadable or unknown event)"
		elseif event.forced or event.stopped then
			result = "dropped (the new id has its own override)"
		elseif value.stop then
			-- a stop lasts until the event's own window ends, as /event stop does
			EventsScheduler.forceStop(new)
			result = "stopped"
		elseif (tonumber(value["end"]) or 0) > now then
			EventsScheduler.forceStart(new, tonumber(value["end"]) - now)
			result = "started until " .. os.date("%Y-%m-%d %H:%M", tonumber(value["end"]))
		else
			result = "dropped (expired)"
		end
		logger.info("[Event] id rename: GM override '{}' -> '{}': {}", old, new, result)
	end
end
