-- Seasonal events: this system's own settings (lib/settings.lua) (no ConfigManager keys; extension-ready).
return {
	-- regenerate data/XML/events.xml (client Event Schedule) at every evaluation
	writeSchedule = true,
	-- nil = <CORE_DIRECTORY>/XML/events.xml
	scheduleFile = nil,
	-- the generated calendar covers the current month up to today + this many days
	scheduleHorizonDays = 60,
	-- per-event content files in ../events/, loaded in this order
	eventFiles = { "new_year", "first_dragon", "valentine", "masquerade", "bonus", "winterlight", "winterlight_percht", "full_moon", "hot_cuisine", "mini_world_changes", "lightbearer", "anniversary", "spring_into_life", "demons_lullaby", "colours_of_magic", "autumn_vintage", "bewitched", "orcsoberfest", "orcsoberfest_prizes", "orcsoberfest_hammer", "orcsoberfest_whack", "orcsoberfest_sausage", "orcsoberfest_race", "orcsoberfest_rewards", "orcsoberfest_porker", "orcsoberfest_schnitzel", "orcsoberfest_feast", "orcsoberfest_feeding", "devovorga", "last_creep_standing" },
	-- disabled 2026-12-16 (owner: maps do not match Global): "nimmersatt", "pirates_death"
}
