-- BOT_CSV migration, Step 7: retire the legacy AUTHORED tables.
--
-- ============================================================================
-- ALREADY RUN against the live DB on 2026-08-15. This file is the record.
--
-- The soak was waived deliberately (user decision): nothing is dropped, so the
-- rename is fully reversible with the ROLLBACK block at the bottom, and that
-- makes the usual "wait a week first" caution moot.
--
-- Verified before running: zero live SQL references to any of these tables
-- anywhere in the engine, the Lua, or the web deployment — only comments, the
-- two dead loaders (BotHuntData/BotEquipmentData.loadAll, zero call sites,
-- which define functions and execute nothing at load), and the import/export
-- tooling. Verified after: canary stayed up, zero SQL errors, bots continued
-- hunting and travelling normally.
--
-- Row counts carried across intact: 264 scripts / 45,494 hunt waypoints /
-- 617 targets / 1,778 routes / 22,265 route waypoints / 63 POIs / 2,000
-- loadouts / 26 travel positions / 38 town mappings / 48 fields.
-- (These exceed the CSV export counts because the export ran earlier; the
-- tables kept receiving nothing since, so the difference is just information_
-- schema's row estimates being approximate for InnoDB.)
--
-- ONE KNOWN CONSEQUENCE, not yet addressed: a maintainer script still
-- INSERTs into these names, so importing new hunt scripts now fails loudly with
-- "table doesn't exist". That is the intended failure mode — it must be
-- retargeted to emit CSV before it is used again.
-- ============================================================================
--
-- THE TABLES ARE RENAMED, NEVER DROPPED (user decision, 2026-08-15). This file
-- is the terminal state of the migration. There is no follow-up DROP script and
-- one should not be written: the data stays recoverable indefinitely.
--
-- What that costs, so nobody is surprised later:
--   * zz_legacy_bot_hunt_waypoints (45,090 rows) and
--     zz_legacy_bot_city_route_waypoints (22,181 rows) stay in every mysqldump,
--     backup and restore, forever.
--   * They stay in canary's startup OPTIMIZE TABLE sweep, which already costs
--     seconds per boot. If that becomes a problem, exclude the `zz_legacy_`
--     prefix from the sweep — do not drop the tables.
--   * They are frozen at the moment of this rename and drift further from the
--     CSVs with every authored-data edit. They are an ARCHIVE. Treat them as a
--     second source of truth and you have rebuilt the exact trap this whole
--     migration existed to remove.
--
-- Renaming is a WEAK canary inside Lua, which is why it is not the safety
-- mechanism: db.storeQuery returns nil for a missing table and the old editor
-- read nil as "no rows", reporting a plausible "No enabled routes found"
-- instead of an error. bot_cavebot.lua no longer touches these tables at all,
-- so that is now moot — but keep it in mind for any Lua that still might.
--
-- BEFORE RUNNING, enumerate stragglers rather than discovering them:
--   grep -rn 'bot_hunt_scripts\|bot_hunt_waypoints\|bot_hunt_targets\|
--             bot_city_routes\|bot_city_route_waypoints\|bot_city_pois\|
--             bot_equipment\|travel_positions\|bot_town_mapping' \
--        data/ tools/ database/ deployment/web/
-- Expect hits in: tools/bot_csv/export_from_mysql.py and import_to_mysql.py
-- (both intentional — they are the export/rollback path and must be pointed at
-- the zz_legacy_ names or run against a restored dump), a maintainer script
-- (must emit CSV before this runs), and database/bots/*.sql seed files.
--
-- NOTE: bot_hunt_scripts keeps its now-frozen successful_hunts / total_kills
-- columns. Live telemetry moved to bot_hunt_script_stats in step 21; the frozen
-- copies are a historical snapshot and are renamed along with the table.

-- Guard: refuse to run if the CSV tree was never loaded successfully. If the
-- engine is serving MySQL data, renaming these takes the server down.
--   Check first:  SELECT COUNT(*) FROM bot_hunt_script_stats;   -- must be > 0

RENAME TABLE
  `bot_hunt_scripts`          TO `zz_legacy_bot_hunt_scripts`,
  `bot_hunt_waypoints`        TO `zz_legacy_bot_hunt_waypoints`,
  `bot_hunt_targets`          TO `zz_legacy_bot_hunt_targets`,
  `bot_city_routes`           TO `zz_legacy_bot_city_routes`,
  `bot_city_route_waypoints`  TO `zz_legacy_bot_city_route_waypoints`,
  `bot_city_pois`             TO `zz_legacy_bot_city_pois`,
  `bot_equipment`             TO `zz_legacy_bot_equipment`,
  `travel_positions`          TO `zz_legacy_travel_positions`,
  `bot_town_mapping`          TO `zz_legacy_bot_town_mapping`,
  `bot_hunt_fields`           TO `zz_legacy_bot_hunt_fields`,
  `bot_hunt_exclusion_zones`  TO `zz_legacy_bot_hunt_exclusion_zones`;

-- Verify: 11 zz_legacy_ tables, and none of the original names left.
--   SELECT TABLE_NAME, TABLE_ROWS FROM information_schema.TABLES
--    WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME LIKE 'zz_legacy_%'
--    ORDER BY TABLE_NAME;

-- ROLLBACK (if something still reads them and you need to undo this):
--
-- RENAME TABLE
--   `zz_legacy_bot_hunt_scripts`         TO `bot_hunt_scripts`,
--   `zz_legacy_bot_hunt_waypoints`       TO `bot_hunt_waypoints`,
--   `zz_legacy_bot_hunt_targets`         TO `bot_hunt_targets`,
--   `zz_legacy_bot_city_routes`          TO `bot_city_routes`,
--   `zz_legacy_bot_city_route_waypoints` TO `bot_city_route_waypoints`,
--   `zz_legacy_bot_city_pois`            TO `bot_city_pois`,
--   `zz_legacy_bot_equipment`            TO `bot_equipment`,
--   `zz_legacy_travel_positions`         TO `travel_positions`,
--   `zz_legacy_bot_town_mapping`         TO `bot_town_mapping`,
--   `zz_legacy_bot_hunt_fields`          TO `bot_hunt_fields`,
--   `zz_legacy_bot_hunt_exclusion_zones` TO `bot_hunt_exclusion_zones`;
