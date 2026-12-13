local internalNpcName = "Valentina"
local npcType = Game.createNpcType(internalNpcName)
local npcConfig = {}

npcConfig.name = internalNpcName
npcConfig.description = internalNpcName

npcConfig.health = 100
npcConfig.maxHealth = npcConfig.health
npcConfig.walkInterval = 2000
npcConfig.walkRadius = 2

npcConfig.outfit = {
	lookType = 157,
	lookHead = 116,
	lookBody = 116,
	lookLegs = 98,
	lookFeet = 45,
	lookAddons = 1,
}

npcConfig.flags = {
	floorchange = false,
}

npcConfig.voices = {
	interval = 15000,
	chance = 50,
	{ text = "Love is beautiful, we are loved." },
}

npcConfig.shop = {
	{ itemName = "crimson rose", clientId = 21954, buy = 15 },
	{ itemName = "flower bouquet", clientId = 649, buy = 20 },
	{ itemName = "heart backpack", clientId = 10202, buy = 500 },
	{ itemName = "present", clientId = 2856, buy = 10 },
	{ itemName = "sweetheart ring", clientId = 21955, buy = 500 },
	{ itemName = "truelove teddy", clientId = 21953, buy = 1000 },
	{ itemName = "valentines cake", clientId = 6392, buy = 30 },
	{ itemName = "valentines card", clientId = 6538, buy = 5 },
}
-- One Heart Backpack per character per Valentine's Day. With data/scripts/seasonal
-- loaded the claim is per occurrence of the "valentine" window (Seasonal.claimed/claim);
-- without it, per calendar year in the player's KV.
local HEART_BACKPACK = 10202

local function heartBackpackTaken(player)
	if Seasonal then
		return Seasonal.claimed(player, "valentine", "heart-backpack")
	end
	return player:kv():scoped("seasonal"):get("valentine-heart-backpack-year") == tonumber(os.date("%Y"))
end

local function takeHeartBackpack(player)
	if Seasonal then
		Seasonal.claim(player, "valentine", "heart-backpack")
		return
	end
	player:kv():scoped("seasonal"):set("valentine-heart-backpack-year", tonumber(os.date("%Y")))
end

-- On buy npc shop message
npcType.onBuyItem = function(npc, player, itemId, subType, amount, ignore, inBackpacks, totalCost)
	if itemId == HEART_BACKPACK then
		if heartBackpackTaken(player) then
			player:sendTextMessage(MESSAGE_FAILURE, "You already bought a heart backpack this year. Come back next Valentine's Day!")
			return
		end
		local before = player:getItemCount(HEART_BACKPACK)
		npc:sellItem(player, itemId, 1, subType, 0, ignore, inBackpacks)
		if player:getItemCount(HEART_BACKPACK) > before then
			takeHeartBackpack(player)
		end
		return
	end
	npc:sellItem(player, itemId, amount, subType, 0, ignore, inBackpacks)
end
-- On sell npc shop message
npcType.onSellItem = function(npc, player, itemId, subtype, amount, ignore, name, totalCost)
	player:sendTextMessage(MESSAGE_TRADE, string.format("Sold %ix %s for %i gold.", amount, name, totalCost))
end
-- On check npc shop message (look item)
npcType.onCheckItem = function(npc, player, clientId, subType) end

local keywordHandler = KeywordHandler:new()
local npcHandler = NpcHandler:new(keywordHandler)

npcType.onThink = function(npc, interval)
	npcHandler:onThink(npc, interval)
end

npcType.onAppear = function(npc, creature)
	npcHandler:onAppear(npc, creature)
end

npcType.onDisappear = function(npc, creature)
	npcHandler:onDisappear(npc, creature)
end

npcType.onMove = function(npc, creature, fromPosition, toPosition)
	npcHandler:onMove(npc, creature, fromPosition, toPosition)
end

npcType.onSay = function(npc, creature, type, message)
	npcHandler:onSay(npc, creature, type, message)
end

npcType.onCloseChannel = function(npc, creature)
	npcHandler:onCloseChannel(npc, creature)
end

-- Basic
keywordHandler:addKeyword({ "job" }, StdModule.say, { npcHandler = npcHandler, text = "I am known as the saleswoman of love, as a cupid." })

npcHandler:setMessage(MESSAGE_GREET, "Welcome to Valentine's Store. Let's {trade} something?")
npcHandler:setMessage(MESSAGE_FAREWELL, "Please come back from time to time.")
npcHandler:setMessage(MESSAGE_WALKAWAY, "Please come back from time to time.")

npcHandler:addModule(FocusModule:new(), npcConfig.name, true, true, true)

-- Dialog options (interactive icons in the NPC conversation window)
npcType:addDialogOptions("trade", "bye")

npcType:register(npcConfig)
