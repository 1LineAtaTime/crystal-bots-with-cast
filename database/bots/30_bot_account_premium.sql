-- The bot account must be premium: premium spells (exori san, exevo mas san, ...) and premium areas
-- check Player::isPremium(), which on both cores reads accounts.lastday (the premium END time) only.
-- 01_accounts.sql ships premdays = 99999 with lastday = 2026-02-18, which has already passed: on a
-- fresh import the bots are NOT premium, every premium spell fails silently (no client to show the
-- cancel message) and the engine falls back to free spells / auto-attack. Canary's migration 35
-- converted premdays into lastday on old databases; a fresh schema.sql starts past it, and Crystal
-- has no such migration. Run after 01_accounts.sql (import.sh does). Idempotent: only an account
-- whose premium already ended is moved, and premdays stays the source of the length.

UPDATE `accounts`
   SET `lastday` = LEAST(UNIX_TIMESTAMP() + `premdays` * 86400, 4102444800) -- 2100-01-01; the column is INT UNSIGNED
 WHERE `id` = 65000 AND `premdays` > 0 AND `lastday` <= UNIX_TIMESTAMP();

-- Verify: SELECT id, premdays, FROM_UNIXTIME(lastday) FROM accounts WHERE id = 65000;
