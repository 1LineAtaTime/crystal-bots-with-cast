-- BOT_CSV migration, Step 4: split GENERATED telemetry out of the AUTHORED
-- bot_hunt_scripts table.
--
-- bot_hunt_scripts is authored data and moved to data/bot/authored/hunt_scripts.csv.
-- successful_hunts / total_kills are counters the engine writes at runtime, so they
-- stay in MySQL. The old columns are deliberately LEFT IN PLACE (frozen, no longer
-- written) so this step is reversible on its own; they are dropped with the rest of
-- the legacy tables in the final decommission step, after a soak.
--
-- Idempotent: safe to re-run.

CREATE TABLE IF NOT EXISTS `bot_hunt_script_stats` (
  `script_id` INT UNSIGNED NOT NULL,
  `successful_hunts` INT UNSIGNED NOT NULL DEFAULT 0,
  `total_kills` INT UNSIGNED NOT NULL DEFAULT 0,
  `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `world_id` INT UNSIGNED NOT NULL DEFAULT 1, -- Crystal: per-world counters
  PRIMARY KEY (`world_id`, `script_id`)
) ENGINE=InnoDB;

INSERT IGNORE INTO `bot_hunt_script_stats` (`script_id`, `successful_hunts`, `total_kills`)
  SELECT `id`, `successful_hunts`, `total_kills` FROM `bot_hunt_scripts`;

-- Verify: both SELECTs must return identical totals.
--   SELECT SUM(successful_hunts), SUM(total_kills) FROM bot_hunt_script_stats;
--   SELECT SUM(successful_hunts), SUM(total_kills) FROM bot_hunt_scripts;
