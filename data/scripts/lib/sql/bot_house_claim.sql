-- ============================================================================
-- bot_house_claim.sql — schema for the player-facing house takeover feature
-- (`/cavebot house "<Name>" owner | sub-owner`) and the BotHouseReclaim
-- globalevent. See data/scripts/lib/bot_house_claim.lua.
--
-- NOTE: the Lua side calls these same CREATE TABLE IF NOT EXISTS statements at
-- runtime (BotHouseClaim.ensureSchema), so applying this file by hand is
-- OPTIONAL — it exists as the canonical schema reference. Additive + idempotent;
-- safe to run against the live DB.
--
--   bot_house_origin        one row per house EVER claimed from a bot. Permanent
--                           (never deleted) — records the rightful bot owner so
--                           a vacated house can be returned to it.
--   bot_house_origin_items  the bot's original movable-item layout (per tile,
--                           with stack order `seq`) for verbatim restore.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `bot_house_origin` (
	`house_id` INT NOT NULL,
	`world_id` INT UNSIGNED NOT NULL DEFAULT 1, -- Crystal: house ids repeat per world
	`bot_guid` INT NOT NULL,
	`created_at` INT NOT NULL DEFAULT 0,
	PRIMARY KEY (`house_id`, `world_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb3;

CREATE TABLE IF NOT EXISTS `bot_house_origin_items` (
	`id` INT NOT NULL AUTO_INCREMENT,
	`house_id` INT NOT NULL,
	`world_id` INT UNSIGNED NOT NULL DEFAULT 1,
	`pos_x` INT NOT NULL,
	`pos_y` INT NOT NULL,
	`pos_z` INT NOT NULL,
	`item_id` INT NOT NULL,
	`count` INT NOT NULL DEFAULT 1,
	`seq` INT NOT NULL DEFAULT 0,
	PRIMARY KEY (`id`),
	KEY `house_id_index` (`house_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb3;
