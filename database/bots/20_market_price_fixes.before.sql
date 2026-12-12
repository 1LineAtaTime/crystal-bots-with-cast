-- ============================================================================
-- Rollback for 20_market_price_fixes.sql
-- ============================================================================
-- Captured from the live DB immediately before applying, 2026-08-06. All three
-- rows were market_max=0 / market_low=0 / market_high=0 / npc_buy=NULL /
-- npc_sell=NULL / marketable=1, i.e. fully no-ref.
--
-- Applying this puts all three items back into the no-ref set, where the
-- botMarketNoref* guards in config.lua govern them instead of the percentage
-- gates. The no_ref_remaining count goes back from 53 to 56.
-- ============================================================================

UPDATE `bot_market_item_prices` SET `market_max` = 0 WHERE `item_id` = 3321;  -- enchanted staff
UPDATE `bot_market_item_prices` SET `market_max` = 0 WHERE `item_id` = 16105; -- gill coat
UPDATE `bot_market_item_prices` SET `market_max` = 0 WHERE `item_id` = 3005;  -- elven brooch

SELECT `item_id`, `name`, `market_max` FROM `bot_market_item_prices`
WHERE `item_id` IN (3321, 16105, 3005) ORDER BY `item_id`;
