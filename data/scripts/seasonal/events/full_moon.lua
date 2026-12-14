-- Full Moon (12th -> 15th every month, `full_moon`): the Grimvale Mini World Change. The content
-- is Crystal's and reads the calendar itself:
--   data-global/scripts/world_changes/grimvale_respawn_event.lua  surface spawns at boot:
--       werebadgers/wereboars in the full moon, else bandits, badgers, butterflies
--   data-global/scripts/quests/grimvale/globalevents_grimvale_feroxa.lua  Feroxa's rise
-- Both ask Seasonal.isActive("full_moon"). This file only reports what the full moon put on the
-- surface. The surface spawns are boot-time spawn points (Monster:setSpawnPosition) that cannot be
-- removed, so a live GM start/stop changes them at the next boot (our servers restart at every
-- server save); Feroxa follows a live change at once.
local SURFACE = { from = Position(33315, 31660, 7), to = Position(33360, 31700, 7) }
local WERE = { werebadger = true, wereboar = true, werebear = true, werewolf = true, werefox = true }

local function census(tag)
	local cx, cy = math.floor((SURFACE.from.x + SURFACE.to.x) / 2), math.floor((SURFACE.from.y + SURFACE.to.y) / 2)
	local rx, ry = math.ceil((SURFACE.to.x - SURFACE.from.x) / 2), math.ceil((SURFACE.to.y - SURFACE.from.y) / 2)
	local were, other, names = 0, 0, {}
	for _, c in ipairs(Game.getSpectators(Position(cx, cy, 7), false, false, rx, rx, ry, ry)) do
		local m = c:isMonster() and c or nil
		if m then
			local n = m:getName():lower()
			if WERE[n] then
				were = were + 1
			else
				other = other + 1
			end
			names[n] = (names[n] or 0) + 1
		end
	end
	local feroxa = tonumber((GlobalStorage and GlobalStorage.Feroxa) and Game.getStorageValue(GlobalStorage.Feroxa.Active) or -1) or -1
	local list = {}
	for n, k in pairs(names) do
		list[#list + 1] = n .. "=" .. k
	end
	table.sort(list)
	Seasonal.log("full_moon: %s Grimvale surface werecreatures=%d other=%d [%s] active=%s feroxa=%d", tag, were, other, table.concat(list, " "), tostring(Seasonal.isActive("full_moon")), feroxa)
	return were
end
Seasonal.fullMoonCensus = census

Seasonal.content("full_moon", {
	onStart = function(ctx)
		Seasonal.log("full_moon: it is full moon on Grimvale until %s", Seasonal.fmtTs(ctx.endTs))
	end,
	onEnd = function()
		Seasonal.log("full_moon: the full moon is over")
	end,
	onActive = function(ctx)
		if not ctx.boot then
			Seasonal.log("full_moon: started live (%s): Feroxa may rise now; the werecreature surface spawns come with the next boot", tostring(ctx.reason))
		end
		-- grimvale_respawn_event.lua registers spawn points at startup; the first creatures appear
		-- after one respawn interval (90 s at the base rate).
		addEvent(census, 150 * 1000, ctx.boot and "boot+150s" or "live+150s")
	end,
})
