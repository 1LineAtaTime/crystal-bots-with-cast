-- FORK(bot) #5 / #71: Cyclopedia area index shared by area music and the bot engine's city rule.
--
-- Source of the geometry: the Discovery System (data/scripts/discovery_geometry.lua = the client's
-- own subarea masks, plus the floor overrides in discovery_system.lua), the same footprints behind
-- "You have entered/left <subarea>". discovery_system.lua hands its finished subarea list to
-- WorldAreas.register(), which pushes it into the C++ index (src/game/zones/world_areas.hpp) with
-- the city flags and city boxes below, then builds it. Lookups: Game.getWorldArea(pos) in Lua,
-- g_worldAreas().find()/isCity() in C++.
--
-- Music ids are MusicTemplate ids of the client sounds .dat (the u16 a 0x85 type-1 packet carries).
-- They were decoded from sounds-5941...dat (CrystalOTC data/sounds, = the 15.30 CipSoft bank) and
-- matched byte-for-byte (md5) against the official soundtrack (research/TibiaSoundtrack.zip);
-- the official data "officially:Projects/Sounds" names the same sound ids (719 Ab'Dendriel ... 774 Marapur).

WorldAreas = WorldAreas or {}

-- MusicTemplate id -> official track name (sound id in the .dat in brackets)
WorldAreas.TRACKS = {
	[7] = "Tibia Anthem (title, sound 1)",
	[8] = "Tiquanda (561)",
	[10] = "Ab'Dendriel (719)",
	[11] = "Carlin (720)",
	[12] = "Darama (721)",
	[13] = "Edron (722)",
	[14] = "Zao / Secluded Island (723)",
	[15] = "Feyrist (724)",
	[16] = "Quirefang and More (725)",
	[17] = "Kazordoon (726)",
	[18] = "Oramond / Rathleton (727)",
	[19] = "Hrodmir / Svargrond (728)",
	[20] = "Thais (729)",
	[21] = "Thais City (730)",
	[22] = "King Tibianus / Queen Eloise / Emperor Kruzak (731, immediate)",
	[23] = "Venore (732)",
	[24] = "Yalahar (733)",
	[25] = "Special Boss Lairs (734, immediate)",
	[26] = "Kilmaresh (735)",
	[27] = "Dawnport / Rookgaard (736)",
	[29] = "Marapur (774)",
	[30] = "Podzilla's Biosphere (828)",
	-- 31 (873), 33 (906), 34 (907), 35 (942): newer tracks, no public name or area yet; unused.
}

-- Immediate tracks (EMusicType MUSIC_IMMEDIATE in the .dat): no arrival delay, no battle gate.
WorldAreas.IMMEDIATE = { [22] = true, [25] = true }

-- Cyclopedia main area -> track. "assumed": the soundtrack names "Quirefang and More"; the three
-- main areas without a track of their own (Krailos, Vandura, Roshamuul) get it.
WorldAreas.MUSIC_BY_MAIN = {
	[1] = 10, -- Ab'Dendriel
	[2] = 12, -- Southern Darama
	[3] = 11, -- Carlin
	[4] = 12, -- Northern Darama
	[5] = 27, -- Dawnport
	[7] = 13, -- Edron
	[8] = 14, -- Zao
	[9] = 15, -- Feyrist
	[11] = 16, -- Quirefang
	[14] = 17, -- Kazordoon
	[16] = 16, -- Krailos (assumed)
	[17] = 16, -- Vandura (assumed)
	[19] = 8, -- Tiquanda
	[20] = 18, -- Oramond
	[22] = 16, -- Roshamuul (assumed)
	[23] = 19, -- Hrodmir
	[24] = 20, -- Thais
	[25] = 23, -- Venore
	[27] = 24, -- Yalahar
	[305] = 25, -- Boss Lairs
	[352] = 14, -- Secluded Island
	[355] = 26, -- Kilmaresh
	[434] = 29, -- Marapur
}

-- Subarea -> track, over the main area's.
WorldAreas.MUSIC_BY_SUB = {
	[28] = 21, -- Thais City
	[317] = 27, -- Rookgaard (its Cyclopedia main area is Thais)
	[494] = 30, -- Podzilla Stalk
	[496] = 30, -- Podzilla Maw
}

-- Hand-made music boxes, checked before the area: the three throne rooms of the "King Tibianus,
-- Queen Eloise and Emperor Kruzak" track (NPC spawns in world-npc.xml +- the hall).
WorldAreas.MUSIC_BOXES = {
	{ name = "throne-thais", track = 22, from = { x = 32302, y = 32163 }, to = { x = 32320, y = 32181 }, floors = { 6 } },
	{ name = "throne-carlin", track = 22, from = { x = 32305, y = 31745 }, to = { x = 32323, y = 31763 }, floors = { 7 } },
	{ name = "throne-kazordoon", track = 22, from = { x = 32617, y = 31915 }, to = { x = 32635, y = 31931 }, floors = { 3 } },
}

-- City subareas (#71 "ambient bots stay in cities"): every bot town's town subarea, plus the
-- other towns' own subareas. Subarea id -> town.
WorldAreas.CITIES = {
	[28] = "Thais",
	[271] = "Carlin",
	[272] = "Kazordoon",
	[273] = "Ab'Dendriel",
	[275] = "Edron",
	[276] = "Venore",
	[296] = "Darashia",
	[297] = "Ankrahmun",
	[298] = "Svargrond",
	[299] = "Yalahar",
	[300] = "Farmine", -- approximate (underground) area
	[301] = "Rathleton",
	[302] = "Gray Beach",
	[308] = "Feyrist",
	[309] = "Port Hope",
	[312] = "Liberty Bay",
	[315] = "Dawnport",
	[357] = "Issavi",
	[391] = "Bounac",
	[498] = "Candia",
}

-- City boxes: town parts the client masks do not cover (masks are surface footprints, floors 0-7),
-- i.e. temples and depots underground, and towns whose subarea is mostly wilderness. Each box is
-- attached to a subarea (music + "which area") and counts as city. Checked against every town
-- temple and bot POI at startup ([WORLD_AREA] coverage line).
WorldAreas.CITY_BOXES = {
	{ sub = 272, town = "Kazordoon", from = { x = 32615, y = 31885 }, to = { x = 32690, y = 31960 }, floors = { 8, 9, 10, 11, 12 } },
	{ sub = 275, town = "Edron", from = { x = 33198, y = 31798 }, to = { x = 33236, y = 31830 }, floors = { 8 } },
	{ sub = 275, town = "Edron", from = { x = 33150, y = 31790 }, to = { x = 33185, y = 31825 }, floors = { 8, 9, 10 } },
	{ sub = 297, town = "Ankrahmun", from = { x = 33184, y = 32842 }, to = { x = 33206, y = 32864 }, floors = { 8 } },
	{ sub = 303, town = "Krailos", from = { x = 33640, y = 31648 }, to = { x = 33682, y = 31686 }, floors = { 6, 7, 8 } },
	{ sub = 200, town = "Roshamuul", from = { x = 33495, y = 32345 }, to = { x = 33575, y = 32395 }, floors = { 5, 6, 7 } },
}

local function floorMask(list)
	local seen, mask = {}, 0
	for _, z in ipairs(list or {}) do
		if z >= 0 and z <= 15 and not seen[z] then
			seen[z] = true
			mask = mask + 2 ^ z
		end
	end
	return mask
end
WorldAreas.floorMask = floorMask

-- Fed by discovery_system.lua with its SUBAREA_LIST (finalized defs: rects flat, extra boxes,
-- floors list, approx flag). Rebuilds the C++ index from scratch (safe on /reload scripts).
function WorldAreas.register(defs)
	if not Game.worldAreaAdd then
		logger.warn("[WORLD_AREA] Game.worldAreaAdd missing (old binary): area music and the city rule stay off")
		return false
	end
	Game.worldAreaReset()
	local added, boxes = 0, 0
	for _, def in ipairs(defs) do
		if Game.worldAreaAdd(def.id, def.mainArea or 0, def.name or "", floorMask(def.floors), def.approx and true or false, def.rects or {}) then
			added = added + 1
		end
		for _, e in ipairs(def.extra or {}) do
			if Game.worldAreaAddBox(def.id, e.x1, e.y1, e.x2, e.y2, floorMask(e.floors), false) then
				boxes = boxes + 1
			end
		end
	end
	local cities = 0
	for subId in pairs(WorldAreas.CITIES) do
		if Game.worldAreaSetCity(subId, true) then
			cities = cities + 1
		else
			logger.warn("[WORLD_AREA] city subarea {} ({}) is not in the discovery geometry", subId, WorldAreas.CITIES[subId])
		end
	end
	local cityBoxes = 0
	for _, b in ipairs(WorldAreas.CITY_BOXES) do
		if Game.worldAreaAddBox(b.sub, b.from.x, b.from.y, b.to.x, b.to.y, floorMask(b.floors), true) then
			cityBoxes = cityBoxes + 1
		else
			logger.warn("[WORLD_AREA] city box for {} needs subarea {}, which is not registered", b.town, b.sub)
		end
	end
	local n, tiles = Game.worldAreaBuild()
	logger.info("[WORLD_AREA] registered areas={} extraBoxes={} cities={} cityBoxes={} (index areas={} rasterTiles={})", added, boxes, cities, cityBoxes, n, tiles)
	WorldAreas.ready = true
	return true
end

-- Every bot town temple must be "city" (the engine's wake/temple fallbacks land there). Run at
-- startup (towns come from the map, loaded after the scripts).
function WorldAreas.checkCoverage()
	local total, inCity, missing = 0, 0, {}
	for _, town in ipairs(Game.getTowns()) do
		local pos = town:getTemplePosition()
		if pos and pos.x > 0 then
			total = total + 1
			local a = Game.getWorldArea(pos)
			if a and a.city then
				inCity = inCity + 1
			else
				missing[#missing + 1] = string.format("%s(%d,%d,%d)", town:getName(), pos.x, pos.y, pos.z)
			end
		end
	end
	logger.info("[WORLD_AREA] coverage temples_in_city={}/{} outside: {}", inCity, total, #missing > 0 and table.concat(missing, " ") or "-")
end

local function inBox(pos, b)
	if pos.x < b.from.x or pos.x > b.to.x or pos.y < b.from.y or pos.y > b.to.y then
		return false
	end
	for _, z in ipairs(b.floors) do
		if z == pos.z then
			return true
		end
	end
	return false
end

-- Track for a position: trackId, areaKey, label (nil when the position has no music).
-- areaKey identifies "the area" for arrival detection (a box, a subarea with its own track, or a
-- main area), so walking between two subareas of one main area is not a new arrival.
function WorldAreas.musicAt(pos)
	for _, b in ipairs(WorldAreas.MUSIC_BOXES) do
		if inBox(pos, b) then
			return b.track, "box:" .. b.name, b.name
		end
	end
	local a = Game.getWorldArea(pos)
	if not a then
		return nil, nil, nil, nil
	end
	local subTrack = WorldAreas.MUSIC_BY_SUB[a.subId]
	if subTrack then
		return subTrack, "sub:" .. a.subId, a.name, a
	end
	local mainTrack = WorldAreas.MUSIC_BY_MAIN[a.mainId]
	if mainTrack then
		return mainTrack, "main:" .. a.mainId, a.name, a
	end
	return nil, "main:" .. a.mainId, a.name, a
end
