-- "More Loot" path of the Bounty Talisman: the bonus is the chance of a second loot roll,
-- the same way the prey loot bonus works (50% bonus = 50% more loot on average).
local BOUNTY_TALISMAN_LOOT = 2 -- BountyTalismanPath_t

local callback = EventCallback("MonsterOnDropLootBountyTalisman")

function callback.monsterOnDropLoot(monster, corpse)
	local player = Player(corpse:getCorpseOwner())
	if not player or not player:canReceiveLoot() then
		return
	end

	local mType = monster:getType()
	if not mType then
		return
	end

	-- Hundredths of a percent, 0 without the talisman or for any other creature than the active bounty task
	local bonus = player:getBountyTalismanBonus(mType:raceId(), BOUNTY_TALISMAN_LOOT)
	if math.random(1, 10000) > bonus then
		return
	end

	local existingSuffix = corpse:getAttribute(ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX) or ""
	local msgSuffix = string.len(existingSuffix) > 0 and ", active bounty talisman" or "active bounty talisman"

	corpse:addLoot(mType:generateLootRoll({ factor = 1.0, gut = false }, {}, player))
	corpse:setAttribute(ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX, existingSuffix .. msgSuffix)
end

callback:register()
