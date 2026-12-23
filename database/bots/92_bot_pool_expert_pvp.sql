-- ============================================================================
-- 92_bot_pool_expert_pvp.sql -- UPGRADE ONLY: an existing v2026.12.18 database -> this tree.
-- ----------------------------------------------------------------------------
-- A fresh install never runs it (it is not in import.sh): schema.sql + crystal_bots.sql
-- already create all of this. The release / ci-beta SQL zip's upgrade.sh runs it after the
-- import.sh files added since your release. Safe to run more than once.
--
-- 1. bot_pool_retired: bots retired by a smaller botPoolSize (kept, never loaded). The server
--    also creates it at startup (data/scripts/lib/bot_pool.lua).
-- 2. player_kills.weight: Expert PvP frag weights. Same change as data/migrations/71.lua.
-- 3. db_version 71, as a fresh schema.sql seeds it (the server then skips migration 71).
-- ============================================================================

CREATE TABLE IF NOT EXISTS `bot_pool_retired` (
  `player_id` INT NOT NULL,
  `world_id` INT UNSIGNED NOT NULL DEFAULT 1,
  `retired_at` BIGINT NOT NULL DEFAULT 0,
  PRIMARY KEY (`player_id`),
  CONSTRAINT `bot_pool_retired_fk` FOREIGN KEY (`player_id`)
    REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

SET @has_weight := (SELECT COUNT(*) FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'player_kills' AND COLUMN_NAME = 'weight');
SET @sql := IF(@has_weight = 0,
  'ALTER TABLE `player_kills` ADD COLUMN `weight` smallint(5) UNSIGNED NOT NULL DEFAULT ''100''',
  'DO 0');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

UPDATE `server_config` SET `value` = '71'
  WHERE `config` = 'db_version' AND CAST(`value` AS UNSIGNED) < 71;
