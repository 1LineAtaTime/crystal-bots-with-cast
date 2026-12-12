-- Crystal Server: outfit / mount ownership lives in `player_outfits`, `player_mounts` and
-- `players.currentmount`, not in Canary's reserved storage ranges. 03_player_storage.sql (shared
-- with Canary) seeds the Canary format:
--   10001001..10001500  one outfit per row, value = (lookType << 16) | addons
--   10002001..10002010  mount ownership bitmask, bit b of key k = mount ((k - 10002001) * 31 + b + 1)
--   10002011            the currently selected mount id
-- This file converts those rows into Crystal's tables and then deletes them: Crystal's
-- Player::addStorageValue does not know the ranges and logs "Unknown reserved key" for each row on
-- every login (about 140 lines per bot). The runtime identity reroll (bot_manager.lua) reads
-- whichever format the database has.
--
-- Run after 03_player_storage.sql and BEFORE THE FIRST SERVER START (import.sh does). Crystal's
-- first boot runs its game migrations, which load and SAVE every player: the reserved-range rows
-- are not kept in memory, so that save deletes them from player_storage and writes empty
-- player_outfits / player_mounts. Running this file afterwards converts nothing. Idempotent.

INSERT IGNORE INTO `player_outfits` (`player_id`, `outfit_id`, `addons`)
SELECT `player_id`, FLOOR(`value` / 65536), (`value` MOD 65536) & 3
  FROM `player_storage`
 WHERE `key` BETWEEN 10001001 AND 10001500 AND `value` > 0;

INSERT IGNORE INTO `player_mounts` (`player_id`, `mount_id`)
WITH RECURSIVE `bits` (`b`) AS (SELECT 0 UNION ALL SELECT `b` + 1 FROM `bits` WHERE `b` < 30)
SELECT `ps`.`player_id`, (`ps`.`key` - 10002001) * 31 + `bits`.`b` + 1
  FROM `player_storage` `ps`
  JOIN `bits` ON ((`ps`.`value` >> `bits`.`b`) & 1) = 1
 WHERE `ps`.`key` BETWEEN 10002001 AND 10002010 AND `ps`.`value` > 0;

UPDATE `players` `p`
  JOIN `player_storage` `ps` ON `ps`.`player_id` = `p`.`id` AND `ps`.`key` = 10002011
   SET `p`.`currentmount` = `ps`.`value`
 WHERE `ps`.`value` > 0;

DELETE FROM `player_storage` WHERE `key` BETWEEN 10001000 AND 10002011;

-- Verify (bot account): 124 outfits and 235 mounts per bot, one current mount each.
--   SELECT COUNT(*) / COUNT(DISTINCT player_id) FROM player_outfits;
--   SELECT COUNT(*) / COUNT(DISTINCT player_id) FROM player_mounts;
--   SELECT COUNT(*) FROM players WHERE account_id = 65000 AND currentmount > 0;
