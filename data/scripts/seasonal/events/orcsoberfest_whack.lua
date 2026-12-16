-- Orcsoberfest stage 4: Whack the Orc.
-- Needs events/orcsoberfest.lua (the Orcsoberfest table) loaded first.
--
-- Official behaviour:
--   * the official Orcsoberfest quest details: a large fenced area in the middle of the games; south of it a
--     teleport to the platform with the lever. Solo, once every 15 minutes. After pulling the lever,
--     grab the Orc Hammer "in front of you" and use it on the orc heads that appear in the Armable Beer
--     Traps; "Do not hit the cats, or you'll be disqualified". Orcs hit -> points: 0-7: 0, 8-10: 5,
--     11-14: 10, 15+: 15. "it is probable you can not hit enough orcs in the short time you have during
--     the first attempt"; heads "sometimes appear a few sqm away from you".
--   * the official data items: Armable Beer Trap (Empty) 32039, (Cat) 32040, (Orc) 32041; Orc Hammer 32013.
--   * Orcsoberfest - Whack.png: "You hit him hard!" after a hit; many heads are up at once
--     (14 of the 33 traps in the shot, 5 of them cats).
--   * a community Q&A: hitting a cat -> "WRONG TARGET." in the server log, disqualified, no points even
--     with 8+ orcs, kicked out, 15 minutes until the next game.
--   * Orcsoberfest: one player at a time, 15 min, the hammer lies on the floor when
--     the game starts, "a limited time".
--
-- Map (✶ LuN's island, Crystal coordinates): entry teleport 33858,31117 (south of the fence) -> the
-- platform 33853-33861 x 31112-31115 with the lever 8911 at 33854,31112 and the exit teleport
-- 33861,31115; the field 33848-33860 x 31102-31110 with 33 traps and the hammer at 33849,31105.
--
-- OWN DEFAULTS (not published; searched: the official sources incl. the Spoiler's revisions since 2020, a community Q&A,
-- the OpenTibiaBR / Crystal / the community, web, video guides): a round of 30 s (video
-- a video: about 30 s between the lever and the 15-point line), 2 heads raised per second on free
-- traps, a head stays up 5 s (about 10 up at once, the official data shot has 14), 35 % of the heads are cats (5
-- of 14 officially shot), the start tile next to the hammer, the end / refusal lines, the exit landing.
local ID = "orcsoberfest"
local O = Orcsoberfest
if not O then
	Seasonal.warn("orcsoberfest_whack: events/orcsoberfest.lua is not loaded")
	return
end

local function log(fmt, ...)
	Seasonal.log("orcsoberfest: " .. fmt, ...)
end

local EMPTY, CAT, ORC = 32039, 32040, 32041
local HAMMER = 32013
local LEVER_UP, LEVER_DOWN = 8911, 8912

local P = {
	lever = Position(33854, 31112, 7),
	entry = Position(33858, 31117, 7),
	exit = Position(33861, 31115, 7),
	platform = Position(33858, 31114, 7), -- landing of the entry teleport and after a game
	outside = Position(33859, 31118, 7), -- landing of the exit teleport
	start = Position(33850, 31105, 7), -- next to the hammer
	hammer = Position(33849, 31105, 7),
}
local FIELD = { fromX = 33848, toX = 33860, fromY = 31102, toY = 31110, z = 7 }
local PLATFORM = { fromX = 33853, toX = 33861, fromY = 31112, toY = 31115, z = 7 }

local WH = {
	roundSeconds = 30,
	headsPerTick = 2,
	headSeconds = 5,
	catPct = 35,
	cooldown = 15 * 60,
	-- orcs hit -> festive points
	points = { { 15, 15 }, { 11, 10 }, { 8, 5 } },
}
O.WHACK = WH

-- the 33 traps: rows 31102/31106/31110 on even x, rows 31104/31108 on odd x
local TRAPS = {}
for y = FIELD.fromY, FIELD.toY, 2 do
	local x0 = ((y - FIELD.fromY) % 4 == 0) and FIELD.fromX or FIELD.fromX + 1
	for x = x0, FIELD.toX, 2 do
		TRAPS[#TRAPS + 1] = Position(x, y, FIELD.z)
	end
end

local function key(pos)
	return string.format("%d,%d,%d", pos.x, pos.y, pos.z)
end

local function inBox(pos, b)
	return pos.z == b.z and pos.x >= b.fromX and pos.x <= b.toX and pos.y >= b.fromY and pos.y <= b.toY
end

-- the running game (one at a time): { guid, name, startTs, endTs, hits, heads = { [key] = { pos, id, untilTs } } }
ORCSOBERFEST_WHACK = ORCSOBERFEST_WHACK or { game = nil, seq = 0 }
local S = ORCSOBERFEST_WHACK

local function trapItem(pos)
	local tile = Tile(pos)
	if not tile then
		return nil
	end
	return tile:getItemById(EMPTY) or tile:getItemById(ORC) or tile:getItemById(CAT)
end

local function lowerHead(pos)
	local item = trapItem(pos)
	if item and item:getId() ~= EMPTY then
		item:transform(EMPTY)
	end
end

local function clearHeads()
	for _, pos in ipairs(TRAPS) do
		lowerHead(pos)
	end
	if S.game then
		S.game.heads = {}
	end
end

local function kv(player)
	return player:kv():scoped(ID):scoped("whack")
end

local function pointsFor(hits)
	for _, row in ipairs(WH.points) do
		if hits >= row[1] then
			return row[2]
		end
	end
	return 0
end
O.whackPointsFor = pointsFor

-- the hammer: one on its tile for the next player; none left in the player's bag or on the field
local function resetHammer()
	for x = FIELD.fromX, FIELD.toX do
		for y = FIELD.fromY, FIELD.toY do
			local tile = Tile(Position(x, y, FIELD.z))
			local item = tile and tile:getItemById(HAMMER)
			while item do
				item:remove()
				item = tile:getItemById(HAMMER)
			end
		end
	end
	local tile = Tile(P.hammer)
	if tile and tile:getGround() then
		Game.createItem(HAMMER, 1, P.hammer)
	end
end

local function takeHammers(player)
	local n = player:getItemCount(HAMMER)
	if n > 0 then
		player:removeItem(HAMMER, n)
	end
end

local function finish(reason)
	local g = S.game
	if not g then
		return
	end
	S.game = nil
	clearHeads()
	local player = Player(g.name)
	local pts = reason == "time" and pointsFor(g.hits) or 0
	if player then
		takeHammers(player)
		if inBox(player:getPosition(), FIELD) then
			player:teleportTo(P.platform)
			P.platform:sendMagicEffect(CONST_ME_TELEPORT)
		end
		if reason == "time" then
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Time is up! You hit %d orc%s.", g.hits, g.hits == 1 and "" or "s"))
			if pts > 0 then
				local k = kv(player)
				k:set("wins", (tonumber(k:get("wins")) or 0) + 1)
				if O.welcomeMark then
					O.welcomeMark(player, "whack")
				end
				if Seasonal.isActive(ID) then
					O.addPoints(player, pts, "whack the orc")
					player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Earned %d festive points.", pts))
				end
			else
				player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "That was not enough to earn festive points. Hit at least 8 orcs.")
			end
		end
	end
	resetHammer()
	log("whack: %s game over (%s) hits=%d points=%d", g.name, reason, g.hits, pts)
end
O.whackFinish = finish

-- the next head: the test hook O.whackSpawn returns false to keep the field quiet
local function raiseHead(g, pos, id, seconds)
	local item = trapItem(pos)
	if not item then
		return false
	end
	item:transform(id)
	g.heads[key(pos)] = { pos = pos, id = id, untilTs = os.time() + seconds }
	return true
end

local function tick(seq)
	local g = S.game
	if not g or g.seq ~= seq then
		return
	end
	local player = Player(g.name)
	if not player or not inBox(player:getPosition(), FIELD) then
		finish("left")
		return
	end
	if os.time() >= g.endTs then
		finish("time")
		return
	end
	local now = os.time()
	for k, h in pairs(g.heads) do
		if h.untilTs <= now then
			lowerHead(h.pos)
			g.heads[k] = nil
		end
	end
	if not O.whackSpawn or O.whackSpawn() then
		local free = {}
		for _, pos in ipairs(TRAPS) do
			if not g.heads[key(pos)] then
				free[#free + 1] = pos
			end
		end
		for _ = 1, math.min(WH.headsPerTick, #free) do
			local i = math.random(#free)
			local pos = table.remove(free, i)
			raiseHead(g, pos, math.random(100) <= WH.catPct and CAT or ORC, WH.headSeconds)
		end
	end
	addEvent(tick, 1000, seq)
end

local function start(player)
	S.seq = S.seq + 1
	local now = os.time()
	S.game = { seq = S.seq, guid = player:getGuid(), name = player:getName(), startTs = now, endTs = now + WH.roundSeconds, hits = 0, heads = {} }
	clearHeads()
	resetHammer()
	kv(player):set("cooldown", now + WH.cooldown)
	player:teleportTo(P.start)
	P.start:sendMagicEffect(CONST_ME_TELEPORT)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Whack the Orc! Grab the orc hammer and hit the orcs, not the cats. You have %d seconds.", WH.roundSeconds))
	log("whack: %s started a game (%d s)", player:getName(), WH.roundSeconds)
	addEvent(tick, 1000, S.seq)
end

-- -----------------------------------------------------------------------------------------
-- The lever
-- -----------------------------------------------------------------------------------------
local function leverBack(pos)
	local tile = Tile(pos)
	local item = tile and tile:getItemById(LEVER_DOWN)
	if item then
		item:transform(LEVER_UP)
	end
end

local lever = Action()

function lever.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	local id = item:getId()
	if (id ~= LEVER_UP and id ~= LEVER_DOWN) or not O.mapLoaded() then
		return false
	end
	if not inBox(player:getPosition(), PLATFORM) then
		return false
	end
	if S.game then
		player:sendTextMessage(MESSAGE_FAILURE, "Someone is whacking orcs right now. Wait for your turn.")
		log("whack: %s at the lever: %s is playing", player:getName(), S.game.name)
		return true
	end
	local now = os.time()
	local untilTs = tonumber(kv(player):get("cooldown")) or 0
	if untilTs > now then
		local left = math.ceil((untilTs - now) / 60)
		player:sendTextMessage(MESSAGE_FAILURE, string.format("You have to wait %d minute%s before you can whack orcs again.", left, left == 1 and "" or "s"))
		log("whack: %s at the lever: cooldown %d min", player:getName(), left)
		return true
	end
	if id == LEVER_UP then
		item:transform(LEVER_DOWN)
		addEvent(leverBack, 2000, Position(toPosition.x, toPosition.y, toPosition.z))
	end
	start(player)
	return true
end

lever:position(P.lever)
lever:register()

-- -----------------------------------------------------------------------------------------
-- The hammer
-- -----------------------------------------------------------------------------------------
local hammer = Action()

function hammer.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	if not target or type(target) ~= "userdata" or not target.getId then
		return false
	end
	local tid = target:getId()
	if tid ~= EMPTY and tid ~= ORC and tid ~= CAT then
		return false
	end
	local g = S.game
	if not g or g.guid ~= player:getGuid() then
		player:sendTextMessage(MESSAGE_FAILURE, "Pull the lever first.")
		return true
	end
	local pos = target:getPosition()
	if tid == EMPTY then
		pos:sendMagicEffect(CONST_ME_POFF)
		return true
	end
	g.heads[key(pos)] = nil
	target:transform(EMPTY)
	if tid == CAT then
		pos:sendMagicEffect(CONST_ME_POFF)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "WRONG TARGET.")
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "You hit a cat! You are disqualified.")
		log("whack: %s hit a cat after %d orcs: disqualified", player:getName(), g.hits)
		finish("cat")
		return true
	end
	g.hits = g.hits + 1
	pos:sendMagicEffect(CONST_ME_STUN)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "You hit him hard!")
	log("whack: %s hit an orc (%d)", player:getName(), g.hits)
	return true
end

hammer:id(HAMMER)
hammer:register()

-- -----------------------------------------------------------------------------------------
-- The teleports (through events/orcsoberfest.lua's attraction hook)
-- -----------------------------------------------------------------------------------------
local prevStep = O.attractionStep

function O.attractionStep(player, a, pos, fromPos)
	if pos == P.entry then
		player:teleportTo(P.platform)
		P.platform:sendMagicEffect(CONST_ME_TELEPORT)
		log("whack: %s entered the Whack the Orc platform", player:getName())
		return true
	end
	if pos == P.exit then
		player:teleportTo(P.outside)
		P.outside:sendMagicEffect(CONST_ME_TELEPORT)
		log("whack: %s left the Whack the Orc platform", player:getName())
		return true
	end
	return prevStep ~= nil and prevStep(player, a, pos, fromPos) or false
end

-- -----------------------------------------------------------------------------------------
-- Login on the field without a game -> the platform
-- -----------------------------------------------------------------------------------------
local login = CreatureEvent("SeasonalOrcsoberfestWhackLogin")

function login.onLogin(player)
	if O.mapLoaded() and inBox(player:getPosition(), FIELD) and not (S.game and S.game.guid == player:getGuid()) then
		takeHammers(player)
		player:teleportTo(P.platform)
		log("whack: %s logged in on the field: moved to the platform", player:getName())
	end
	return true
end

login:register()

-- island loaded at boot: heads down, the hammer on its tile
local prevLoaded = O.onIslandLoaded
function O.onIslandLoaded()
	if prevLoaded then
		prevLoaded()
	end
	clearHeads()
	resetHammer()
end

-- -----------------------------------------------------------------------------------------
-- GM test actions (god), /event <action> orcsoberfest [args]: whackreset | whackspawn off|auto |
-- whackhead x,y,z orc|cat | whacklen <s> | whackpoints | whackend | whackstatus
-- -----------------------------------------------------------------------------------------
O.gmAction("whackreset", "", function(player)
	if S.game then
		finish("gm")
	end
	kv(player):set("cooldown", 0)
	return "whack the orc cooldown reset"
end)
O.gmAction("whackspawn", "on|off|auto", function(player, args)
	local v = ((args and args[2]) or "auto"):lower()
	O.whackSpawn = v == "off" and function() return false end or nil
	return "whackspawn " .. v
end)
O.gmAction("whackhead", "<x,y,z> [orc|cat]", function(player, args)
	local g = S.game
	local x, y, z = ((args and args[2]) or ""):match("(%d+),(%d+),(%d+)")
	if not g or not x then
		return "whackhead: no game or no position"
	end
	local kind = ((args and args[3]) or "orc"):lower() == "cat" and CAT or ORC
	local ok = raiseHead(g, Position(tonumber(x), tonumber(y), tonumber(z)), kind, 60)
	return string.format("whackhead %s,%s,%s %s %s", x, y, z, kind == CAT and "cat" or "orc", ok and "up" or "no trap")
end)
O.gmAction("whacklen", "<s>", function(player, args)
	local n = tonumber(args and args[2])
	if n and n >= 5 and n <= 600 then
		WH.roundSeconds = n
	end
	return "whacklen " .. WH.roundSeconds .. " s"
end)
O.gmAction("whackpoints", "", function()
	local out = {}
	for _, n in ipairs({ 0, 7, 8, 10, 11, 14, 15, 30 }) do
		out[#out + 1] = string.format("%d->%d", n, pointsFor(n))
	end
	return "whackpoints " .. table.concat(out, " ")
end)
O.gmAction("whackend", "", function()
	if not S.game then
		return "whackend: no game"
	end
	S.game.endTs = 0
	return "whackend: the round ends at the next tick"
end)
O.gmAction("whackstatus", "", function(player)
	local g = S.game
	local up = 0
	if g then
		for _ in pairs(g.heads) do
			up = up + 1
		end
	end
	local untilTs = tonumber(kv(player):get("cooldown")) or 0
	return string.format("whack: traps=%d game=%s hits=%d heads=%d left=%ds cooldown=%ds wins=%d", #TRAPS, g and g.name or "-", g and g.hits or 0, up, g and math.max(0, g.endTs - os.time()) or 0, math.max(0, untilTs - os.time()), tonumber(kv(player):get("wins")) or 0)
end)
