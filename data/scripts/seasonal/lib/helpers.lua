--[[
	Seasonal events: the three content helpers. Everything else is a plain hook.

	Declared in an event's content (Seasonal.content(id, { ... })):

	npcs = { { name = "Valentina", pos = { x = 1, y = 2, z = 7 } }, ... }
	    spawned on onActive (every boot inside the window), removed on onInactive.

	waves = {
	    monster = "Grynch Clan Goblin", size = 25, interval = 3600, firstDelay = 60,
	    cities = { { name = "Thais", from = { x, y, z }, to = { x, y, z } }, ... },
	    messages = { { delay = 0, text = "... %s ..." }, ... },   -- %s = city name
	}
	    a timed wave loop in a random city while the event is active (replaces the wave code
	    that Crystal's seasonal scripts copy three times).

	overlay = {
	    area = "percht_island",            -- two active overlays on one area = refused (assert)
	    map = "<path>.otbm",               -- or maps = { "<a>.otbm", "<b>.otbm" } (loaded in order)
	    monsters = "<path>-monster.xml",   -- optional: spawned + respawned from Lua, because
	    npcs = "<path>-npc.xml",           --   Game.loadMap loads no spawn files (game.cpp)
	}
	    BOOT ONLY (owner rule, 2026-12-16): the maps load when the server starts on a day the event
	    is on at any time of that server day (running at boot, or starting before the next server
	    save), like a normal map. They are never loaded live and never removed: not at the
	    event's end, only by the next daily restart, which loads them again only if the event is on
	    that day. NPCs/monsters of the overlay are placed while the event is active.
]]

return function(S)
	local H = {}
	S.helpers = H

	SEASONAL_SPAWNED = SEASONAL_SPAWNED or {} -- id -> { npcIds = {}, overlay = {...} }
	local spawned = SEASONAL_SPAWNED

	local function P(p)
		return Position(p.x or p[1], p.y or p[2], p.z or p[3])
	end

	-- -----------------------------------------------------------------------------------------
	-- npcs
	-- -----------------------------------------------------------------------------------------
	function H.spawnNpcs(id, list)
		spawned[id] = spawned[id] or {}
		local ids = {}
		for _, n in ipairs(list) do
			local npc = Game.createNpc(n.name, P(n.pos), false, true)
			if npc then
				npc:setMasterPos(P(n.pos))
				ids[#ids + 1] = npc:getId()
			else
				S.warn("%s: could not place NPC %s at %d,%d,%d", id, n.name, n.pos.x, n.pos.y, n.pos.z)
			end
		end
		spawned[id].npcIds = ids
		S.log("%s: %d NPC(s) placed", id, #ids)
	end

	function H.removeNpcs(id)
		local s = spawned[id]
		if not s or not s.npcIds then
			return
		end
		for _, cid in ipairs(s.npcIds) do
			local npc = Npc(cid)
			if npc then
				npc:getPosition():sendMagicEffect(CONST_ME_POFF)
				npc:remove()
			end
		end
		s.npcIds = nil
	end

	-- -----------------------------------------------------------------------------------------
	-- cityWaves
	-- -----------------------------------------------------------------------------------------
	local function spawnWave(w, city)
		local zMin, zMax = math.min(city.from.z, city.to.z), math.max(city.from.z, city.to.z)
		local n = 0
		for _ = 1, w.size or 10 do
			local pos = Position(math.random(city.from.x, city.to.x), math.random(city.from.y, city.to.y), math.random(zMin, zMax))
			if Game.createMonster(w.monster, pos, false, false) then
				n = n + 1
			end
		end
		return n
	end

	function H.startWaves(id, w)
		spawned[id] = spawned[id] or {}
		local token = os.time() .. ":" .. math.random(1, 1e6)
		spawned[id].waveToken = token
		local function tick()
			if not spawned[id] or spawned[id].waveToken ~= token or not S.isActive(id) then
				return
			end
			local city = w.cities[math.random(#w.cities)]
			for _, m in ipairs(w.messages or {}) do
				addEvent(function()
					if spawned[id] and spawned[id].waveToken == token then
						Game.broadcastMessage(string.format(m.text, city.name), MESSAGE_EVENT_ADVANCE)
					end
				end, (m.delay or 0) * 1000)
			end
			local n = spawnWave(w, city)
			S.log("%s: wave of %d %s in %s", id, n, w.monster, city.name)
			addEvent(tick, (w.interval or 3600) * 1000)
		end
		addEvent(tick, (w.firstDelay or 60) * 1000)
	end

	function H.stopWaves(id)
		if spawned[id] then
			spawned[id].waveToken = nil
		end
	end

	-- -----------------------------------------------------------------------------------------
	-- overlay (boot only) with Lua-driven spawns
	-- -----------------------------------------------------------------------------------------
	local function readFile(path)
		local f = io.open(path, "rb")
		if not f then
			return nil
		end
		local s = f:read("*a")
		f:close()
		return s
	end

	local function attrs(tag)
		local t = {}
		for k, v in tag:gmatch('([%w_]+)%s*=%s*"([^"]*)"') do
			t[k] = v
		end
		return t
	end

	-- Parses an RME spawn file (<monsters>/<npcs>): blocks with centerx/y/z and children with
	-- name + x/y offsets (+ z, spawntime). Returns { { name, x, y, z, spawntime } }.
	function H.parseSpawnFile(path, tagName)
		local xml = readFile(path)
		if not xml then
			return nil, "cannot read " .. tostring(path)
		end
		local out = {}
		for head, body in xml:gmatch("<" .. tagName .. "%s+(centerx[^>]-)>(.-)</" .. tagName .. ">") do
			local c = attrs(head)
			local cx, cy, cz = tonumber(c.centerx), tonumber(c.centery), tonumber(c.centerz)
			for child in body:gmatch("<" .. tagName .. "%s+([^>]-)/>") do
				local a = attrs(child)
				if a.name and cx then
					out[#out + 1] = {
						name = a.name,
						x = cx + (tonumber(a.x) or 0),
						y = cy + (tonumber(a.y) or 0),
						z = tonumber(a.z) or cz,
						spawntime = tonumber(a.spawntime) or 60,
					}
				end
			end
		end
		return out
	end

	local RESPAWN_CHECK_MS = 10000

	local function overlaySpawnLoop(id, token, points, first)
		local s = spawned[id]
		if not s or not s.overlay or s.overlay.token ~= token or not S.isActive(id) then
			return
		end
		local now = os.time()
		local rate = (SCHEDULE_SPAWN_RATE or 100) / 100
		for _, p in ipairs(points) do
			local alive = p.cid and Creature(p.cid)
			if not alive then
				if p.cid then
					p.cid, p.diedAt = nil, now
				end
				if not p.diedAt or now - p.diedAt >= p.spawntime / math.max(rate, 0.01) then
					local m = Game.createMonster(p.name, Position(p.x, p.y, p.z), false, true)
					if m then
						p.cid, p.diedAt = m:getId(), nil
					end
				end
			end
		end
		if first then
			local up = 0
			for _, p in ipairs(points) do
				if p.cid then
					up = up + 1
				end
			end
			S.log("%s: overlay monsters up %d/%d (Lua respawn every %ds check)", id, up, #points, RESPAWN_CHECK_MS / 1000)
		end
		addEvent(overlaySpawnLoop, RESPAWN_CHECK_MS, id, token, points, false)
	end

	local function overlayMaps(o)
		return o.maps or { o.map }
	end

	-- id -> true once its overlay maps are loaded in this process (they stay until the restart)
	SEASONAL_OVERLAY_LOADED = SEASONAL_OVERLAY_LOADED or {}

	-- Boot: load the overlay maps of an event that is on today (runtime.evaluate, reason "boot").
	function H.loadOverlayMaps(id, o, why)
		if SEASONAL_OVERLAY_LOADED[id] then
			return true
		end
		SEASONAL_OVERLAY_AREAS = SEASONAL_OVERLAY_AREAS or {}
		if o.area and SEASONAL_OVERLAY_AREAS[o.area] and SEASONAL_OVERLAY_AREAS[o.area] ~= id then
			S.warn("%s: overlay area '%s' is already taken by '%s' - refusing to stack overlays", id, o.area, SEASONAL_OVERLAY_AREAS[o.area])
			return false
		end
		local maps = overlayMaps(o)
		for _, m in ipairs(maps) do
			local f = io.open(m, "rb")
			if not f then
				S.warn("%s: overlay map %s not found", id, m)
				return false
			end
			f:close()
		end
		if o.area then
			SEASONAL_OVERLAY_AREAS[o.area] = id
		end
		for _, m in ipairs(maps) do
			Game.loadMap(m)
		end
		SEASONAL_OVERLAY_LOADED[id] = true
		S.log("%s: overlay maps loaded at server start (%s): %s", id, why or "event day", table.concat(maps, ", "))
		return true
	end

	function H.overlayLoaded(id)
		return SEASONAL_OVERLAY_LOADED[id] == true
	end

	function H.loadOverlay(id, o, ctx)
		if not SEASONAL_OVERLAY_LOADED[id] then
			if ctx.boot then
				H.loadOverlayMaps(id, o, "active at boot")
			end
			if not SEASONAL_OVERLAY_LOADED[id] then
				S.log("%s: overlay %s not in this process (maps load only at a server start on an event day)", id, o.area or table.concat(overlayMaps(o), ", "))
				return
			end
		end
		spawned[id] = spawned[id] or {}
		local token = os.time() .. ":" .. math.random(1, 1e6)
		spawned[id].overlay = { token = token }
		local mons = o.monsters and H.parseSpawnFile(o.monsters, "monster") or {}
		local npcs = o.npcs and H.parseSpawnFile(o.npcs, "npc") or {}
		S.log("%s: overlay %s populating (%d monster spawns, %d NPCs from Lua)", id, o.area or table.concat(overlayMaps(o), ", "), #mons, #npcs)
		-- Game.loadMap runs on the dispatcher: populate once the map is in place
		addEvent(function()
			if not spawned[id] or not spawned[id].overlay or spawned[id].overlay.token ~= token or not S.isActive(id) then
				return
			end
			local placed = 0
			for _, n in ipairs(npcs) do
				local npc = Game.createNpc(n.name, Position(n.x, n.y, n.z), false, true)
				if npc then
					npc:setMasterPos(Position(n.x, n.y, n.z))
					placed = placed + 1
				end
			end
			S.log("%s: overlay populated (%d/%d NPCs, %d monster spawn points)", id, placed, #npcs, #mons)
			overlaySpawnLoop(id, token, mons, true)
		end, (o.populateDelay or 5) * 1000)
	end

	function H.stopOverlay(id)
		if spawned[id] then
			spawned[id].overlay = nil
		end
	end

	-- -----------------------------------------------------------------------------------------
	-- Wiring into the runtime's hook calls
	-- -----------------------------------------------------------------------------------------
	S.helperHooks = {
		onActive = function(def, spec, ctx)
			if spec.npcs then
				H.spawnNpcs(def.id, spec.npcs)
			end
			if spec.waves then
				H.startWaves(def.id, spec.waves)
			end
			if spec.overlay then
				H.loadOverlay(def.id, spec.overlay, ctx)
			end
		end,
		onInactive = function(def, spec, ctx)
			if spec.npcs then
				H.removeNpcs(def.id)
			end
			if spec.waves then
				H.stopWaves(def.id)
			end
			if spec.overlay then
				H.stopOverlay(def.id)
			end
		end,
	}

	return H
end
