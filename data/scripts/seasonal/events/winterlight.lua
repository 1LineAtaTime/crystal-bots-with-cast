-- Winterlight Solstice (Dec 22 -> Jan 10, +7 days of rewards): Percht Island.
-- The island map is boot-only (no unload; the server restarts at every server save) and
-- Game.loadMap loads no spawn files, so the island's monster/NPC spawn files are spawned and
-- respawned from Lua by the overlay helper. It shares coordinates with Orcsoberfest Island:
-- the `area` tag refuses two overlays on the same area.
-- Those two files are the island's only spawn source: its 178 monster spawns and its 4 NPCs
-- (Frosty, the three Percht Sleighs) were removed from data-global/world/world-monster.xml and
-- world-npc.xml (same names, same positions), which spawned them all year and a second time
-- inside the window. The island's tiles stay in world.otbm all year (no tile edits here): off
-- season the island is empty and unreachable, its boats inert.
--
-- Travel (the official Winterlight Solstice quest details): there is no ferry NPC. A small boat lies at
-- Svargrond's harbour (world map, 32328,31104..31107) and another at the island's west shore
-- (island.otbm, 33774,31110..31113). The middle pieces of both are teleport items (1756/1757)
-- whose destination the mappers left at 0,0,0, so walking onto them does nothing. Inside the
-- window, once the island is loaded, they are pointed at the landing tile on the other side;
-- after a live end (GM stop / no restart) the Svargrond boat goes inert again, the island boat
-- keeps bringing people back.
-- Each teleport piece also carries a solid boat-hull item (30338/30339 on both boats), so the
-- tile refused every step onto it (#21). While a boat is open its solid items are taken off the
-- teleport pieces and put back when it closes. The tile keeps TILESTATE_TELEPORT, so bot and
-- monster pathfinding still never step on it (Tile::queryAdd); only a deliberate step does.
--
-- World reward ("winterlight_bonus", Jan 10 -> Jan 17): 2x respawn through its rates, and 2x
-- HP/mana regeneration here (a regeneration condition with the vocation's own gain, until the
-- window's end; reapplied at login).
--
-- The Percht Queen quest (disguise, lever room, throne room, rewards) is in
-- winterlight_percht.lua; it starts once the overlay is in place (PerchtQueen.onIslandLoaded).
local DIR = DATA_DIRECTORY .. "/world/annual_events/winterlight_solstice/"

local BOATS = {
	-- teleport pieces of the boat -> where they put you
	svargrond = {
		pieces = { { x = 32328, y = 31105, z = 7, id = 1756 }, { x = 32328, y = 31106, z = 7, id = 1756 } },
		landing = { x = 33775, y = 31111, z = 7 }, -- island shore, east of the island boat
	},
	island = {
		pieces = { { x = 33774, y = 31111, z = 7, id = 1757 }, { x = 33774, y = 31112, z = 7, id = 1756 } },
		landing = { x = 32327, y = 31105, z = 7 }, -- Svargrond harbour, west of the boat
	},
}

local function P(p)
	return Position(p.x, p.y, p.z)
end

-- solid items taken off a piece while its boat is open: removed["x,y,z"] = { itemId, ... }
local removed = {}

local function pieceKey(p)
	return string.format("%d,%d,%d", p.x, p.y, p.z)
end

-- open: removes the solid (blocking, non-teleport) items from the piece's tile so it can be
-- entered; closed: puts back what was removed. Returns how many items it moved.
local function setPieceWalkable(piece, walkable)
	local tile = Tile(P(piece))
	if not tile then
		return 0
	end
	local key = pieceKey(piece)
	local n = 0
	if walkable then
		local list = removed[key] or {}
		for _, item in ipairs(tile:getItems() or {}) do
			local id = item:getId()
			if id ~= piece.id and not item:isTeleport() and ItemType(id):isBlocking() then
				list[#list + 1] = id
				item:remove()
				n = n + 1
			end
		end
		removed[key] = list
	else
		for _, id in ipairs(removed[key] or {}) do
			if Game.createItem(id, 1, P(piece)) then
				n = n + 1
			end
		end
		removed[key] = nil
	end
	return n
end

-- points the boat's teleport pieces at `dest` (nil = inert) and makes them enterable while
-- open; returns how many teleports were found and how many solid items were moved
local function setBoat(boat, dest)
	local n, moved = 0, 0
	for _, piece in ipairs(boat.pieces) do
		local tile = Tile(P(piece))
		local item = tile and tile:getItemById(piece.id)
		if item and item:isTeleport() then
			item:setDestination(dest and P(dest) or Position(0, 0, 0))
			n = n + 1
		end
		moved = moved + setPieceWalkable(piece, dest ~= nil)
	end
	return n, moved
end

local function openTravel()
	if not Seasonal.isActive("winterlight") then
		return
	end
	-- only with the island overlay loaded this process (boot inside the window): the base map
	-- already has tiles (and the boat) at these coordinates, so a tile check alone is not enough
	local sp = SEASONAL_SPAWNED and SEASONAL_SPAWNED.winterlight
	if not (sp and sp.overlay) then
		Seasonal.log("winterlight: island overlay not loaded in this process, boats stay closed until a boot inside the window")
		return
	end
	if not Tile(P(BOATS.svargrond.landing)) or not Tile(P(BOATS.island.landing)) then
		Seasonal.warn("winterlight: boat landing tile missing (island not loaded?), travel stays closed")
		return
	end
	local a, ra = setBoat(BOATS.svargrond, BOATS.svargrond.landing)
	local b, rb = setBoat(BOATS.island, BOATS.island.landing)
	if a == 0 or b == 0 then
		Seasonal.warn("winterlight: boat teleports not found (svargrond %d, island %d)", a, b)
	end
	Seasonal.log("winterlight: boats open (svargrond %d/%d, island %d/%d pieces; solid items lifted svargrond %d, island %d)", a, #BOATS.svargrond.pieces, b, #BOATS.island.pieces, ra, rb)
end

-- The island boat lies on walkable sea (629, a swimming tile). Tile::postAddNotification runs
-- the teleport before the tile's step-in scripts, so swimming.lua then dresses the player who
-- has already landed in Svargrond in the swimming outfit, which only a later swim takes off
-- (#21). This position step-in runs first; right after the step it takes the swimming outfit
-- off again if the player no longer stands on a swimming tile.
local SWIM_LOOKTYPE = 267
local islandBoatStep = MoveEvent()

function islandBoatStep.onStepIn(creature, item, position, fromPosition)
	local player = creature:getPlayer()
	if not player then
		return true
	end
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if not p then
			return
		end
		local tile = Tile(p:getPosition())
		local ground = tile and tile:getGround()
		if ground and table.contains(swimmingTiles, ground:getId()) then
			return
		end
		if p:getOutfit().lookType == SWIM_LOOKTYPE then
			p:removeCondition(CONDITION_OUTFIT)
		end
	end, 0)
	return true
end

islandBoatStep:type("stepin")
islandBoatStep:position(P(BOATS.island.pieces[1]), P(BOATS.island.pieces[2]))
islandBoatStep:register()

Seasonal.content("winterlight", {
	overlay = {
		area = "percht_island",
		map = DIR .. "island.otbm",
		monsters = DIR .. "island-monster.xml",
		npcs = DIR .. "island-npc.xml",
	},
	onActive = function()
		-- Game.loadMap (overlay helper) runs on the dispatcher: point the boats once it is in.
		addEvent(openTravel, 2000)
		addEvent(function()
			if PerchtQueen and PerchtQueen.onIslandLoaded then
				PerchtQueen.onIslandLoaded()
			end
		end, 2500)
	end,
	onInactive = function()
		if PerchtQueen and PerchtQueen.resetArena then
			PerchtQueen.resetArena()
		end
		local _, restored = setBoat(BOATS.svargrond, nil)
		Seasonal.log("winterlight: Svargrond boat closed (%d solid items restored)", restored)
	end,
	onStart = function()
		Game.broadcastMessage("The Winterlight Solstice has begun! Percht Island has emerged from the mist near Svargrond.", MESSAGE_EVENT_ADVANCE)
	end,
	onEnd = function()
		local _, restored = setBoat(BOATS.svargrond, nil)
		Seasonal.log("winterlight: Svargrond boat closed at the end (%d solid items restored)", restored)
		Game.broadcastMessage("The Winterlight Solstice is over. Percht Island will vanish into the mist at the next server save.", MESSAGE_EVENT_ADVANCE)
	end,
})

-- ---------------------------------------------------------------------------------------------
-- World reward week: double HP/mana regeneration
-- ---------------------------------------------------------------------------------------------
local REGEN_SUBID = 52201 -- own subId: never replaces food or another event's regeneration

local function applyBonusRegen(player)
	local w = Seasonal.window("winterlight_bonus")
	local remaining = (w and Seasonal.isActive("winterlight_bonus")) and (w.endTs - os.time()) or 0
	if remaining <= 0 then
		return false
	end
	local vocation = player:getVocation()
	if not vocation then
		return false
	end
	local healthGain, manaGain = vocation:getHealthGainAmount() or 0, vocation:getManaGainAmount() or 0
	if healthGain <= 0 and manaGain <= 0 then
		return false
	end
	local condition = Condition(CONDITION_REGENERATION, CONDITIONID_COMBAT)
	condition:setParameter(CONDITION_PARAM_SUBID, REGEN_SUBID)
	condition:setParameter(CONDITION_PARAM_TICKS, remaining * 1000)
	if healthGain > 0 then
		condition:setParameter(CONDITION_PARAM_HEALTHGAIN, healthGain)
		condition:setParameter(CONDITION_PARAM_HEALTHTICKS, vocation:getHealthGainTicks() or 1000)
	end
	if manaGain > 0 then
		condition:setParameter(CONDITION_PARAM_MANAGAIN, manaGain)
		condition:setParameter(CONDITION_PARAM_MANATICKS, vocation:getManaGainTicks() or 1000)
	end
	player:addCondition(condition)
	return true
end

Seasonal.content("winterlight_bonus", {
	onActive = function()
		local n = 0
		for _, player in ipairs(Game.getPlayers()) do
			if applyBonusRegen(player) then
				n = n + 1
			end
		end
		Seasonal.log("winterlight_bonus: double regeneration for %d online player(s)", n)
	end,
	onInactive = function()
		for _, player in ipairs(Game.getPlayers()) do
			player:removeCondition(CONDITION_REGENERATION, CONDITIONID_COMBAT, REGEN_SUBID)
		end
	end,
	onStart = function()
		Game.broadcastMessage("The Percht Queen's winter is broken! For one week creatures respawn twice as fast and health and mana regenerate twice as fast.", MESSAGE_EVENT_ADVANCE)
	end,
})

local bonusLogin = CreatureEvent("SeasonalWinterlightBonusLogin")
function bonusLogin.onLogin(player)
	if applyBonusRegen(player) then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Winterlight Solstice reward: creatures respawn twice as fast and your health and mana regenerate twice as fast.")
	end
	return true
end
bonusLogin:register()
