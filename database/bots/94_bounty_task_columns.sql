-- ============================================================================
-- 94_bounty_task_columns.sql -- UPGRADE ONLY: an existing v2026.12.18 database -> this tree.
-- ----------------------------------------------------------------------------
-- A fresh install never runs it (it is not in import.sh): schema.sql already has these columns.
-- Safe to run more than once.
--
-- 1. player_bounty_tasks: reroll tokens reach 255 and talisman levels 180, more than a signed
--    tinyint holds (127). Same change as data/migrations/72.lua.
-- 2. db_version 72, as a fresh schema.sql seeds it (the server then skips migration 72). Only a
--    database at 71 is moved, so no other migration is skipped.
-- ============================================================================

ALTER TABLE `player_bounty_tasks`
  MODIFY `reroll_tokens` tinyint UNSIGNED NOT NULL DEFAULT 0,
  MODIFY `talisman_damage_level` tinyint UNSIGNED NOT NULL DEFAULT 0,
  MODIFY `talisman_lifeleech_level` tinyint UNSIGNED NOT NULL DEFAULT 0,
  MODIFY `talisman_loot_level` tinyint UNSIGNED NOT NULL DEFAULT 0,
  MODIFY `talisman_bestiary_level` tinyint UNSIGNED NOT NULL DEFAULT 0;

UPDATE `server_config` SET `value` = '72' WHERE `config` = 'db_version' AND `value` = '71';
