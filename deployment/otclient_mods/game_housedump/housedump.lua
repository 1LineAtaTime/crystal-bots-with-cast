-- game_housedump: scan visible tiles, print + persist every item on every
-- house SQM. Captures ALL items by default — walls, doors, custom floor
-- tiles, wall trophies, tapestries, framework walls, chimneys, mailboxes,
-- decorations, the lot. Distinguishing player-placed decoration from the
-- mapper's static structure is done OFFLINE by subtracting the OTBM baseline
-- at ingestion time — no client-side flag can tell them apart, since e.g.
-- a wall trophy and a structural wall both report `isNotMoveable() == true`,
-- and a parquet floor and a default stone floor both report `isGround() == true`.
--
-- Output:
--   * Terminal — one line per change-detected tile, items in stack order
--     (bottom -> top = order of placement; last item is most-recently placed)
--   * JSON file — captured snapshot flushed every flushMs (default 60s) to
--     /house_dump.json in OTClient's user data dir (e.g.
--     C:\Users\<user>\AppData\Roaming\otcr\otclient\house_dump.json)
--
-- All z-levels currently in the client's tile cache are scanned each tick,
-- so anything you walked past on any floor stays captured. Note: the server
-- only sends tiles the player can currently see, so multi-floor houses
-- require walking each floor at least once.
--
-- Runtime config (from Ctrl+T terminal):
--   modules.game_housedump.status()
--   modules.game_housedump.flush()                    -- force write JSON now
--   modules.game_housedump.dumpNow()                  -- force scan now
--   modules.game_housedump.reset()                    -- clear in-memory state
--   modules.game_housedump.printHere()                -- inspect tile under player
--   modules.game_housedump.set('onlyMovable', true)   -- noise-reduce terminal
--   modules.game_housedump.set('intervalMs', 500)
--   modules.game_housedump.set('flushMs', 30000)

local config = {
    intervalMs    = 250,            -- scan period (ms)
    flushMs       = 60 * 1000,      -- JSON write period (ms)
    minZ          = 0,
    maxZ          = 15,
    onlyMovable   = false,          -- if true: drop walls/doors/ground (terminal-noise reduction only)
    onlyWithItems = true,           -- only print tiles with ≥1 surviving item
    dumpFile      = '/house_dump.json',
}

local houseTiles      = nil  -- ["x,y,z"] = house_id
local houseTileCount  = 0
local lastStackHash   = {}   -- ["x,y,z"] = "id1|id2x3|..." for change detection
local capturedTiles   = {}   -- ["x,y,z"] = { houseId = N, items = {...}, lastSeen = epoch }
local capturedNpcs    = {}   -- [creatureName] = { houseId, pos, outfit }
local scanEvent       = nil
local flushEvent      = nil
local sessionTilePrints = 0
local sessionNpcPrints  = 0
local lastFlushAt     = 0
local lastFlushCount  = 0

-- ---------- house-tile lookup ----------

local function loadHouseTiles()
    houseTiles = {}
    houseTileCount = 0
    local ok, result = pcall(dofile, '/game_housedump/house_tiles.lua')
    if not ok then
        print('[housedump] ERROR loading house_tiles.lua: ' .. tostring(result))
        return
    end
    if type(result) ~= 'table' then
        print('[housedump] ERROR: house_tiles.lua did not return a table')
        return
    end
    houseTiles = result
    for _ in pairs(houseTiles) do houseTileCount = houseTileCount + 1 end
    print(string.format('[housedump] loaded %d house-tile positions', houseTileCount))
end

-- ---------- helpers ----------

local function posKey(p) return p.x .. ',' .. p.y .. ',' .. p.z end

local function itemCount(item)
    if item.getCount then
        local c = item:getCount()
        if c and c > 0 then return c end
    end
    return 1
end

local function describeItem(item)
    local id = item:getId()
    local c  = itemCount(item)
    if c > 1 then return string.format('%d×%d', id, c) end
    return tostring(id)
end

-- True for items considered map structure (NOT player-placed decoration):
-- ground tiles, ground borders, and anything flagged non-moveable in the .dat.
-- Carpets/tables/chairs/parcels/etc. are moveable in the .dat → kept.
local function isStructural(item)
    if item:isGround() then return true end
    if item:isGroundBorder() then return true end
    if item:isNotMoveable() then return true end
    return false
end

