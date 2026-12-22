--[[
	Seasonal events: the calendar of events (PURE data, no game API).

	Returns function(Calendar) -> list of definitions. Behaviour (NPCs, waves, overlays, hooks)
	is attached by the event files in ../events/ through Seasonal.content(id, {...}).

	WHEN: every event with a date rule has its window in data/XML/events.xml (same id), read by
	the server's EventsScheduler (rule = R.scheduler()). Only the daily Mini World Change rolls,
	Kurik's Blessing (started at runtime) and the two disabled events keep a rule here.
	An event the port has moved out (its own script asks EventsScheduler) is no longer listed.

	Fields
	  id          stable key; also the KV key in scope `seasonal` (C++ bots read it, never rename)
	  name        display name (client calendar, /event list)
	  kind        "bar" (world quest / task), "season" (month-long holiday), "bonus" (rates),
	              "mwc" (mini world change, daily roll), "raid"
	  rule        a Calendar.rules.* rule
	  rewardDays  days after the end during which rewards/aftermath stay valid (rewardUntil)
	  external    true = an existing datapack script does the work; the window is metadata
	              only (display, bots, /event list). No hooks ever run for it; `/event start|stop`
	              forces the window, which the script reads through Seasonal.isActive.
	  planned     true = calendar only, nothing drives it yet: never active, not in the client
	              calendar. Kept so the golden test covers the whole official schedule and a
	              later phase only has to flip the flag.
	  official true = listed as a bar on the official the official site Event Schedule (golden test)
	  rates       { exp, skill, loot, bossloot, spawn } percent, applied while active
	  display     client calendar (data/XML/events.xml): description, colors, priority
	              (higher wins the 4-per-day cap), seasonal (isseasonal=1 day icon)

	Windows: "A -> B" = from the server save of A to the server save of B, the official notation.
	Externals mirror their script's own active days, except where the official calendar lists
	the event (A Piece of Cake), where the official window wins.
]]

return function(Calendar)
	local R = Calendar.rules
	local FRIDAY = Calendar.FRIDAY

	local function disp(description, light, dark, priority, seasonal)
		return { description = description, colorlight = light, colordark = dark, priority = priority, seasonal = seasonal and true or false }
	end

	return {
		-- -------------------------------------------------------------------------------------
		-- Dates, rates, reward days and the client calendar text: data/XML/events.xml (by id)
		-- -------------------------------------------------------------------------------------
		{ id = "new_year", name = "New Year", kind = "season", rule = R.scheduler() },
		{ id = "anniversary", name = "Tibia Anniversary", kind = "season", rule = R.scheduler() },
		{ id = "colours_of_magic", name = "The Colours of Magic", kind = "bar", rule = R.scheduler() },
		{ id = "spring_into_life", name = "Spring into Life", kind = "bar", rule = R.scheduler() },
		{ id = "demons_lullaby", name = "Demon's Lullaby", kind = "bar", rule = R.scheduler() },
		{ id = "autumn_vintage", name = "Annual Autumn Vintage", kind = "bar", rule = R.scheduler() },
		{ id = "lightbearer", name = "The Lightbearer", kind = "bar", rule = R.scheduler() },
		{ id = "bewitched", name = "Bewitched", kind = "bar", rule = R.scheduler() },
		{ id = "great_expedition", name = "The Great Expedition", kind = "bar", planned = true, rule = R.scheduler() },

		-- Mini World Changes: each is rolled by its own script at startup
		-- (data-global/scripts/world_changes/), as upstream does; Chyllfroest is "mwc_chyllfroest" in events.xml.
	}
end
