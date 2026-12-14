--[[
	Mini World Changes (kind "mwc" in definitions.lua): rolled once per event day at its server
	save and persisted in KV seasonal_state (a restart that is not a server save keeps the set).

	The content of most MWCs is Crystal's own and asks the calendar at boot:
	  data-global/scripts/world_changes/thawing.lua           Seasonal.isActive("mwc_thawing")
	  data-global/scripts/world_changes/oriental_trader.lua   mwc_oriental_trader (+ variant: town)
	  data-global/scripts/world_changes/fury_gates.lua        mwc_fury_gates (+ variant: city)
	  data-global/scripts/world_changes/nightmare_isles.lua   mwc_nightmare_isles (+ variant: isle)
	  data-global/scripts/world_changes/their_masters_voice.lua  mwc_their_masters_voice
	  data-global/scripts/quests/tinder_box_quest_chyllfroest/*  mwc_chyllfroest (Apr 1 -> May 1)
	  Grimvale = the monthly `full_moon` (events/full_moon.lua).

	Stampede lives here: Crystal shipped it as a random raid (raids.xml `porthope.stampede`,
	about once a day at any hour). Stampede Mini World Change / Terrified Elephant:
	a Mini World Change, the Terrified Elephants appear east of Port Hope near the Deeper Banuta
	shortcut and only during it. The raid entry is removed from raids.xml; the same strip and
	creature are kept, topped up to the raid's 16 while the MWC is active.
]]

local STAMPEDE = {
	monster = "Terrified Elephant",
	count = 16,
	from = Position(32825, 32667, 7), -- data-global/raids/port_hope/stampede.xml areaspawn
	to = Position(32888, 32675, 7),
	topUpSecs = 20 * 60,
	message = "Stampede! The Ape God has stirred up Tiquanda's elephants again!",
}

SEASONAL_STAMPEDE = SEASONAL_STAMPEDE or { ids = {}, token = nil }
local state = SEASONAL_STAMPEDE

local function aliveCount()
	local n, keep = 0, {}
	for _, cid in ipairs(state.ids) do
		local m = Monster(cid)
		if m and not m:isRemoved() then
			n = n + 1
			keep[#keep + 1] = cid
		end
	end
	state.ids = keep
	return n
end

local function topUp(tag)
	local alive = aliveCount()
	local made, tries = 0, 0
	while alive + made < STAMPEDE.count and tries < STAMPEDE.count * 6 do
		tries = tries + 1
		local pos = Position(math.random(STAMPEDE.from.x, STAMPEDE.to.x), math.random(STAMPEDE.from.y, STAMPEDE.to.y), STAMPEDE.from.z)
		local m = Game.createMonster(STAMPEDE.monster, pos, false, false)
		if m then
			made = made + 1
			state.ids[#state.ids + 1] = m:getId()
		end
	end
	Seasonal.log("mwc_stampede: %s %d %s alive, %d spawned (target %d)", tag, alive, STAMPEDE.monster, made, STAMPEDE.count)
	return made
end

Seasonal.content("mwc_stampede", {
	onStart = function(ctx)
		Seasonal.log("mwc_stampede: started (%s -> %s)", Seasonal.fmtTs(ctx.startTs), Seasonal.fmtTs(ctx.endTs))
	end,
	onEnd = function()
		Seasonal.log("mwc_stampede: over")
	end,
	onActive = function(ctx)
		local token = tostring(ctx.occ) .. ":" .. math.random(1, 1e6)
		state.token = token
		local function tick(first)
			if state.token ~= token or not Seasonal.isActive("mwc_stampede") then
				return
			end
			if first then
				Game.broadcastMessage(STAMPEDE.message, MESSAGE_EVENT_ADVANCE)
			end
			topUp(first and (ctx.boot and "boot" or "live") or "top-up")
			addEvent(tick, STAMPEDE.topUpSecs * 1000, false)
		end
		-- after the boot settles (the map's own spawns are up), as the raid did
		addEvent(tick, (ctx.boot and 60 or 1) * 1000, true)
	end,
	onInactive = function()
		state.token = nil
		local removed = 0
		for _, cid in ipairs(state.ids) do
			local m = Monster(cid)
			if m then
				m:getPosition():sendMagicEffect(CONST_ME_POFF)
				m:remove()
				removed = removed + 1
			end
		end
		state.ids = {}
		Seasonal.log("mwc_stampede: stopped live, %d %s removed", removed, STAMPEDE.monster)
	end,
})

-- One line per boot with the day's Mini World Change set (rolls and variants as persisted).
local mwcSummary = GlobalEvent("SeasonalMwcSummary")
function mwcSummary.onStartup()
	addEvent(function()
		local on, off = {}, {}
		for _, def in ipairs(Seasonal.defs) do
			if def.kind == "mwc" and not def.planned then
				local st = Seasonal.getState(def.id)
				local key = tostring(Seasonal.today())
				local roll, v = tonumber(st.rolls[key]), st.variants[key]
				local txt = def.id
				if roll and def.rule.type == "dailyChance" then
					txt = string.format("%s(roll %d/%d%s)", def.id, roll, def.rule.pct, v and (" v" .. v) or "")
				end
				if Seasonal.isActive(def.id) then
					on[#on + 1] = txt
				else
					off[#off + 1] = txt
				end
			end
		end
		Seasonal.log("mwc day %s: active [%s] off [%s]", Seasonal.Calendar.formatDn(Seasonal.today()), table.concat(on, ", "), table.concat(off, ", "))
	end, 5000)
	return true
end
mwcSummary:register()