local function filterItems(raw)
    if not config.onlyMovable then return raw end
    local out = {}
    for _, it in ipairs(raw) do
        if not isStructural(it) then out[#out+1] = it end
    end
    return out
end

local function stackHash(items)
    local parts = {}
    for i, it in ipairs(items) do parts[i] = describeItem(it) end
    return table.concat(parts, '|')
end

local function snapshotItems(items)
    local arr = {}
    for i, it in ipairs(items) do
        arr[i] = { id = it:getId(), count = itemCount(it) }
    end
    return arr
end

local function configKeysSorted()
    local k = {}
    for key in pairs(config) do k[#k+1] = key end
    table.sort(k)
    return k
end

-- ---------- scan ----------

-- Capture NPCs on house tiles. Dedupes by creature name (hirelings have
-- unique per-house names). First sighting fixes the position used at
-- replay time, even if the NPC wanders.
local function captureCreatures(tile, pos, houseId)
    local creatures = tile:getCreatures() or {}
    for _, c in ipairs(creatures) do
        if c:isNpc() then
            local name = c:getName()
            if name and name ~= '' and not capturedNpcs[name] then
                local o = c:getOutfit() or {}
                capturedNpcs[name] = {
                    houseId = houseId,
                    pos = { pos.x, pos.y, pos.z },
                    outfit = {
                        type    = o.type    or o.lookType    or 0,
                        head    = o.head    or o.lookHead    or 0,
                        body    = o.body    or o.lookBody    or 0,
                        legs    = o.legs    or o.lookLegs    or 0,
                        feet    = o.feet    or o.lookFeet    or 0,
                        addons  = o.addons  or o.lookAddons  or 0,
                    },
                    lastSeen = os.time(),
                }
                sessionNpcPrints = sessionNpcPrints + 1
                print(string.format(
                    '[housedump] NPC "%s" {%d,%d,%d} house=%d looktype=%d',
                    name, pos.x, pos.y, pos.z, houseId, capturedNpcs[name].outfit.type
                ))
            end
        end
    end
end

local function scanZ(pz)
    local tiles = g_map.getTiles(pz)
    if not tiles then return end
    for _, tile in ipairs(tiles) do
        local pos = tile:getPosition()
        local key = posKey(pos)
        local houseId = houseTiles[key]
        if houseId then
            captureCreatures(tile, pos, houseId)
            local raw = tile:getItems()
            if raw and #raw > 0 then
                local filtered = filterItems(raw)
                local hash = stackHash(filtered)
                if lastStackHash[key] ~= hash then
                    lastStackHash[key] = hash
                    if #filtered > 0 then
                        capturedTiles[key] = {
                            houseId  = houseId,
                            items    = snapshotItems(filtered),
                            lastSeen = os.time(),
                        }
                        sessionTilePrints = sessionTilePrints + 1
                        local parts = {}
                        for _, it in ipairs(filtered) do parts[#parts+1] = describeItem(it) end
                        print(string.format(
                            '[housedump] {%d,%d,%d} house=%d | %s',
                            pos.x, pos.y, pos.z, houseId,
                            table.concat(parts, ', ')
                        ))
                    elseif not config.onlyWithItems then
                        -- onlyWithItems=false: still print, but as empty
                        sessionTilePrints = sessionTilePrints + 1
                        print(string.format(
                            '[housedump] {%d,%d,%d} house=%d | (no movable items)',
                            pos.x, pos.y, pos.z, houseId
                        ))
                    end
                end
            end
        end
    end
end

local function scanAllFloors()
    if not g_game.isOnline() then return end
    local player = g_game.getLocalPlayer()
    if not player then return end
    if not houseTiles or houseTileCount == 0 then return end
    for z = config.minZ, config.maxZ do scanZ(z) end
end

-- ---------- persistence ----------

local function jsonEscape(s)
    return (tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'))
end

local function flushJson()
    if not capturedTiles then return end
    local tileCount = 0
    for _ in pairs(capturedTiles) do tileCount = tileCount + 1 end
    local npcCount = 0
    for _ in pairs(capturedNpcs) do npcCount = npcCount + 1 end
    if tileCount == 0 and npcCount == 0 then
        return
    end

    local parts = {
        '{\n',
        string.format('  "generated_at": %d,\n', os.time()),
        string.format('  "tile_count": %d,\n', tileCount),
        string.format('  "npc_count": %d,\n', npcCount),
        '  "tiles": [\n',
    }
    local first = true
    for key, entry in pairs(capturedTiles) do
        if not first then parts[#parts+1] = ',\n' end
        first = false
        local items_json = {}
        for _, it in ipairs(entry.items) do
            if it.count and it.count > 1 then
                items_json[#items_json+1] = string.format('{"id":%d,"count":%d}', it.id, it.count)
            else
                items_json[#items_json+1] = string.format('{"id":%d}', it.id)
            end
        end
        parts[#parts+1] = string.format(
            '    {"pos":"%s","house":%d,"items":[%s]}',
            jsonEscape(key), entry.houseId, table.concat(items_json, ',')
        )
    end
    parts[#parts+1] = '\n  ],\n  "npcs": [\n'

    first = true
    for name, entry in pairs(capturedNpcs) do
        if not first then parts[#parts+1] = ',\n' end
        first = false
        local o = entry.outfit
        parts[#parts+1] = string.format(
            '    {"name":"%s","house":%d,"pos":[%d,%d,%d],"outfit":{"type":%d,"head":%d,"body":%d,"legs":%d,"feet":%d,"addons":%d}}',
            jsonEscape(name), entry.houseId,
            entry.pos[1], entry.pos[2], entry.pos[3],
            o.type, o.head, o.body, o.legs, o.feet, o.addons
        )
    end
    parts[#parts+1] = '\n  ]\n}\n'

    local data = table.concat(parts)
    local ok, err = pcall(g_resources.writeFileContents, config.dumpFile, data)
    if ok then
        lastFlushAt = g_clock.millis()
        lastFlushCount = tileCount
        print(string.format('[housedump] flushed %d tiles + %d NPCs to %s', tileCount, npcCount, config.dumpFile))
    else
        print('[housedump] FLUSH ERROR: ' .. tostring(err))
    end
end

-- ---------- terminal commands ----------

function status()
    local n = 0
    for _ in pairs(capturedTiles) do n = n + 1 end
    local nn = 0
    for _ in pairs(capturedNpcs) do nn = nn + 1 end
    print('[housedump] status:')
    print(string.format('  houseTiles loaded:     %d', houseTileCount))
    print(string.format('  captured tiles:        %d', n))
    print(string.format('  captured NPCs:         %d', nn))
    print(string.format('  printed this session:  %d tiles, %d NPCs', sessionTilePrints, sessionNpcPrints))
    if lastFlushAt > 0 then
        print(string.format('  last flush:            %d ms ago, %d tiles', g_clock.millis() - lastFlushAt, lastFlushCount))
    else
        print('  last flush:            never')
    end
    print('  config:')
    for _, k in ipairs(configKeysSorted()) do
        print(string.format('    %-15s = %s', k, tostring(config[k])))
    end
end

function set(key, value)
    if config[key] == nil then
        print('[housedump] unknown key: ' .. tostring(key))
        print('[housedump] valid keys: ' .. table.concat(configKeysSorted(), ', '))
        return
    end
    local old = config[key]
    config[key] = value
    print(string.format('[housedump] %s: %s -> %s', key, tostring(old), tostring(value)))
    if key == 'intervalMs' and scanEvent then
        removeEvent(scanEvent)
        scanEvent = cycleEvent(scanAllFloors, config.intervalMs)
    end
    if key == 'flushMs' and flushEvent then
        removeEvent(flushEvent)
        flushEvent = cycleEvent(flushJson, config.flushMs)
    end
end

function reset()
    lastStackHash    = {}
    capturedTiles    = {}
    capturedNpcs     = {}
    sessionTilePrints = 0
    sessionNpcPrints  = 0
    print('[housedump] cache + capture cleared.')
end

function dumpNow()
    scanAllFloors()
end

function flush()
    flushJson()
end

function printHere()
    if not g_game.isOnline() then print('[housedump] not online'); return end
    local player = g_game.getLocalPlayer()
    if not player then print('[housedump] no player'); return end
    local pos = player:getPosition()
    local tile = g_map.getTile(pos)
    if not tile then print('[housedump] no tile under player'); return end
    local key = posKey(pos)
    local hid = houseTiles and houseTiles[key]
    local raw = tile:getItems() or {}
    local rawDesc = {}
    for _, it in ipairs(raw) do rawDesc[#rawDesc+1] = describeItem(it) end
    local filtered = filterItems(raw)
    local fDesc = {}
    for _, it in ipairs(filtered) do fDesc[#fDesc+1] = describeItem(it) end
    print(string.format(
        '[housedump] HERE {%d,%d,%d} house=%s raw=[%s] movable=[%s]',
        pos.x, pos.y, pos.z,
        hid and tostring(hid) or 'no',
        table.concat(rawDesc, ', '),
        table.concat(fDesc, ', ')
    ))
end

-- ---------- lifecycle ----------

function init()
    loadHouseTiles()
    lastStackHash    = {}
    capturedTiles    = {}
    capturedNpcs     = {}
    sessionTilePrints = 0
    sessionNpcPrints  = 0
    lastFlushAt      = 0
    lastFlushCount   = 0
    scanEvent  = cycleEvent(scanAllFloors, config.intervalMs)
    flushEvent = cycleEvent(flushJson,     config.flushMs)
    print(string.format(
        '[housedump] active. movable-only=%s, scan=%dms, flush=%ds -> %s',
        tostring(config.onlyMovable), config.intervalMs, config.flushMs / 1000, config.dumpFile
    ))
    print('[housedump] commands: modules.game_housedump.{status, reset, dumpNow, flush, printHere, set}')
end

function terminate()
    if scanEvent then removeEvent(scanEvent) end
    if flushEvent then removeEvent(flushEvent) end
    scanEvent = nil
    flushEvent = nil
    pcall(flushJson)  -- final flush on unload
end
