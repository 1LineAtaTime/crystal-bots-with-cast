--[[
	Seasonal events: the calendar of events (PURE data, no game API).

	Returns function(Calendar) -> list of definitions. Behaviour (NPCs, waves, overlays, hooks)
	is attached by the event files in ../events/ through Seasonal.content(id, {...}); this file
	only says WHEN, so the golden test can load it with a plain Lua interpreter.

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
		-- External: Crystal's working seasonal scripts (behaviour untouched)
		-- -------------------------------------------------------------------------------------
		{
			id = "piece_of_cake",
			name = "A Piece of Cake",
			kind = "bar",
			external = true,
			official = true,
			rule = R.fixed({ "02-21", "02-26" }),
			rewardDays = 7,
			display = disp("World Quest: Cake Golems raid the cities. Deliver sweet substances, lure golems into the extraction machines and eat the cake on Cake Keep Isle.", "#d77b9b", "#8a4560", 8),
		},
		{
			id = "christmas",
			name = "Christmas",
			kind = "season",
			external = true,
			-- christmas.lua: Santa + Messengers Dec 12..31, Grynch Clan raids Dec 20..28
			rule = R.fixed({ "12-12", "01-01" }),
			display = disp("Santa Claus and his messengers visit the major cities. Grynch Clan goblins raid the cities from Dec 20 to Dec 28.", "#c0392b", "#7b241c", 4, true),
		},
		{
			id = "halloween",
			name = "Halloween",
			kind = "season",
			external = true,
			-- halloween.lua: Oct 31 (Hare) .. Nov 3 (Mutated Pumpkin every 4 h)
			rule = R.fixed({ "10-31", "11-04" }),
			display = disp("The Halloween Hare and the Mutated Pumpkin west of Darashia.", "#e67e22", "#9a5216", 4, true),
		},
		{
			id = "month_of_pranks",
			name = "Month of Pranks",
			kind = "season",
			external = true,
			-- april_month_of_pranks.lua: Undead Jester raids Apr 1..15
			rule = R.fixed({ "04-01", "04-16" }),
			display = disp("Undead Jesters haunt the cities from Apr 1 to Apr 15.", "#8e44ad", "#5b2c6f", 4, true),
		},
		{
			id = "flower_month",
			name = "Flower Month",
			kind = "season",
			external = true,
			-- flower_month.lua: Rosemarie + dryad waves in June
			rule = R.fixed({ "06-01", "07-01" }),
			display = disp("Rosemarie visits Tiquanda and dryads raid the forests.", "#e84393", "#93285d", 4, true),
		},

		-- -------------------------------------------------------------------------------------
		-- Driven by Seasonal
		-- -------------------------------------------------------------------------------------
		{
			id = "new_year",
			name = "New Year",
			kind = "season",
			rule = R.fixed({ "12-31", "01-04" }),
			display = disp("Happy New Year! Fireworks over the temples.", "#f1c40f", "#9a7d0a", 2, true),
		},
		{
			-- events/anniversary.lua: Old Rags -> the sewing table in Thais -> one hour of party time
			-- (Piñata Dragons around Thais, +15 % experience); Kendra ferries to Vigintia/Nostalgia.
			-- Tibia Anniversary: January 7th -> 10th (the old row said 12-01 -> 01-08).
			id = "anniversary",
			name = "Tibia Anniversary",
			kind = "season",
			rule = R.fixed({ "01-07", "01-10" }),
			display = disp("Tibia's birthday: stuff the cuddly dragons on the sewing table in Thais with old rags for a party with Piñata Dragons and +15 % experience. Kendra ferries you to Vigintia and Nostalgia.", "#ff9ff3", "#a3527e", 3, true),
		},
		{
			id = "first_dragon",
			name = "The First Dragon",
			kind = "bar",
			official = true,
			rule = R.fixed({ "01-14", "02-12" }),
			display = disp("World Quest: Tamoril in Yalahar sends you after the four Archfoes and the First Dragon. The quest can only be started now.", "#a93226", "#641e16", 8),
		},
		{
			id = "valentine",
			name = "Valentine's Day",
			kind = "season",
			rule = R.fixed({ "02-14", "02-15" }),
			display = disp("Valentina sells cakes, cards, roses and Heart Backpacks in Greenshore.", "#ff6b81", "#a33f4f", 3, true),
		},
		{
			id = "masquerade",
			name = "Masquerade Days",
			kind = "season",
			rule = R.fixed({ "02-01", "03-01" }),
			display = disp("Carnival: Stan sells costume bags in Venore.", "#9b59b6", "#5e3370", 2, true),
		},
		{
			id = "double_daily_reward",
			name = "Double Daily Reward",
			kind = "season",
			rule = R.fixed({ "03-01", "04-01" }),
			-- Double Daily Reward Events: every Daily Reward System reward doubled,
			-- once a year, March 1 -> 31 (2023-2025). The KV multiplier is read by DailyRewards
			-- (item / rune / potion counts, prey wildcards, XP boost minutes) for the claim and
			-- the reward wall.
			rates = { dailyReward = 200 },
			display = disp("Every daily reward is doubled this month.", "#27ae60", "#196f3d", 3, true),
		},
		{
			-- events/colours_of_magic.lua: envelopes with red / yellow / blue powder; mark yourself, mix with
			-- another colour to join the orange, green or violet wizard. The colour with the most followers
			-- rewards the world for a week. The Colours of Magic: March and September 15th -> 23rd.
			id = "colours_of_magic",
			name = "The Colours of Magic",
			kind = "bar",
			official = true,
			rule = R.fixed({ { "03-15", "03-23" }, { "09-15", "09-23" } }),
			rewardDays = 7,
			display = disp("The Colours of Magic: creatures carry envelopes of coloured powder. Mark yourself, mix your colour with another player's and join the orange, green or violet wizard. The winning colour rewards the world for a week.", "#8e44ad", "#5b2c6f", 8),
		},
		{
			-- events/spring_into_life.lua: 70 hidden nests (5 per town) give Surprise Nests once per
			-- year, chickens / rabbits / silver rabbits drop coloured eggs, Dragon Hatchlings +25 %
			-- experience. Spring into Life: April 16th -> 23rd.
			id = "spring_into_life",
			name = "Spring into Life",
			kind = "bar",
			official = true,
			rule = R.fixed({ "04-16", "04-23" }),
			display = disp("Spring into Life: five hidden nests wait in every town, rabbits and chickens carry coloured eggs, and Dragon Hatchlings give 25 % more experience.", "#a3e048", "#5b8a1e", 6),
		},
		{
			-- events/demons_lullaby.lua: the Demon Mother in the Jakundaf Desert hands out Demon Infants;
			-- 6 wishes -> a pleased infant -> a doll; 500 returned -> +50 % experience until May 21.
			-- Demon's Lullaby: May 7th -> 14th (+7 days of rewards).
			id = "demons_lullaby",
			name = "Demon's Lullaby",
			kind = "bar",
			official = true,
			rule = R.fixed({ "05-07", "05-14" }),
			rewardDays = 7,
			display = disp("World Quest: the Demon Mother in the Jakundaf Desert needs babysitters. Fulfil six wishes of a Demon Infant and bring it back pleased. 500 pleased babies: +50 % experience for a week.", "#c0392b", "#78281f", 8),
		},
		{
			-- events/autumn_vintage.lua: Bunches of Winterberries, Emilie in Thais and the Winterberry
			-- cellar: fill the vat, tread it, sugar / water / berrypests. 40 loads -> potions +33 % for a week.
			-- Annual Autumn Vintage: October 1st -> 8th and 17th -> 24th.
			id = "autumn_vintage",
			name = "Annual Autumn Vintage",
			kind = "bar",
			official = true,
			rule = R.fixed({ { "10-01", "10-08" }, { "10-17", "10-24" } }),
			rewardDays = 7,
			display = disp("World Quest: the Combined Magical Winterberry Society needs you. Bring winterberries to Emilie in Thais and tread them in the cellar. 40 loads: health and mana potions +33 % for a week.", "#b9770e", "#7e5109", 8),
		},
		{
			id = "cooking_month",
			name = "Hot Cuisine",
			kind = "season",
			rule = R.fixed({ "08-01", "09-01" }),
			display = disp("Jean Pierre is at home near the Blue Djinn Fortress and teaches the Hot Cuisine recipes.", "#d35400", "#873600", 3, true),
		},
		{
			-- events/lightbearer.lua: ten basins burn 180 min each, a torch resets one; one going out fails
			-- the world. Rewards (reward room, leech, party exp) until the Nov 30 server save.
			id = "lightbearer",
			name = "The Lightbearer",
			kind = "bar",
			official = true,
			rule = R.fixed({ "11-11", "11-15" }),
			rewardDays = 15,
			display = disp("World Quest: Lucius in Yalahar hands out magical torches. Keep all ten Lightbringer's Basins burning for four days, or darkness breaks through.", "#f39c12", "#b9770e", 8),
		},
		{
			id = "full_moon",
			name = "Full Moon",
			kind = "bar",
			official = true,
			rule = R.monthly({ from = 12, to = 15 }),
			display = disp("Full moon on Grimvale: werecreatures roam and Feroxa may rise.", "#5d6d7e", "#34495e", 5),
		},
		{
			id = "winterlight",
			name = "Winterlight Solstice",
			kind = "bar",
			official = true,
			rule = R.fixed({ "12-22", "01-10" }),
			rewardDays = 7,
			display = disp("World Quest: Percht Island is reachable near Svargrond. Craft a Percht disguise and face the Percht Queen.", "#5dade2", "#2e86c1", 8),
		},
		{
			-- the Winterlight world reward (cannot fail): from the Jan 10 server save, one week of
			-- 2x respawn (rates) and 2x HP/mana regeneration (events/winterlight.lua)
			id = "winterlight_bonus",
			name = "Winterlight Bonus",
			kind = "bonus",
			rule = R.fixed({ "01-10", "01-17" }),
			rates = { spawn = 200 },
			display = disp("Winterlight Solstice world reward: double respawn and double health and mana regeneration.", "#85c1e9", "#2874a6", 7),
		},

		-- Bonus weekends: announced by CipSoft, no rule. Operators edit these lists.
		{
			id = "bonus_xp_skill",
			name = "XP/Skill Event",
			kind = "bonus",
			official = true,
			rule = R.dates({
				{ "2026-12-23", "2026-12-28" },
			}),
			rates = { exp = 200, skill = 200 },
			display = disp("Double experience and skill progression.", "#f39c12", "#b9770e", 9),
		},
		{
			id = "bonus_rapid_respawn",
			name = "Rapid Respawn",
			kind = "bonus",
			official = true,
			rule = R.dates({
				{ "2026-12-04", "2026-12-07" },
			}),
			rates = { spawn = 500 },
			display = disp("Creatures respawn five times faster.", "#16a085", "#0e6655", 9),
		},
		{
			id = "bonus_double_loot",
			name = "Double Loot",
			kind = "bonus",
			rule = R.dates({}),
			rates = { loot = 200 },
			display = disp("Creatures drop twice the loot.", "#b7950b", "#7d6608", 9),
		},

		-- Mini world changes: rolled once per event day at its server save, persisted (a restart
		-- that is not a server save keeps the same set). The content is Crystal's
		-- (data-global/scripts/world_changes/*.lua and events/mini_world_changes.lua); each script
		-- asks Seasonal.isActive(id) at boot. Chances: Mini World Changes statistics
		-- (World Board checks; after the 2015 update 33 checks, before it 465 checks).
		--   Thawing          93/465 (20 %), not seen after 2015
		--   Oriental Trader  6/33 (18 %), 69/465 (15 %)
		--   Fury Gates       11/33 (33 %), 160/465 (34 %)
		--   Nightmare Isles  33/33 (100 %)
		--   Stampede         5/33 (15 %), 57/465 (12 %)
		--   Their Master's Voice is a player-driven World Change in Tibia; Crystal has no
		--   progress mechanic for it, so its old 20 % stand-in roll is kept.
		{ id = "mwc_thawing", name = "Thawing", kind = "mwc", rule = R.dailyChance({ pct = 20 }) },
		{ id = "mwc_oriental_trader", name = "Oriental Trader", kind = "mwc", rule = R.dailyChance({ pct = 18 }) },
		{ id = "mwc_fury_gates", name = "Fury Gates", kind = "mwc", rule = R.dailyChance({ pct = 33 }) },
		{ id = "mwc_nightmare_isles", name = "Nightmare Isles", kind = "mwc", rule = R.dailyChance({ pct = 100 }) },
		{ id = "mwc_stampede", name = "Stampede", kind = "mwc", rule = R.dailyChance({ pct = 15 }) },
		{ id = "mwc_their_masters_voice", name = "Their Master's Voice", kind = "mwc", rule = R.dailyChance({ pct = 20 }) },
		-- Chyllfroest: not a roll, the area is open from the Apr 1 to the May 1 server save
		-- (Chyllfroest Mini World Change: April 1st-May 1st). Crystal's Tinder Box
		-- quest scripts gate on it (external: their own scripts do the work).
		{ id = "mwc_chyllfroest", name = "Chyllfroest", kind = "mwc", external = true, rule = R.fixed({ "04-01", "05-01" }) },

		-- -------------------------------------------------------------------------------------
		-- Planned: calendar only (later phases). Never active, not shown in the client.
		-- -------------------------------------------------------------------------------------
		{
			-- events/orcsoberfest.lua: Orcsoberfest Island (LuN's map as an overlay on Percht Island's
			-- coordinates), the tent teleport south of Thais, Xaver. Orcsoberfest: from the
			-- second Friday until the third Friday of March and October.
			id = "orcsoberfest",
			name = "Orcsoberfest",
			kind = "bar",
			official = true,
			rule = R.nthWeekday({ months = { 3, 10 }, n = 2, weekday = FRIDAY, toN = 3 }),
			display = disp("World Quest: a tent south of Thais leads to Orcsoberfest Island. Celebrate with the orgers, play their games and earn festive points.", "#d4ac0d", "#9a7d0a", 8),
		},
		{
			-- the Orcsoberfest world reward (the official Orcsoberfest quest details: "the weekend following the
			-- event, from server save on Friday until server save on Monday"): +50 % experience from
			-- creatures of the Demon bestiary class (events/orcsoberfest.lua)
			id = "orcsoberfest_bonus",
			name = "Orcsoberfest Reward",
			kind = "bonus",
			rule = R.nthWeekday({ months = { 3, 10 }, n = 3, weekday = FRIDAY, days = 3 }),
			display = disp("Orcsoberfest world reward: creatures of the demon class give 50% more experience.", "#f7dc6f", "#b7950b", 7),
		},
		{
			-- events/bewitched.lua: the witches' cauldron under the Green Claw Swamp, Minzy, 8-hour phases
			-- of 200 ingredients, Bane Bringer raids. Every phase filled -> 50 % more experience for 10 days.
			-- Bewitched: June 21st -> 25th.
			id = "bewitched",
			name = "Bewitched",
			kind = "bar",
			official = true,
			rule = R.fixed({ "06-21", "06-25" }),
			rewardDays = 10,
			display = disp("World Quest: help the swamp witches brew against the bane-bringers. Bring the ingredient of each 8-hour phase to the cauldron under the Green Claw Swamp. Success: 50 % more experience for 10 days.", "#1e8449", "#145a32", 8),
		},
		{
			-- events/devovorga.lua: Devovorga's lair under Vengoth, A Beautiful Girl, the five incarnation portals (a
			-- boot-only overlay from Wangsta's 9.6 map), the three stages, the reward room. the official data "Rise of
			-- Devovorga": September 1st -> 7th, rewards (+50 % regeneration, +15 % experience from extra-dimensional
			-- creatures, the reward room) until the end of September.
			id = "devovorga",
			name = "Rise of Devovorga",
			kind = "bar",
			official = true,
			rule = R.fixed({ "09-01", "09-07" }),
			rewardDays = 23,
			display = disp("World Quest: Devovorga stirs deep under Vengoth. Wake her, slay her five incarnations behind the portals all over the world, then destroy her cocoon and Devovorga herself.", "#6c3483", "#4a235a", 8),
		},
		{ id = "great_expedition", name = "The Great Expedition", kind = "bar", planned = true, official = true, rule = R.fixed({ "08-05", "08-12" }), rewardDays = 7 },
		{
			-- events/last_creep_standing.lua: Casper north of Darashia, a round every 4 hours (announced 15 minutes
			-- before), Kurik's illusionist stage (floor 11, hand-mapped from the tibia-map-data minimap, built at
			-- activation), eight cycles, the reward room. Last Creep Standing: the 20th to the 25th of every
			-- month except March, September and October. The world reward is last_creep_standing_bonus.
			id = "last_creep_standing",
			name = "Last Creep Standing",
			kind = "bar",
			official = true,
			rule = R.monthly({ from = 20, to = 25, except = { 3, 9, 10 } }),
			display = disp("World Task: Kurik's challenge north of Darashia. Ask Casper for a shapechanger and stand on his carpet: every four hours the Darashian journey begins. Win enough rounds and Kurik blesses the world with faster respawn.", "#a569bd", "#6c3483", 6),
		},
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
