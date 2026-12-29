-- ============================================================================
-- 95_bot_account_password.sql -- UPGRADE ONLY: an existing v2026.12.18 database -> this tree.
-- ----------------------------------------------------------------------------
-- A fresh install never runs it (it is not in import.sh): crystal_bots.sql already does this.
-- Safe to run more than once.
--
-- Account 65000 (bot@localhost) was published with the password "god", so anyone could log in to it on a
-- server that kept it. '*' is not a password hash: no password matches it. The server loads the bots
-- without a login, so they are not affected. A password that the owner chose is kept.
-- ============================================================================

UPDATE `accounts` SET `password` = '*' WHERE `id` = 65000 AND `password` IN (SHA1('god'), SHA1('botaccount'));
