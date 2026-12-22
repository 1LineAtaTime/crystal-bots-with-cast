--[[
	Helpers for event content that comes and goes with data/XML/events.xml.

	AnnualEvents.loadOverlay(id, overlay) loads an event's own map at startup and places the
	creatures of its spawn files: Game.loadMap reads no spawn files, so the monsters are spawned and
	respawned from here (every 10 s while the event is on) and the NPCs are placed once.

	overlay = {
		area = "percht_island",            -- two events on the same area are refused
		map = "<path>.otbm",               -- or maps = { "<a>.otbm", "<b>.otbm" } (in this order)
		monsters = "<path>-monster.xml",   -- optional
		npcs = "<path>-npc.xml",           -- optional
	}

	Call it from onStartup while the event is active. The maps stay until the next restart. The
	state lives in globals, so /reload scripts keeps it.
]]

AnnualEvents = AnnualEvents or { loaded = {}, areas = {}, tokens = {} }

local RESPAWN_CHECK = 10 * 1000
local POPULATE_DELAY = 5 * 1000

local function readFile(path)
	local file = io.open(path, "rb")
	if not file then
		return nil
	end
	local text = file:read("*a")
	file:close()
	return text
end

local function attributes(tag)
	local result = {}
	for key, value in tag:gmatch('([%w_]+)%s*=%s*"([^"]*)"') do
		result[key] = value
	end
	return result
end

-- Reads a map editor spawn file (<monsters> or <npcs>): { { name, x, y, z, spawntime }, ... }
function AnnualEvents.parseSpawnFile(path, tagName)
	local xml = readFile(path)
	if not xml then
		return nil, "cannot read " .. tostring(path)
	end
	local points = {}
	for head, body in xml:gmatch("<" .. tagName .. "%s+(centerx[^>]-)>(.-)</" .. tagName .. ">") do
		local center = attributes(head)
		local cx, cy, cz = tonumber(center.centerx), tonumber(center.centery), tonumber(center.centerz)
		for child in body:gmatch("<" .. tagName .. "%s+([^>]-)/>") do
			local a = attributes(child)
			if a.name and cx then
				points[#points + 1] = {
					name = a.name,
					x = cx + (tonumber(a.x) or 0),
					y = cy + (tonumber(a.y) or 0),
					z = tonumber(a.z) or cz,
					spawntime = tonumber(a.spawntime) or 60,
				}
			end
		end
	end
	return points
end

local function respawn(id, token, points)
	if AnnualEvents.tokens[id] ~= token or not EventsScheduler.isActive(id) then
		return
	end
	local now = os.time()
	local rate = math.max((SCHEDULE_SPAWN_RATE or 100) / 100, 0.01)
	for _, point in ipairs(points) do
		if not (point.cid and Creature(point.cid)) then
			if point.cid then
				point.cid, point.diedAt = nil, now
			end
			if not point.diedAt or now - point.diedAt >= point.spawntime / rate then
				local monster = Game.createMonster(point.name, Position(point.x, point.y, point.z), false, true)
				if monster then
					point.cid, point.diedAt = monster:getId(), nil
				end
			end
		end
	end
	addEvent(respawn, RESPAWN_CHECK, id, token, points)
end

function AnnualEvents.overlayLoaded(id)
	return AnnualEvents.loaded[id] == true
end

function AnnualEvents.loadOverlay(id, overlay)
	if AnnualEvents.loaded[id] then
		return true
	end
	if overlay.area and AnnualEvents.areas[overlay.area] and AnnualEvents.areas[overlay.area] ~= id then
		logger.warn("[Annual Events] {}: the area '{}' is already used by '{}'", id, overlay.area, AnnualEvents.areas[overlay.area])
		return false
	end
	local maps = overlay.maps or { overlay.map }
	for _, map in ipairs(maps) do
		if not readFile(map) then
			logger.warn("[Annual Events] {}: map {} not found", id, map)
			return false
		end
	end
	if overlay.area then
		AnnualEvents.areas[overlay.area] = id
	end
	for _, map in ipairs(maps) do
		Game.loadMap(map)
	end
	AnnualEvents.loaded[id] = true

	local monsters = overlay.monsters and AnnualEvents.parseSpawnFile(overlay.monsters, "monster") or {}
	local npcs = overlay.npcs and AnnualEvents.parseSpawnFile(overlay.npcs, "npc") or {}
	local token = os.time() .. ":" .. math.random(1, 1000000)
	AnnualEvents.tokens[id] = token
	-- Game.loadMap runs on the dispatcher: place the creatures once the map is in
	addEvent(function()
		local placed = 0
		for _, n in ipairs(npcs) do
			local position = Position(n.x, n.y, n.z)
			local npc = Game.createNpc(n.name, position, false, true)
			if npc then
				npc:setMasterPos(position)
				placed = placed + 1
			end
		end
		respawn(id, token, monsters)
		logger.info("[Annual Events] {}: {} loaded ({}/{} NPCs, {} monster spawns)", id, table.concat(maps, ", "), placed, #npcs, #monsters)
	end, POPULATE_DELAY)
	return true
end

-- Stops the respawn of an event's monsters (a GM /event stop); the map stays until the restart.
function AnnualEvents.stopOverlay(id)
	AnnualEvents.tokens[id] = nil
end
