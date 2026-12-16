--[[
	Last Creep Standing ("the Darashian journey", Kurik's monthly world task).

	Official behaviour (Last Creep Standing, "Casper", "Kurik", "Shapechanger",
	"Shapeshifter Ring", "Reward Box", "Master Shapeshifter", "Slime Puddle", "Last Creep Standing (Book)", the dummies;
	"Last Creep Standing", "Casper", "Shapeshifter Ring" in Portuguese, and two videos of the event):
	  * the 20th to the 25th of every month except March, September and October; premium, no level;
	  * a round every four hours from the server save, announced 15 minutes before: "The darashian journey will
	    begin in 15 minutes!" (the video: the first round 30-40 minutes after the save; 6 a day, 30 in all);
	  * Casper (two floors under the stairs north of Darashia) hands out one Shapechanger ("change"); his room has
	    the eight dummies and two books with the rules; players standing ON the coloured carpet when the round starts
	    are teleported to Kurik's illusionist stage;
	  * on the white floor, the Shapechanger turns you into one of eight creatures; you have a few seconds (the video:
	    "10 to 15 seconds") to reach the teleporter of that creature (N Carniphila, NE Quara Hydromancer, E Lost Soul,
	    SE Blightwalker, S Mutated Rat, SW Zombie, W Nightstalker, NW the pharaoh); dummies beside each teleporter
	    show which; a wrong one does not take you; the floor tiles keep changing speed and Slime Puddles paralyse;
	  * whoever is too slow is out; the others wait in a small room, then the next cycle starts with less time; eight
	    cycles; whoever makes all eight wins the round for the world and reaches the reward room: a chest with a
	    Shapeshifter Ring (once per event: "the treasure chest is empty" the second time);
	  * Casper's "reward": a Reward Box each time you went through at least 4 teleporters - 4-16
	    Chameleon Runes, a Time Ring, very rarely Boots of Haste;
	  * Master Shapeshifter (achievement 206): through the teleporter in all eight forms, not necessarily in one try;
	  * if the world wins enough rounds: "Kurik is pleased by your efforts and blessed the world with increased
	    respawn!": 20 % more respawn (the video: for a week), and the Shapeshifter Ring works (10 hours; it turns you
	    into the event creatures; 60 minutes more after taking it off).

	Crystal (the map: data-global/world/annual_events/last_creep_standing/README.md):
	  * the stairs, Casper's room (floor 9) and the reward room (floor 10) are on Crystal's world.otbm; the stage
	    (floor 11) is on no map we found. Both the stage and the furnishing (Casper's dummies and rule books, the reward
	    chest) are the event map stage.otbm, rebuilt from footage + the tibia-map-data minimap (README there), loaded at a
	    server start on a day the event is on (Seasonal overlay) and never removed; only Casper is placed at activation.
	    Nothing leads to the stage but the round.

	OWN DEFAULTS (no number in the official data, the videos, the community):
	  * the rounds: window start + 30 min + k x 4 h (k = 0..29), announced 15 min before; a round whose start was
	    missed by more than 60 s (server down) is lost;
	  * CYCLE_S 17,16,...,10 seconds (the video: "10 to 15 seconds"; Fermantor's 2013 script: 13 s) and WAIT_S 8 s in
	    the side room between cycles;
	  * ROUNDS_TO_WIN 30, i.e. every round (the Portuguese video: "at least one person has to do the event every 4
	    hours"; the official data only says "a certain amount of the total of 30 rounds");
	  * the respawn bonus: 7 days (the video) as the calendar event `last_creep_standing_bonus` (spawn 120 %); the
	    spawn rate is read when the spawns load, so it reaches the monsters at the next server start;
	  * the white start floor = the 3 x 3 tiles at the stage's centre; magic tiles 12285-12293 (Crystal's own
	    self-decaying "magic tile" chain, ground speeds 100-500) on the rest of the central room during a round;
	  * 8 Slime Puddles between the eight lanes (3 and 6 tiles off the centre);
	  * Reward Box: 80 % 4-16 Chameleon Runes, 18 % a Time Ring, 2 % Boots of Haste;
	  * the Shapeshifter Ring changes the shape every 60 s while worn (a global event; items.xml's stock ring equip
	    handler keeps the 10 hours);
	  * the chest in the reward room at 33260,32357,10 (the chest north of this room);
	  * Casper's look (jester, the official data calls him one) and place (the official data 33261,32364,9); the dummies of his room
	    on the eight red minimap dots (the same compass order as on the stage); the books on the two counters;
	  * nobody can hurt anyone on the stage (nothing can harm you during the challenge): every damage
	    there is dropped;
	  * a player who logs in on the stage or in the reward room outside a round is moved to Casper's room;
	  * bots (EventId LCS_ROUND): Casper gives them the Shapechanger as anyone; a round takes at
	    most BOT_ROUND_CAP (6) bots from the carpet, never more, so the eight teleporters and the white floor stay a
	    player's challenge (the cap is logged with the real players on the carpet); the chest's ring and Casper's reward
	    boxes stay for real players.

	Prior art: Fermantor, "Last Creep Standing World Event (Darashia Journey)", 2013-08-29 (TFS 0.x, the stage
	positions "missing"): the round/cycle/kick structure and the magic tile ids; no code copied.

	State: world KV `last_creep_standing`/`world` = { occ, held, wins, lastK, result (0 running, 1 won), wonAt, nextTs (the
	next round's start, 0 = none left), roundOn (a round is running) }; the bot engine reads nextTs / roundOn.
	Players: KV `seasonal` `lcs-forms` (bit mask of the forms done, for the achievement), `lcs-boxes` { occ, n }.

	GM: /event info|start|stop last_creep_standing (alias lcs); test actions `/event <action> last_creep_standing [args]`:
	    round [delayS] | ring | form <N|NE|E|SE|S|SW|W|NW> | wins <n> | reset | tile x,y,z.
]]

local ID = "last_creep_standing"
local BONUS_ID = "last_creep_standing_bonus"
local DIR = DATA_DIRECTORY .. "/world/annual_events/last_creep_standing/"

LastCreep = LastCreep or {}
local L = LastCreep

local FIRST_ROUND_S = 30 * 60
local ROUND_EVERY_S = 4 * 3600
local ANNOUNCE_BEFORE_S = 15 * 60
local MISSED_AFTER_S = 60
local CYCLE_S = { 17, 16, 15, 14, 13, 12, 11, 10 }
local WAIT_S = 8
local ROUNDS_TO_WIN = 30
local BOT_ROUND_CAP = 6 -- own default: bots a round takes at most
local BONUS_DAYS = 7
local REWARD_MIN_TELEPORTS = 4
local TICK_MS = 250
local RING_SHIFT_MS = 60 * 1000
local RING_AFTER_MS = 60 * 60 * 1000

local SHAPECHANGER = 12251
local REWARD_BOX = 12057
local RING = { 907, 908 }
local CHEST_AID = 52401
local STATIC_FLOOR = 429
local WHITE_FLOOR = 409
local MAGIC_FIRST, MAGIC_LAST = 12285, 12293
local CHAMELEON, TIME_RING, BOOTS_OF_HASTE = 3178, 3053, 3079


local function P(x, y, z)
	return Position(x, y, z)
end

local DIRS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
local FORM = {
	N = { name = "Carniphila", look = 120, dummy = 12053, bit = 1 },
	NE = { name = "Quara Hydromancer", look = 47, dummy = 12048, bit = 2 },
	E = { name = "Lost Soul", look = 232, dummy = 12052, bit = 4 },
	SE = { name = "Blightwalker", look = 246, dummy = 12056, bit = 8 },
	S = { name = "Mutated Rat", look = 305, dummy = 12049, bit = 16 },
	SW = { name = "Zombie", look = 311, dummy = 12050, bit = 32 },
	W = { name = "Nightstalker", look = 320, dummy = 12051, bit = 64 },
	NW = { name = "Pharaoh", look = 89, dummy = 12047, bit = 128 },
}

local POS = {
	casper = P(33261, 32364, 9),
	carpetCenter = P(33261, 32362, 9),
	kick = P(33256, 32361, 9),
	reward = P(33260, 32365, 10),
	chest = P(33260, 32357, 10),
}
local CARPET = { x1 = 33258, y1 = 32359, x2 = 33264, y2 = 32365, z1 = 9, z2 = 9 }
local REWARD_ROOM = { x1 = 33256, y1 = 32356, x2 = 33264, y2 = 32368, z1 = 10, z2 = 10 }
local STAGE = { x1 = 33241, y1 = 32338, x2 = 33281, y2 = 32378, z1 = 11, z2 = 11 }

local MSG = {
	announce = "The darashian journey will begin in 15 minutes!",
	blessed = "Kurik is pleased by your efforts and blessed the world with increased respawn!",
	mastered = "Congratulations! You have mastered the challenge.",
	giveWand = "Since you asked that cute and nice, I offer you this strange device.",
	hasWand = "You've got your wand. Now leave me be. I say farewell, away with thee.",
	reward = "Thanks little hero for trying so hard. In the name of Lord Kurik here is your reward!",
	noReward = "I'm not yet impressed and just for the rhyme ask me again but another time.",
	-- own wording (no source)
	begin = "Kurik's challenge begins! Use your shapechanger on the white floor!",
	cycle = "Cycle %d of 8: use your shapechanger on the white floor! You have %d seconds.",
	tooSlow = "You were too slow. Kurik has no more use for you this time.",
	safe = "You are safe. Wait for the next cycle.",
	wrong = "This is not your teleporter.",
	notPremium = "Only premium adventurers may take Kurik's challenge.",
	ringFound = "You have found a shapeshifter ring.",
	chestEmpty = "The treasure chest is empty.",
	ringDead = "The ring does nothing. Kurik's challenge has not been won.",
}

local function log(fmt, ...)
	Seasonal.log("last_creep_standing: " .. fmt, ...)
end

local function inBox(pos, b)
	return pos and pos.x >= b.x1 and pos.x <= b.x2 and pos.y >= b.y1 and pos.y <= b.y2 and pos.z >= b.z1 and pos.z <= b.z2
end

local function fmtPos(p)
	return p and string.format("%d,%d,%d", p.x, p.y, p.z) or "-"
end

-- -----------------------------------------------------------------------------------------
-- World state
-- -----------------------------------------------------------------------------------------
local function currentWindow()
	return Seasonal.window(ID)
end

local function currentOcc()
	local w = currentWindow()
	return w and w.occ or 0
end

local function freshWorld(occ)
	return { occ = occ, held = 0, wins = 0, lastK = -1, result = 0, wonAt = 0, nextTs = 0, roundOn = false }
end

local function getWorld()
	local w = kv.scoped(ID):get("world")
	if type(w) ~= "table" then
		w = freshWorld(0)
	end
	for k, v in pairs(freshWorld(0)) do
		if w[k] == nil then
			w[k] = v
		end
	end
	return w
end

local function setWorld(w)
	local k = kv.scoped(ID)
	k:set("world", w)
	k:persist("world")
end

local function runningWorld()
	local w = getWorld()
	local occ = currentOcc()
	if occ ~= 0 and w.occ ~= occ and Seasonal.isActive(ID) then
		w = freshWorld(occ)
		setWorld(w)
		log("new occurrence %s", Seasonal.fmtTs(occ))
	end
	return w
end

-- -----------------------------------------------------------------------------------------
-- Live state (this process)
-- -----------------------------------------------------------------------------------------
LCS_LIVE = LCS_LIVE or { built = false, gen = 0, npc = nil, round = nil, puddles = {}, announced = -1 }
local LIVE = LCS_LIVE

-- The stage is map content (stage.otbm, loaded at server start on an event day): the teleporters, the side rooms
-- and the dummies are on the map. The script only needs where they are; the white start floor and the magic
-- floor are read from the loaded map (scanStage).
local Z = 11
local CENTER = P(33261, 32358, Z)
-- direction -> teleporter tile, side room centre and box (x1, y1, x2, y2)
local GATE_DATA = {
	N = { tp = { 33261, 32348 }, room = { 33261, 32342 }, box = { 33258, 32339, 33264, 32345 } }, -- Carniphila
	NE = { tp = { 33270, 32349 }, room = { 33276, 32343 }, box = { 33273, 32340, 33279, 32346 } }, -- Quara Hydromancer
	E = { tp = { 33271, 32358 }, room = { 33277, 32358 }, box = { 33274, 32355, 33280, 32361 } }, -- Lost Soul
	SE = { tp = { 33270, 32367 }, room = { 33276, 32373 }, box = { 33273, 32370, 33279, 32376 } }, -- Blightwalker
	S = { tp = { 33261, 32368 }, room = { 33261, 32374 }, box = { 33258, 32371, 33264, 32377 } }, -- Mutated Rat
	SW = { tp = { 33252, 32367 }, room = { 33246, 32373 }, box = { 33243, 32370, 33249, 32376 } }, -- Zombie
	W = { tp = { 33251, 32358 }, room = { 33245, 32358 }, box = { 33242, 32355, 33248, 32361 } }, -- Nightstalker
	NW = { tp = { 33252, 32349 }, room = { 33246, 32343 }, box = { 33243, 32340, 33249, 32346 } }, -- Pharaoh
}
local GATES, GATE_AT = {}, {}
for d, g in pairs(GATE_DATA) do
	GATES[d] = { tp = P(g.tp[1], g.tp[2], Z), room = P(g.room[1], g.room[2], Z), box = { x1 = g.box[1], y1 = g.box[2], x2 = g.box[3], y2 = g.box[4], z1 = Z, z2 = Z } }
	GATE_AT[g.tp[1] .. "," .. g.tp[2]] = d
end
local WHITE, MAGIC = {}, {}
local PUDDLES = {}
for _, o in ipairs({ { -3, -6 }, { 3, -6 }, { 6, -3 }, { 6, 3 }, { 3, 6 }, { -3, 6 }, { -6, 3 }, { -6, -3 } }) do
	PUDDLES[#PUDDLES + 1] = P(CENTER.x + o[1], CENTER.y + o[2], Z)
end

-- The central chamber (the box inside the eight teleporters): white floor 409 = start tiles, static floor 429 (or
-- a magic floor left over from a crash) = the floor that turns magic during a round.
local CHAMBER = { x1 = 33250, y1 = 32347, x2 = 33272, y2 = 32369 }
-- a dummy or a teleporter on the tile (the earth-face border pieces on the floor's edge do not count)
local EDGE = { [4417] = true, [4418] = true, [4425] = true }
local function hasBlocker(tile)
	for _, it in ipairs(tile:getItems() or {}) do
		if not EDGE[it:getId()] then
			return true
		end
	end
	return false
end

local function scanStage()
	if LIVE.built then
		return true
	end
	if not Seasonal.helpers.overlayLoaded(ID) or not Tile(CENTER) then
		return false
	end
	local white, magic = {}, {}
	for y = CHAMBER.y1, CHAMBER.y2 do
		for x = CHAMBER.x1, CHAMBER.x2 do
			local pos = P(x, y, Z)
			local tile = Tile(pos)
			local g = tile and tile:getGround()
			if g and not GATE_AT[x .. "," .. y] and not hasBlocker(tile) then
				local id = g:getId()
				if id == WHITE_FLOOR then
					white[#white + 1] = pos
				elseif id == STATIC_FLOOR or (id >= MAGIC_FIRST and id <= MAGIC_LAST) then
					magic[#magic + 1] = pos
				end
			end
		end
	end
	if #white == 0 then
		return false
	end
	WHITE, MAGIC = white, magic
	LIVE.built = true
	log("stage read from the map: %d white, %d magic floor tiles, %d gates", #WHITE, #MAGIC, #DIRS)
	return true
end

local function scanSoon(tries)
	if scanStage() or tries <= 0 or not Seasonal.isActive(ID) then
		return
	end
	addEvent(scanSoon, 3000, tries - 1)
end

local function placeCasper()
	if LIVE.npc and Npc(LIVE.npc) then
		return
	end
	local npc = Game.createNpc("Casper", POS.casper, false, true)
	if npc then
		npc:setMasterPos(POS.casper)
		LIVE.npc = npc:getId()
		log("Casper placed at %s", fmtPos(POS.casper))
	else
		Seasonal.warn("last_creep_standing: could not place Casper at %s", fmtPos(POS.casper))
	end
end

local function removeCasper()
	if LIVE.npc and Npc(LIVE.npc) then
		Npc(LIVE.npc):remove()
	end
	LIVE.npc = nil
end

local function casperUp()
	return LIVE.npc ~= nil and Npc(LIVE.npc) ~= nil
end

-- -----------------------------------------------------------------------------------------
-- The stage during a round: magic floor, slime puddles
-- -----------------------------------------------------------------------------------------
local function magicFloor(on)
	local n = 0
	for _, pos in ipairs(MAGIC) do
		local tile = Tile(pos)
		local g = tile and tile:getGround()
		if g then
			if on then
				g:transform(math.random(MAGIC_FIRST, MAGIC_LAST))
				g:decay()
				n = n + 1
			elseif g:getId() ~= STATIC_FLOOR then
				g:transform(STATIC_FLOOR)
				n = n + 1
			end
		end
	end
	return n
end

local function removePuddles()
	for _, cid in ipairs(LIVE.puddles) do
		local m = Monster(cid)
		if m then
			m:remove()
		end
	end
	LIVE.puddles = {}
end

local function spawnPuddles()
	removePuddles()
	for _, pos in ipairs(PUDDLES) do
		local m = Game.createMonster("Slime Puddle", pos, false, true)
		if m then
			LIVE.puddles[#LIVE.puddles + 1] = m:getId()
		end
	end
	return #LIVE.puddles
end

-- -----------------------------------------------------------------------------------------
-- Players
-- -----------------------------------------------------------------------------------------
local function playersIn(box)
	local out = {}
	for _, p in ipairs(Game.getPlayers()) do
		if inBox(p:getPosition(), box) then
			out[#out + 1] = p
		end
	end
	return out
end

local function setForm(player, d, ms)
	player:removeCondition(CONDITION_OUTFIT)
	local c = Condition(CONDITION_OUTFIT)
	c:setTicks(ms)
	c:setOutfit({ lookType = FORM[d].look })
	player:addCondition(c)
end

local function clearForm(player)
	player:removeCondition(CONDITION_OUTFIT)
end

local function randomWhite()
	return WHITE[math.random(#WHITE)] or CENTER
end

local function onWhite(pos)
	for _, p in ipairs(WHITE) do
		if p == pos then
			return true
		end
	end
	return false
end

local function guard(player, on)
	if on then
		player:registerEvent("LastCreepNoHarm")
	else
		player:unregisterEvent("LastCreepNoHarm")
	end
end

local function addForm(player, d)
	local pkv = player:kv():scoped("seasonal")
	local mask = tonumber(pkv:get("lcs-forms")) or 0
	local bit = FORM[d].bit
	if math.floor(mask / bit) % 2 == 0 then
		mask = mask + bit
		pkv:set("lcs-forms", mask)
	end
	if mask == 255 and not player:hasAchievement("Master Shapeshifter") then
		player:addAchievement("Master Shapeshifter")
		log("%s: Master Shapeshifter (all eight forms)", player:getName())
	end
	return mask
end

local function boxes(player)
	local v = player:kv():scoped("seasonal"):get("lcs-boxes")
	local occ = currentOcc()
	if type(v) ~= "table" or v.occ ~= occ then
		return { occ = occ, n = 0 }
	end
	return v
end

local function setBoxes(player, v)
	player:kv():scoped("seasonal"):set("lcs-boxes", v)
end

-- -----------------------------------------------------------------------------------------
-- The round
-- -----------------------------------------------------------------------------------------
local function roundStartTs(w, k)
	return w.startTs + FIRST_ROUND_S + k * ROUND_EVERY_S
end

local function roundCount(w)
	local n = 0
	while roundStartTs(w, n) < w.endTs do
		n = n + 1
	end
	return n
end

local function kick(player, e, why)
	clearForm(player)
	guard(player, false)
	player:teleportTo(POS.kick)
	POS.kick:sendMagicEffect(CONST_ME_TELEPORT)
	if why == "slow" then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.tooSlow)
	end
	log("%s out in cycle %d (%s, %d teleporters)", player:getName(), LIVE.round and LIVE.round.cycle or 0, why, e.entered)
end

local function blessWorld(w, why)
	if w.result == 1 then
		return false
	end
	w.result, w.wonAt = 1, os.time()
	setWorld(w)
	Game.broadcastMessage(MSG.blessed, MESSAGE_EVENT_ADVANCE)
	local ok, err = Seasonal.forceStart(BONUS_ID, BONUS_DAYS, os.time())
	if ok then
		Seasonal.evaluate(os.time(), { reason = "gm" })
	else
		Seasonal.warn("last_creep_standing: bonus start failed: %s", tostring(err))
	end
	log("the world won (%s): %d/%d rounds; respawn bonus for %d days (%s)", why, w.wins, w.held, BONUS_DAYS, ok and "started" or "failed")
	return true
end
L.blessWorld = blessWorld

local function endRound(won)
	local r = LIVE.round
	if not r then
		return
	end
	LIVE.round = nil
	magicFloor(false)
	removePuddles()
	local wo = runningWorld()
	if wo.roundOn then
		wo.roundOn = false
		setWorld(wo)
	end
	local boxed = 0
	for pid, e in pairs(r.all) do
		local p = Player(pid)
		if p and not e.bot and e.entered >= REWARD_MIN_TELEPORTS then -- Casper gives bots no box
			local b = boxes(p)
			b.n = b.n + 1
			setBoxes(p, b)
			boxed = boxed + 1
		end
	end
	local w = runningWorld()
	if r.counts then
		w.held = w.held + 1
		if won then
			w.wins = w.wins + 1
		end
		setWorld(w)
	end
	log("round %s %s: %d player(s), %d winner(s), %d reward box(es); world %d/%d won (%d needed)", tostring(r.k), won and "WON" or "lost", r.n, r.winners or 0, boxed, w.wins, w.held, ROUNDS_TO_WIN)
	if won and w.wins >= ROUNDS_TO_WIN then
		blessWorld(w, "rounds")
	end
end

local function beginCycle(c)
	local r = LIVE.round
	r.cycle, r.phase = c, "run"
	r.deadline = systemTime() + CYCLE_S[c] * 1000
	local n = 0
	for pid, e in pairs(r.active) do
		local p = Player(pid)
		if p then
			e.form, e.safe, e.wand = nil, false, false
			clearForm(p)
			local to = randomWhite()
			p:teleportTo(to)
			to:sendMagicEffect(CONST_ME_TELEPORT)
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format(MSG.cycle, c, CYCLE_S[c]))
			n = n + 1
		else
			r.active[pid] = nil
		end
	end
	log("round %s cycle %d: %d player(s), %d s", tostring(r.k), c, n, CYCLE_S[c])
end

local function startRound(k, counts)
	if LIVE.round then
		return false, "a round is running"
	end
	if not scanStage() then
		return false, "no stage"
	end
	local r = { k = k, counts = counts, active = {}, all = {}, n = 0, cycle = 0, bots = 0 }
	local carpet = playersIn(CARPET)
	local real, botsLeft = 0, 0
	for _, p in ipairs(carpet) do
		if not p:isBotPlayer() then
			real = real + 1
		end
	end
	for _, p in ipairs(carpet) do
		if p:isBotPlayer() and r.bots >= BOT_ROUND_CAP then
			botsLeft = botsLeft + 1
		elseif not p:isPremium() then
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.notPremium)
		else
			local e = { name = p:getName(), entered = 0, bot = p:isBotPlayer() }
			r.active[p:getId()] = e
			r.all[p:getId()] = e
			r.n = r.n + 1
			if e.bot then
				r.bots = r.bots + 1
			end
			guard(p, true)
		end
	end
	log("round %s carpet: %d real player(s), %d bot(s) taken, %d bot(s) left out (cap %d)", tostring(k), real, r.bots, botsLeft, BOT_ROUND_CAP)
	LIVE.round = r
	if r.n > 0 then
		local wo = runningWorld()
		wo.roundOn = true
		setWorld(wo)
	end
	if r.n == 0 then
		log("round %s: nobody on the carpet", tostring(k))
		endRound(false)
		return true, "nobody on the carpet: lost"
	end
	local tiles = magicFloor(true)
	local puddles = spawnPuddles()
	log("round %s started: %d player(s), %d magic tiles, %d slime puddles", tostring(k), r.n, tiles, puddles)
	for pid in pairs(r.active) do
		local p = Player(pid)
		if p then
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.begin)
		end
	end
	beginCycle(1)
	return true, string.format("round started with %d player(s)", r.n)
end
L.startRound = startRound

local function cycleDeadline()
	local r = LIVE.round
	local safe = 0
	for pid, e in pairs(r.active) do
		local p = Player(pid)
		if not p then
			r.active[pid] = nil
		elseif not e.safe then
			r.active[pid] = nil
			kick(p, e, "slow")
		else
			safe = safe + 1
		end
	end
	if safe == 0 then
		log("round %s cycle %d: nobody reached safety", tostring(r.k), r.cycle)
		endRound(false)
		return
	end
	r.phase = "wait"
	r.deadline = systemTime() + WAIT_S * 1000
	log("round %s cycle %d done: %d safe", tostring(r.k), r.cycle, safe)
end

local function waitOver()
	local r = LIVE.round
	if r.cycle < #CYCLE_S then
		beginCycle(r.cycle + 1)
		return
	end
	local winners = 0
	for pid, e in pairs(r.active) do
		local p = Player(pid)
		if p then
			clearForm(p)
			guard(p, false)
			p:teleportTo(POS.reward)
			POS.reward:sendMagicEffect(CONST_ME_TELEPORT)
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.mastered)
			winners = winners + 1
			log("%s mastered the challenge (%d teleporters)", p:getName(), e.entered)
		end
	end
	r.winners = winners
	endRound(winners > 0)
end

local function abortRound(why)
	local r = LIVE.round
	if not r then
		return
	end
	for pid, e in pairs(r.active) do
		local p = Player(pid)
		if p then
			kick(p, e, why)
		end
	end
	r.active = {}
	r.counts = false
	endRound(false)
end

local function roundTick()
	local r = LIVE.round
	if not r then
		return
	end
	if systemTime() < r.deadline then
		return
	end
	if r.phase == "run" then
		cycleDeadline()
	else
		waitOver()
	end
end

local function scheduleTick()
	local win = currentWindow()
	if not win or not win.active or not win.startTs or win.startTs == 0 then
		return
	end
	local w = runningWorld()
	local now = os.time()
	local n = roundCount(win)
	local nextTs = 0
	for k = math.max(0, w.lastK + 1), n - 1 do
		local ts = roundStartTs(win, k)
		if ts > now or (now - ts <= MISSED_AFTER_S) then
			nextTs = ts
			break
		end
	end
	if LIVE.gmNextTs and LIVE.gmNextTs > now - 5 and (nextTs == 0 or LIVE.gmNextTs < nextTs) then
		nextTs = LIVE.gmNextTs
	end
	if (tonumber(w.nextTs) or 0) ~= nextTs then
		w.nextTs = nextTs
		setWorld(w)
	end
	for k = math.max(0, w.lastK + 1), n - 1 do
		local ts = roundStartTs(win, k)
		if now >= ts - ANNOUNCE_BEFORE_S and now < ts and LIVE.announced ~= k then
			LIVE.announced = k
			Game.broadcastMessage(MSG.announce, MESSAGE_EVENT_ADVANCE)
			log("round %d announced (starts %s)", k, Seasonal.fmtTs(ts))
		end
		if now >= ts then
			w.lastK = k
			setWorld(w)
			if now - ts > MISSED_AFTER_S then
				w.held = w.held + 1
				setWorld(w)
				log("round %d missed (server down at %s): lost", k, Seasonal.fmtTs(ts))
			elseif LIVE.round then
				log("round %d skipped: another round is running", k)
			else
				startRound(k, true)
			end
		else
			break
		end
	end
end

local function tick(gen)
	if gen ~= LIVE.gen or not Seasonal.isActive(ID) then
		return
	end
	local ok, err = pcall(function()
		roundTick()
		LIVE.tickN = (LIVE.tickN or 0) + 1
		if LIVE.tickN % 4 == 0 then
			scheduleTick()
		end
	end)
	if not ok then
		Seasonal.warn("last_creep_standing: tick failed: %s", tostring(err))
	end
	addEvent(tick, TICK_MS, gen)
end

local function startTick()
	LIVE.gen = LIVE.gen + 1
	addEvent(tick, TICK_MS, LIVE.gen)
end

-- -----------------------------------------------------------------------------------------
-- Shapechanger, teleporters, chest, reward box
-- -----------------------------------------------------------------------------------------
local wand = Action()
function wand.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	local r = LIVE.round
	local e = r and r.active[player:getId()]
	if not e or r.phase ~= "run" or e.safe or e.wand or not onWhite(player:getPosition()) then
		log("%s used the shapechanger: nothing happens (%s)", player:getName(), not e and "not in a round" or (r.phase ~= "run" and "between cycles" or (e.safe and "already safe" or (e.wand and "already changed" or "not on the white floor"))))
		return false
	end
	local d = DIRS[math.random(#DIRS)]
	e.form, e.wand = d, true
	setForm(player, d, (CYCLE_S[r.cycle] + WAIT_S + 5) * 1000)
	player:getPosition():sendMagicEffect(CONST_ME_MAGIC_GREEN)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, FORM[d].name)
	log("%s changed into %s (%s) in cycle %d", player:getName(), FORM[d].name, d, r.cycle)
	return true
end
wand:id(SHAPECHANGER)
wand:register()

local gate = MoveEvent()
function gate.onStepIn(creature, item, position, fromPosition)
	local player = creature:getPlayer()
	if not player then
		return true
	end
	local d = GATE_AT[position.x .. "," .. position.y]
	local r = LIVE.round
	local e = r and r.active[player:getId()]
	if d and e and r.phase == "run" and not e.safe and e.form == d then
		e.safe = true
		e.entered = e.entered + 1
		local mask = addForm(player, d)
		player:teleportTo(GATES[d].room)
		GATES[d].room:sendMagicEffect(CONST_ME_TELEPORT)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.safe)
		local done = 0
		for _, f in pairs(FORM) do
			if math.floor(mask / f.bit) % 2 == 1 then
				done = done + 1
			end
		end
		log("%s entered the %s teleporter as %s in cycle %d (forms %d/8)", player:getName(), d, FORM[d].name, r.cycle, done)
		return true
	end
	player:teleportTo(fromPosition, true)
	fromPosition:sendMagicEffect(CONST_ME_ENERGYHIT)
	if e then
		player:sendTextMessage(MESSAGE_FAILURE, MSG.wrong)
		log("%s refused at the %s teleporter (form %s)", player:getName(), tostring(d), tostring(e.form))
	end
	return true
end
gate:type("stepin")
for _, g in pairs(GATES) do
	gate:position(g.tp)
end
gate:register()

local chest = Action()
function chest.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	if not Seasonal.isActive(ID) or player:isBotPlayer() then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.chestEmpty)
		return true
	end
	if not Seasonal.claim(player, ID, "ring") then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.chestEmpty)
		log("%s: the chest is empty (ring already taken)", player:getName())
		return true
	end
	player:addItem(RING[1], 1)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, MSG.ringFound)
	log("%s took a shapeshifter ring", player:getName())
	return true
end
chest:aid(CHEST_AID)
chest:register()

local box = Action()
function box.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	local roll = math.random(100)
	local id, count
	if roll <= 2 then
		id, count = BOOTS_OF_HASTE, 1
	elseif roll <= 20 then
		id, count = TIME_RING, 1
	else
		id, count = CHAMELEON, math.random(4, 16)
	end
	local pos = player:getPosition()
	item:remove(1)
	player:addItem(id, count)
	pos:sendMagicEffect(CONST_ME_GIFT_WRAPS)
	log("%s opened a reward box: %d x %d", player:getName(), count, id)
	return true
end
box:id(REWARD_BOX)
box:register()

-- -----------------------------------------------------------------------------------------
-- Shapeshifter Ring: works while the world's bonus runs
-- -----------------------------------------------------------------------------------------
-- items.xml already gives 907/908 the stock ring equip handler (it starts the 10 hours), so a Lua equip event
-- would be a duplicate: a 60 s global event shifts everyone who wears one while the bonus runs. The shape lasts
-- 60 minutes, so it stays that long after the ring comes off.
local function ringShift(player, why)
	if not Seasonal.isActive(BONUS_ID) then
		if why == "gm" then
			player:sendTextMessage(MESSAGE_FAILURE, MSG.ringDead)
			log("%s put on a shapeshifter ring: dead (the world has not won)", player:getName())
		end
		return nil
	end
	local d = DIRS[math.random(#DIRS)]
	setForm(player, d, RING_AFTER_MS)
	player:getPosition():sendMagicEffect(CONST_ME_MAGIC_GREEN)
	if why == "gm" then
		log("%s put on a shapeshifter ring: %s", player:getName(), FORM[d].name)
	end
	return d
end

local ringTick = GlobalEvent("LastCreepRing")
function ringTick.onThink(interval)
	if not Seasonal.isActive(BONUS_ID) then
		return true
	end
	local n = 0
	for _, p in ipairs(Game.getPlayers()) do
		local ring = p:getSlotItem(CONST_SLOT_RING)
		if ring and (ring:getId() == RING[1] or ring:getId() == RING[2]) and not inBox(p:getPosition(), STAGE) then
			ringShift(p, "tick")
			n = n + 1
		end
	end
	if n > 0 then
		log("ring: %d player(s) shifted", n)
	end
	return true
end
ringTick:interval(RING_SHIFT_MS)
ringTick:register()

-- -----------------------------------------------------------------------------------------
-- Casper
-- -----------------------------------------------------------------------------------------
function L.casperChange(npc, player)
	if not Seasonal.isActive(ID) then
		return MSG.hasWand
	end
	local pkv = player:kv():scoped("seasonal")
	if pkv:get("lcs-wand") then
		log("%s asked for a second shapechanger", player:getName())
		return MSG.hasWand
	end
	pkv:set("lcs-wand", true)
	player:addItem(SHAPECHANGER, 1)
	log("%s got a shapechanger", player:getName())
	return MSG.giveWand
end

function L.casperReward(npc, player)
	if player:isBotPlayer() or not Seasonal.isActive(ID) then
		return MSG.noReward
	end
	local b = boxes(player)
	if b.n <= 0 then
		log("%s asked for a reward: none earned", player:getName())
		return MSG.noReward
	end
	b.n = b.n - 1
	setBoxes(player, b)
	player:addItem(REWARD_BOX, 1)
	log("%s got a reward box (%d left)", player:getName(), b.n)
	return MSG.reward
end

-- -----------------------------------------------------------------------------------------
-- Nobody gets hurt on the stage; login on the stage / in the reward room
-- -----------------------------------------------------------------------------------------
local noHarm = CreatureEvent("LastCreepNoHarm")
function noHarm.onHealthChange(creature, attacker, primaryDamage, primaryType, secondaryDamage, secondaryType, origin)
	if primaryType ~= COMBAT_HEALING and inBox(creature:getPosition(), STAGE) then
		return 0, primaryType, 0, secondaryType
	end
	return primaryDamage, primaryType, secondaryDamage, secondaryType
end
noHarm:register()

local login = CreatureEvent("SeasonalLastCreepLogin")
function login.onLogin(player)
	local pos = player:getPosition()
	if inBox(pos, STAGE) or (inBox(pos, REWARD_ROOM) and not Seasonal.isActive(ID)) then
		clearForm(player)
		player:teleportTo(POS.kick)
		log("%s logged in at %s: moved to %s", player:getName(), fmtPos(pos), fmtPos(POS.kick))
	end
	return true
end
login:register()

-- -----------------------------------------------------------------------------------------
-- Calendar hooks
-- -----------------------------------------------------------------------------------------
local function materialise()
	scanSoon(10)
	placeCasper()
end

local function teardown()
	LIVE.gen = LIVE.gen + 1
	abortRound("closed")
	removeCasper()
	magicFloor(false)
	removePuddles()
	local n = 0
	for _, box in ipairs({ STAGE, REWARD_ROOM }) do
		for _, p in ipairs(playersIn(box)) do
			clearForm(p)
			p:teleportTo(POS.kick)
			n = n + 1
		end
	end
	log("closed: Casper removed, %d player(s) brought back to Casper's room", n)
end

Seasonal.content(ID, {
	-- the event map: loaded at a server start on a day the event is on, never removed (Seasonal overlay)
	overlay = {
		area = "last_creep_standing",
		map = DIR .. "stage.otbm",
	},
	onStart = function(ctx)
		setWorld(freshWorld(ctx.occ))
		log("started occurrence %s, ends %s", Seasonal.fmtTs(ctx.occ), Seasonal.fmtTs(ctx.endTs))
	end,
	onActive = function(ctx)
		local w = runningWorld()
		materialise()
		startTick()
		local win = currentWindow()
		log("active (%s): %d/%d rounds won of %d held, %d rounds in the window, next round %s, stage %s, Casper %s", ctx.boot and "boot" or tostring(ctx.reason), w.wins, ROUNDS_TO_WIN, w.held, win and roundCount(win) or 0, win and Seasonal.fmtTs(roundStartTs(win, w.lastK + 1)) or "-", LIVE.built and "built" or "missing", casperUp() and "up" or "missing")
	end,
	onInactive = function()
		teardown()
	end,
	onEnd = function(ctx)
		local w = getWorld()
		teardown()
		log("ended: %d/%d rounds won (%d needed): %s", w.wins, w.held, ROUNDS_TO_WIN, w.result == 1 and "the world won" or "Kurik is unimpressed")
	end,
})

-- -----------------------------------------------------------------------------------------
-- /event (lib/command.lua): info, areas, test actions
-- -----------------------------------------------------------------------------------------
local function infoLine(player)
	local w = runningWorld()
	local r = LIVE.round
	local e = r and player and r.active[player:getId()]
	local win = currentWindow()
	local players = 0
	for _ in pairs(r and r.active or {}) do
		players = players + 1
	end
	local mine = "-"
	if player then
		mine = string.format("forms=%d boxes=%d puddles=%d pos=%s", tonumber(player:kv():scoped("seasonal"):get("lcs-forms")) or 0, boxes(player).n, #LIVE.puddles, fmtPos(player:getPosition()))
	end
	return string.format("active=%s occ=%s rounds=%d won=%d/%d need=%d result=%d bonus=%s casper=%s built=%s round=%s cycle=%d phase=%s players=%d form=%s safe=%s %s", tostring(Seasonal.isActive(ID)), Seasonal.fmtTs(w.occ), win and win.active and roundCount(win) or 0, w.wins, w.held, ROUNDS_TO_WIN, w.result, tostring(Seasonal.isActive(BONUS_ID)), tostring(casperUp()), tostring(LIVE.built), r and tostring(r.k) or "-", r and r.cycle or 0, r and r.phase or "-", players, e and tostring(e.form) or "-", e and tostring(e.safe) or "-", mine)
end

Seasonal.gm(ID, {
	aliases = { "lcs" },
	info = function(player)
		return infoLine(player)
	end,
	areas = function()
		local list = {
			{ name = "Casper's room (carpet)", box = CARPET },
			{ name = "reward room", box = REWARD_ROOM },
			-- stage.otbm
			{ name = "Casper's room dummies", positions = { P(33261, 32354, 9), P(33268, 32354, 9), P(33268, 32360, 9), P(33268, 32366, 9), P(33261, 32366, 9), P(33254, 32366, 9), P(33254, 32360, 9), P(33254, 32354, 9) } },
			{ name = "stage centre", pos = CENTER },
		}
		if #WHITE > 0 then
			list[#list + 1] = { name = "stage white floor", positions = WHITE }
		end
		for _, d in ipairs({ "N", "NE", "E", "SE", "S", "SW", "W", "NW" }) do
			local g = GATES[d]
			if g then
				list[#list + 1] = { name = "teleporter " .. d, pos = g.tp }
				list[#list + 1] = { name = "side room " .. d, pos = g.room }
			end
		end
		return list
	end,
	actions = {
		round = {
			usage = "[delayS]",
			run = function(_, args)
				if not Seasonal.isActive(ID) then
					return "the event is not running"
				end
				local delay = math.max(0, tonumber(args[1]) or 15)
				Game.broadcastMessage(MSG.announce, MESSAGE_EVENT_ADVANCE)
				-- the bot engine reads the start from the world KV (nextTs), as for a scheduled round
				LIVE.gmNextTs = os.time() + delay
				local w = runningWorld()
				w.nextTs = LIVE.gmNextTs
				setWorld(w)
				addEvent(function()
					local ok, why = startRound("gm", true)
					LIVE.gmNextTs = nil
					log("GM round: %s", tostring(why))
				end, delay * 1000)
				return string.format("round in %d s", delay)
			end,
		},
		form = {
			usage = "<N|NE|E|SE|S|SW|W|NW>",
			run = function(player, args)
				local d = (args[1] or ""):upper()
				if not FORM[d] then
					return "usage: form <N|NE|E|SE|S|SW|W|NW>"
				end
				local r = LIVE.round
				local e = r and player and r.active[player:getId()]
				if e and r.phase == "run" and not e.safe then
					e.form, e.wand = d, true
					setForm(player, d, (CYCLE_S[r.cycle] + WAIT_S + 5) * 1000)
					return "form " .. d .. " (" .. FORM[d].name .. ")"
				end
				return "not in a running cycle"
			end,
		},
		ring = {
			run = function(player)
				if not player then
					return "needs a player"
				end
				local d = ringShift(player, "gm")
				return d and ("ring form " .. FORM[d].name) or "ring dead"
			end,
		},
		wins = {
			usage = "<n>",
			run = function(_, args)
				if not tonumber(args[1]) then
					return "usage: wins <n>"
				end
				local w = runningWorld()
				w.wins = tonumber(args[1])
				w.held = math.max(w.held, w.wins)
				setWorld(w)
				return string.format("wins %d/%d", w.wins, w.held)
			end,
		},
		reset = {
			run = function(player)
				abortRound("reset")
				setWorld(freshWorld(currentOcc()))
				LIVE.announced = -1
				if player then
					local pkv = player:kv():scoped("seasonal")
					pkv:remove("lcs-wand")
					pkv:remove("lcs-forms")
					pkv:remove("lcs-boxes")
					pkv:remove(ID .. "-ring")
					player:removeAchievement("Master Shapeshifter")
				end
				return "reset (world, your own lcs keys and Master Shapeshifter)"
			end,
		},
		tile = {
			usage = "<x,y,z>",
			run = function(_, args)
				local spec = args[1] or ""
				local x, y, z = spec:match("(%d+),(%d+),(%d+)")
				local tile = x and Tile(P(tonumber(x), tonumber(y), tonumber(z)))
				local ids = {}
				for _, it in ipairs(tile and tile:getItems() or {}) do
					ids[#ids + 1] = tostring(it:getId()) .. (it:getActionId() > 0 and ("/aid" .. it:getActionId()) or "")
				end
				local ground = tile and tile:getGround()
				return string.format("tile %s: %s items %s", spec, ground and ("ground " .. ground:getId()) or "no ground", #ids > 0 and table.concat(ids, ",") or "-")
			end,
		},
	},
})
