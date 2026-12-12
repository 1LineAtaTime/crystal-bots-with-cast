-- ============================================================================
-- 20_market_price_fixes.sql — give three real items a reference value
-- ============================================================================
-- Applied 2026-08-06. Rollback: 20_market_price_fixes.before.sql
--
-- WHY
-- The bot market accept sweep judges a real player's offer against a reference
-- value resolved as market_max -> npc_sell -> npc_buy. An item with none of the
-- three is "no-ref": there is nothing to compare the listed price against, so the
-- sweep falls back to the botMarketNoref* guards in config.lua instead of the
-- normal percentage gates.
--
-- Measured on this table, the no-ref set is 56 items and is overwhelmingly
-- free-to-farm debris (wooden trash, stone rubbish, rotten meat, box, chest),
-- which is exactly what the guards are sized for. But three entries in that set
-- are real items that have no business being judged as debris. Pricing them here
-- removes them from the no-ref path entirely, so they get the ordinary
-- botMarketSellCeilingPct / botMarketBuyFloorPct treatment like everything else.
--
-- Every value below is DERIVED from an item already in this table, never invented:
--
--   3321 enchanted staff -> 40
--     Not priced off its own attack 39 / defense 45. items.xml gives it
--     duration=60 decayTo=3289: sixty seconds after anyone acquires it they are
--     holding a plain `staff` (3289), which this table already prices at 40. That
--     is what the item is actually worth to a holder.
--
--   16105 gill coat -> 15000
--     Stat-identical twin `calopteryx cape` (14086): armor 12, magiclevelpoints 1.
--     That item is priced at 15000 here (npc 15000/15000). The armor=11..13 +
--     mlvl>=1 band otherwise spans 7500 (dream shroud) to 440000 (royal scale
--     robe), so the twin is the only defensible anchor.
--
--   3005 elven brooch -> 100
--     Direct analogue `explorer brooch` (4871) is priced at 100. Statless
--     decoration trinkets of comparable weight (50-150) cluster at 10-100 here.
--
-- market_low / market_high are left at 0: nothing in the engine reads them, and
-- inventing a spread would imply observed trades that never happened.
-- ============================================================================

UPDATE `bot_market_item_prices` SET `market_max` = 40    WHERE `item_id` = 3321;
UPDATE `bot_market_item_prices` SET `market_max` = 15000 WHERE `item_id` = 16105;
UPDATE `bot_market_item_prices` SET `market_max` = 100   WHERE `item_id` = 3005;

-- Verification: expect exactly three rows with the values above, and the no-ref
-- count to drop from 56 to 53.
SELECT `item_id`, `name`, `market_max`, `category`
FROM `bot_market_item_prices` WHERE `item_id` IN (3321, 16105, 3005) ORDER BY `item_id`;

SELECT COUNT(*) AS `no_ref_remaining` FROM `bot_market_item_prices`
WHERE `marketable` = 1
  AND COALESCE(`market_max`, 0) = 0
  AND COALESCE(`npc_buy`, 0) = 0
  AND COALESCE(`npc_sell`, 0) = 0;
