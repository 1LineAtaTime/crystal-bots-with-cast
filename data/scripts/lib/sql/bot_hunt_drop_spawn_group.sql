-- ============================================================================
-- bot_hunt_drop_spawn_group.sql  —  Drop the now-redundant spawn_group column
-- ----------------------------------------------------------------------------
-- ⚠️ COUPLED CHANGE — DEPLOY-ORDER MATTERS. Run this ONLY together with the engine
-- build that derives the reservation key from LOWER(name) instead of reading the
-- column (bot_engine.cpp loadHuntData + bot_hunting_data.lua _loadScripts, this
-- branch). The OLD running .so SELECTs `spawn_group`; dropping the column before
-- the new .so is live makes loadHuntData() fail and ALL bots stop hunting.
--
-- Correct order:
--   1. Run bot_hunt_dedup.sql first (one row per physical spawn; LOWER(name) is now unique).
--   2. Deploy the new libbot_engine.so + bot_hunting_data.lua (push+pull, build bot_engine
--      target, rm+cp .so, /cavebot reload).  Verify hunts assign normally.
--   3. THEN run this file.
--
-- Rollback: re-add the column and backfill from name, then redeploy the OLD .so:
--   ALTER TABLE bot_hunt_scripts ADD COLUMN spawn_group VARCHAR(128) DEFAULT NULL AFTER script_type;
--   UPDATE bot_hunt_scripts SET spawn_group = LOWER(name);
-- ============================================================================

-- Safety: do not drop while any surviving rows still share a reservation key.
-- If this returns rows, resolve them (they'd collide once spawn_group is gone).
SELECT LOWER(name) AS reservation_key, COUNT(*) n, GROUP_CONCAT(id) ids
FROM bot_hunt_scripts GROUP BY LOWER(name) HAVING COUNT(*) > 1;

ALTER TABLE bot_hunt_scripts DROP COLUMN spawn_group;
