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
		{ id = "winterlight", name = "Winterlight Solstice", kind = "bar", rule = R.scheduler() },
		{ id = "winterlight_bonus", name = "Winterlight Bonus", kind = "bonus", rule = R.scheduler() },
		{ id = "orcsoberfest", name = "Orcsoberfest", kind = "bar", rule = R.scheduler() },
		{ id = "orcsoberfest_bonus", name = "Orcsoberfest Reward", kind = "bonus", rule = R.scheduler() },
		{ id = "bewitched", name = "Bewitched", kind = "bar", rule = R.scheduler() },
		{ id = "devovorga", name = "Rise of Devovorga", kind = "bar", rule = R.scheduler() },
		{ id = "last_creep_standing", name = "Last Creep Standing", kind = "bar", rule = R.scheduler() },
		{ id = "great_expedition", name = "The Great Expedition", kind = "bar", planned = true, rule = R.scheduler() },

		-- Mini World Changes: each is rolled by its own script at startup
		-- (data-global/scripts/world_changes/), as upstream does; Chyllfroest is "mwc_chyllfroest" in events.xml.

		-- -------------------------------------------------------------------------------------
		-- Not in events.xml: started at runtime, or a rule events.xml has no form for (both disabled)
		-- -------------------------------------------------------------------------------------
		{
			-- the Last Creep Standing world reward, started by events/last_creep_standing.lua when the world has won
			-- enough rounds: 20 % more respawn (Last Creep Standing) for 7 days (own default, video
			-- a video: "for a week"). The spawn rate reaches the spawns at the next server start.
			id = "last_creep_standing_bonus",
			name = "Kurik's Blessing",
			kind = "bonus",
			rule = R.manual(),
			rates = { spawn = 120 },
			display = disp("Last Creep Standing world reward: Kurik blessed the world with 20 % more respawn.", "#bb8fce", "#76448a", 6),
		},
		{
			-- events/pirates_death.lua: Smaralda south of the Thais lighthouse, spectral scum raids every 2 hours, the
			-- Ghost Captain's cave under Calcanea and the ghost ship (hand-mapped from the tibia-map-data minimap, floors 8
			-- and 11-14, built at activation). A Pirate's Death to Me: Friday -> Monday when the
			-- Friday is the 18th-23rd, not in March, September or October, only the 18th-20th in February and June (A
			-- Piece of Cake / Bewitched); "+5 days of rewards" (50 journeys: undead creatures give 10 % more experience).
			id = "pirates_death",
			name = "A Pirate's Death to Me",
			kind = "bar",
			-- Disabled by the owner 2026-12-16: the maps do not match Global well enough. Calendar only until fixed.
			planned = true,
			official = true,
			rule = R.weekdayInRange({ weekday = FRIDAY, fromDay = 18, toDay = 23, days = 3, except = { 3, 9, 10 }, toDayIn = { [2] = 20, [6] = 20 } }),
			rewardDays = 5,
			display = disp("World Task: help the Ghost Captain find his crew. Ask Smaralda south of the Thais lighthouse for a soul seeing, catch spectral scum in the towns and sail the netherworld with three others of your soul mark.", "#5d6d7e", "#2e4053", 7),
		},
		{
			-- events/nimmersatt.lua: the heist on Banor's Eye (Rascalio, the snowballs, the Lava Wall, the Dragon Brides,
			-- the reward chest). Nimmersatt's Lair: "occurs every 6 months"; the raid lasts until the wall
			-- falls. Own default: a 1-day window starting at a random time of its day, 180 days after the previous one.
			id = "nimmersatt",
			name = "Nimmersatt's Lair",
			kind = "raid",
			-- Disabled by the owner 2026-12-16: the maps do not match Global well enough. Calendar only until fixed.
			planned = true,
			rule = R.interval({ days = 180, duration = 1, randomTime = true }),
		},
	}
end
