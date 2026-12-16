--[[
	Seasonal events: the /event GM command (text building + dispatch; the TalkAction lives in
	seasonal.lua). One command for every event, seasonal or not (owner decision 2026-12-16, after
	AzerothCore's `.event`). It replaced /seasonal, /cakequest and the per-event commands
	(/anniversary /vintage /bewitched /colours /lullaby /devovorga /lcs /lightbearer /nimmersatt
	/orcsoberfest /pirates /springlife /percht).

	/event                          the list of events (id, name, state, window / next date) + usage
	/event info  <event> [args]     state, window, the event's counters, its map areas (median x,y,z
	                                of each area's coordinates: `/pos x,y,z` goes there), its actions
	/event start <event> [days]     GM start (until the server save `days` days ahead, default 1)
	/event stop  <event>            stop the running occurrence (until it would end anyway)
	/event clear <event>            drop a GM start/stop override (back to the calendar)
	/event roll  <event>            re-roll today's chance roll (+ variant) of a chance event
	/event date  <yyyy-mm-dd> [force]
	                                simulate the evaluation one hour after that day's server save:
	                                dry run (no KV, no hooks, unrolled chances shown as ~);
	                                `force` runs it for real (persists, runs hooks) - test only
	/event xml                      regenerate data/XML/events.xml now and show its entries
	/event <action> <event> [args]  an event's own (test) action, registered by the event

	<event> is the calendar id (definitions.lua) or one of its aliases (the old command names).

	Registration (events/*.lua, or any datapack script once Seasonal is loaded):

	Seasonal.gm(id, {
	    aliases = { "pirates" },                  -- extra names for <event>
	    logPrefix = "pirates_death",             -- GM log line "<prefix>: GM <name>: <action> <args> -> <out>" (default id)
	    info = function(player, args, rest) return "line" or { "line", ... } end,
	                                             -- the counters (the old `status` line)
	    areas = { { name = "ship", positions = {...} | box = {...} | pos = {...} }, ... }
	            or function() return <that list> end,
	    start = function(player, args, rest) return "text" end,  -- replaces the calendar start
	    stop  = function(player, args, rest) return "text" end,  -- replaces the calendar stop
	    onStart / onStop = function(player, args, rest) end,     -- runs after the calendar start / stop
	    actions = { name = { usage = "<x,y,z>", run = function(player, args, rest) return "text" end }, ... },
	})
	Seasonal.gmAction(id, name, usage, run)       -- one more action (orcsoberfest_*.lua)

	args = the words after <event>, rest = that text as typed. player is nil in the headless
	self-test. The content's NPC positions (Seasonal.content npcs) are areas automatically.
]]

return function(S)
	local Calendar = S.Calendar

	S.gms = S.gms or {}
	S.gmAlias = S.gmAlias or {}

	local GENERIC = { info = true, start = true, stop = true, clear = true, roll = true, date = true, xml = true, list = true }

	function S.gm(id, spec)
		if not S.byId[id] then
			S.warn("/event: registration for unknown event '%s' ignored", tostring(id))
			return
		end
		local cur = S.gms[id] or { actions = {} }
		for k, v in pairs(spec or {}) do
			if k == "actions" then
				for name, a in pairs(v) do
					if GENERIC[name] then
						S.warn("/event: %s action '%s' shadows a generic action - ignored", id, name)
					else
						cur.actions[name] = a
					end
				end
			elseif k == "aliases" then
				cur.aliases = cur.aliases or {}
				for _, a in ipairs(v) do
					cur.aliases[#cur.aliases + 1] = a
					S.gmAlias[a:lower()] = id
				end
			else
				cur[k] = v
			end
		end
		S.gms[id] = cur
	end

	function S.gmAction(id, name, usage, run)
		S.gm(id, { actions = { [name] = { usage = usage, run = run } } })
	end

	function S.resolveEvent(name)
		if not name then
			return nil
		end
		local n = name:lower()
		if S.byId[n] then
			return n
		end
		return S.gmAlias[n]
	end

	-- -----------------------------------------------------------------------------------------
	-- Calendar rows
	-- -----------------------------------------------------------------------------------------
	local function stateWord(r)
		if r.current then
			return r.current.forced and "ACTIVE (GM)" or "ACTIVE"
		end
		if r.stopped then
			return "stopped (GM)"
		end
		if r.rel and not r.isNext and r.record.rewardUntil > r.now then
			return "rewards"
		end
		if r.def.planned then
			return "planned"
		end
		return "off"
	end

	local function windowText(r)
		local o = r.current or r.rel
		if not o or not o.startTs then
			return r.def.rule.type == "manual" and "GM start only" or "no upcoming date"
		end
		local s = string.format("%s -> %s", S.fmtTs(o.startTs), S.fmtTs(o.endTs))
		if r.current and r.def.rewardDays then
			s = s .. string.format(" (+%dd rewards)", r.def.rewardDays)
		end
		if o.chance then
			if o.roll then
				s = s .. string.format(" roll %d/%d%s", o.roll, o.chance, o.rolledNow and r.dry and "~" or "")
			else
				s = s .. string.format(" chance %d%%", o.chance)
			end
		end
		if not r.current and r.isNext then
			s = "next " .. s
		elseif not r.current and r.rel then
			s = "last " .. s .. " rewards until " .. S.fmtTs(r.record.rewardUntil)
		end
		return s
	end

	local function rowLine(r)
		local tag = r.def.external and "ext" or r.def.kind
		return string.format("%-24s %-7s %-12s %s", r.def.id, tag, stateWord(r), windowText(r))
	end
	S.rowLine = rowLine

	-- the calendar table (used by /event date; the golden runtime test reads its columns)
	function S.listText(report)
		local L = {}
		L[#L + 1] = string.format("Events - event day %s%s", Calendar.formatDn(report.today), report.dry and " (simulated, dry run)" or "")
		local planned = {}
		for _, r in ipairs(report.rows) do
			if r.def.planned then
				planned[#planned + 1] = r.def.id
			else
				L[#L + 1] = rowLine(r)
			end
		end
		L[#L + 1] = "planned (calendar only): " .. table.concat(planned, ", ")
		return table.concat(L, "\n")
	end

	local USAGE = table.concat({
		"Usage: /event                            this list",
		"       /event info <event> [args]        state, window, counters, map areas (median x,y,z for /pos), actions",
		"       /event start <event> [days]       GM start (default 1 day)",
		"       /event stop <event>               stop the running occurrence",
		"       /event clear <event>              drop a GM start/stop (back to the calendar)",
		"       /event roll <event>               re-roll today's chance roll",
		"       /event date <yyyy-mm-dd> [force]  simulate a day (dry run unless force)",
		"       /event xml                        regenerate the client Event Schedule",
		"       /event <action> <event> [args]    an event's own action (listed by /event info)",
	}, "\n")
	S.USAGE = USAGE

	local function rowFor(report, id)
		for _, r in ipairs(report.rows) do
			if r.def.id == id then
				return r
			end
		end
	end

	local function aliasText(id)
		local g = S.gms[id]
		if g and g.aliases and #g.aliases > 0 then
			return " (" .. table.concat(g.aliases, ", ") .. ")"
		end
		return ""
	end

	function S.eventListText(now)
		local report = S.evaluate(now or os.time(), { dryRun = true })
		local L = { string.format("Events - event day %s. id (aliases) / name / state / window or next date", Calendar.formatDn(report.today)) }
		local planned = {}
		for _, r in ipairs(report.rows) do
			if r.def.planned then
				planned[#planned + 1] = r.def.id
			else
				L[#L + 1] = string.format("%-34s %-26s %-12s %s", r.def.id .. aliasText(r.def.id), r.def.name or r.def.id, stateWord(r), windowText(r))
			end
		end
		L[#L + 1] = "planned (calendar only, cannot start): " .. table.concat(planned, ", ")
		if EventsScheduler then
			L[#L + 1] = string.format("rates now: exp %s skill %s loot %s spawn %s (C++ EventsScheduler exp %d skill %d loot %d spawn %d)", tostring(SCHEDULE_EXP_RATE), tostring(SCHEDULE_SKILL_RATE), tostring(SCHEDULE_LOOT_RATE), tostring(SCHEDULE_SPAWN_RATE), EventsScheduler.getEventSExp(), EventsScheduler.getEventSSkill(), EventsScheduler.getEventSLoot(), EventsScheduler.getSpawnMonsterSchedule())
		end
		if kv then
			L[#L + 1] = string.format("daily reward multiplier x%s (KV eventscheduler/daily-reward-multiplier)", tostring(kv:scoped("eventscheduler"):get("daily-reward-multiplier") or 1))
		end
		L[#L + 1] = USAGE
		return table.concat(L, "\n")
	end

	-- -----------------------------------------------------------------------------------------
	-- Areas: median x, y and z of each area's coordinates
	-- -----------------------------------------------------------------------------------------
	local function median(list)
		table.sort(list)
		return list[math.floor((#list + 1) / 2)]
	end

	local function coord(p)
		if type(p) ~= "table" and type(p) ~= "userdata" then
			return nil
		end
		local x, y, z = p.x or p[1], p.y or p[2], p.z or p[3]
		if x and y and z then
			return tonumber(x), tonumber(y), tonumber(z)
		end
	end

	local function areaLine(a)
		local xs, ys, zs = {}, {}, {}
		local function add(x, y, z)
			if x and y and z then
				xs[#xs + 1], ys[#ys + 1], zs[#zs + 1] = x, y, z
			end
		end
		for _, p in ipairs(a.positions or {}) do
			add(coord(p))
		end
		if a.box then
			local b = a.box
			local x1 = b.x1 or b.fromX or (b.from and b.from.x)
			local y1 = b.y1 or b.fromY or (b.from and b.from.y)
			local z1 = b.z1 or b.fromZ or b.z or (b.from and b.from.z)
			local x2 = b.x2 or b.toX or (b.to and b.to.x) or x1
			local y2 = b.y2 or b.toY or (b.to and b.to.y) or y1
			local z2 = b.z2 or b.toZ or (b.to and b.to.z) or z1
			if x1 and y1 and z1 then
				for z = math.min(z1, z2), math.max(z1, z2) do
					add(math.floor((x1 + x2) / 2), math.floor((y1 + y2) / 2), z)
				end
			end
		end
		if a.pos then
			add(coord(a.pos))
		end
		if #xs == 0 then
			return nil
		end
		local zmin, zmax = math.huge, -math.huge
		for _, z in ipairs(zs) do
			zmin, zmax = math.min(zmin, z), math.max(zmax, z)
		end
		local n = #xs
		local mx, my, mz = median(xs), median(ys), median(zs)
		local extra = {}
		if a.positions and n > 1 then
			extra[#extra + 1] = n .. " points"
		end
		if a.box then
			extra[#extra + 1] = "box centre"
		end
		if zmin ~= zmax then
			extra[#extra + 1] = string.format("z %d..%d", zmin, zmax)
		end
		return string.format("%s: %d,%d,%d%s", a.name or "?", mx, my, mz, #extra > 0 and (" (" .. table.concat(extra, ", ") .. ")") or "")
	end
	S.areaLine = areaLine

	function S.eventAreas(id)
		local out = {}
		local g = S.gms[id]
		local list = g and g.areas
		if type(list) == "function" then
			local ok, res = pcall(list)
			if ok then
				list = res
			else
				list = nil
				out[#out + 1] = "  (areas failed: " .. tostring(res) .. ")"
			end
		end
		for _, a in ipairs(list or {}) do
			local line = areaLine(a)
			if line then
				out[#out + 1] = "  " .. line
			end
		end
		local spec = S.contents[id]
		for _, n in ipairs(spec and spec.npcs or {}) do
			local line = areaLine({ name = "NPC " .. tostring(n.name), pos = n.pos })
			if line then
				out[#out + 1] = "  " .. line
			end
		end
		return out
	end

	local function actionNames(id)
		local g = S.gms[id]
		local names = {}
		for name, a in pairs(g and g.actions or {}) do
			names[#names + 1] = name .. ((a.usage and a.usage ~= "") and (" " .. a.usage) or "")
		end
		table.sort(names)
		return names
	end

	function S.eventInfoText(player, id, args, rest)
		local def = S.byId[id]
		local report = S.evaluate(os.time(), { dryRun = true })
		local r = rowFor(report, id)
		local L = {}
		L[#L + 1] = string.format("%s - %s%s [%s%s]", id, def.name or id, aliasText(id), def.kind or "?", def.external and ", external script" or (def.planned and ", planned" or ""))
		L[#L + 1] = string.format("state: %s  %s", r and stateWord(r) or "?", r and windowText(r) or "")
		if r and r.current then
			local nx = S.next(id)
			if nx then
				L[#L + 1] = string.format("next: %s -> %s%s", S.fmtTs(nx.startTs), S.fmtTs(nx.endTs), nx.chance and string.format(" (chance %d%%)", nx.chance) or "")
			end
		end
		local g = S.gms[id]
		if g and g.info then
			local ok, res = pcall(g.info, player, args or {}, rest or "")
			if not ok then
				L[#L + 1] = "info failed: " .. tostring(res)
			elseif type(res) == "table" then
				for _, line in ipairs(res) do
					L[#L + 1] = tostring(line)
				end
			elseif res then
				L[#L + 1] = tostring(res)
			end
		end
		local areas = S.eventAreas(id)
		if #areas > 0 then
			L[#L + 1] = "areas (median x,y,z - /pos x,y,z goes there):"
			for _, a in ipairs(areas) do
				L[#L + 1] = a
			end
		end
		local acts = actionNames(id)
		local chance = def.rule and (def.rule.type == "dailyChance" or def.rule.type == "candidates" or def.rule.type == "interval")
		L[#L + 1] = "actions: info, start [days], stop, clear" .. (chance and ", roll" or "") .. (#acts > 0 and (" | " .. table.concat(acts, " | ")) or "")
		return table.concat(L, "\n")
	end

	-- -----------------------------------------------------------------------------------------
	-- Dispatch
	-- -----------------------------------------------------------------------------------------
	local function calendarAction(cmd, id, days, now)
		local ok, why
		if cmd == "start" then
			ok, why = S.forceStart(id, days, now)
		elseif cmd == "stop" then
			ok, why = S.forceStop(id, now)
		elseif cmd == "roll" then
			ok, why = S.reroll(id, now)
		else
			S.clearForce(id)
			ok = true
		end
		if not ok then
			return false, string.format("/event %s %s refused: %s", cmd, id, tostring(why))
		end
		local report = S.evaluate(now, { reason = "gm" })
		local r = rowFor(report, id)
		return true, string.format("/event %s %s: done%s\n%s", cmd, id, why and (" (" .. why .. ")") or "", r and rowLine(r) or "")
	end
	S.calendarAction = calendarAction

	local function callSpec(fn, player, args, rest)
		local ok, res = pcall(fn, player, args, rest)
		if not ok then
			S.warn("/event handler failed: %s", tostring(res))
			return "failed: " .. tostring(res)
		end
		return res
	end

	-- -> text, logId (nil = no per-event GM log line), logParam
	function S.eventCommand(player, param)
		param = (param or ""):gsub("^%s+", ""):gsub("%s+$", "")
		local words = {}
		for w in param:gmatch("%S+") do
			words[#words + 1] = w
		end
		local action = (words[1] or ""):lower()
		local now = os.time()

		if action == "" or action == "list" then
			return S.eventListText(now)
		elseif action == "date" then
			local dn = Calendar.parseDate(words[2] or "")
			if not dn then
				return "Usage: /event date <yyyy-mm-dd> [force]\n" .. USAGE
			end
			local ts = Calendar.dayStartTs(dn, S.ssOffset) + 3600
			local force = words[3] == "force"
			local report = S.evaluate(ts, { dryRun = not force, reason = force and "gm-date" or nil })
			local L = { S.listText(report) }
			local act, tr = {}, {}
			for _, r in ipairs(report.rows) do
				if r.current then
					act[#act + 1] = r.def.id
				end
				if r.trans and not r.def.planned then
					tr[#tr + 1] = r.def.id .. ":" .. r.trans
				end
			end
			L[#L + 1] = "active at " .. S.fmtTs(ts) .. ": " .. table.concat(act, ", ")
			L[#L + 1] = "transitions vs stored state: " .. (#tr > 0 and table.concat(tr, " ") or "none")
			return table.concat(L, "\n")
		elseif action == "xml" then
			local _, n, dropped = S.writeSchedule(now)
			local entries = S.scheduleEntries(now, S.preservedEvents(nil))
			local L = { string.format("events.xml: %d generated entries (%d dropped by the 4/day cap) -> %s", n or 0, dropped or 0, S.schedulePath()) }
			for _, e in ipairs(entries) do
				L[#L + 1] = string.format("  %-24s %s -> %s%s", e.def.name, Calendar.formatDnUS(e.startDn), Calendar.formatDnUS(e.endDn), e.def.display.seasonal and " (seasonal)" or "")
			end
			return table.concat(L, "\n")
		end

		local id = S.resolveEvent(words[2])
		if not id then
			return string.format("Unknown event '%s'.\n%s", tostring(words[2] or ""), S.eventListText(now))
		end
		local args = {}
		for i = 3, #words do
			args[#args + 1] = words[i]
		end
		local rest = param:match("^%S+%s+%S+%s+(.*)$") or ""
		local g = S.gms[id] or { actions = {} }
		local logId = g.logPrefix or id
		local logParam = action .. (rest ~= "" and (" " .. rest) or "")

		if action == "info" then
			return S.eventInfoText(player, id, args, rest), logId, logParam
		elseif action == "start" or action == "stop" then
			local out
			if g[action] then
				out = callSpec(g[action], player, args, rest)
			else
				local _, text = calendarAction(action, id, args[1], now)
				out = text
			end
			local after = g[action == "start" and "onStart" or "onStop"]
			if after then
				local extra = callSpec(after, player, args, rest)
				if extra and extra ~= "" then
					out = tostring(out) .. "\n" .. tostring(extra)
				end
			end
			return tostring(out), logId, logParam
		elseif action == "clear" or action == "roll" then
			local _, text = calendarAction(action, id, nil, now)
			return text, logId, logParam
		end

		local a = g.actions and g.actions[action]
		if not a then
			local acts = actionNames(id)
			return string.format("Unknown action '%s' for %s. Its actions: info, start, stop, clear%s\n%s", action, id, #acts > 0 and (", " .. table.concat(acts, ", ")) or "", USAGE)
		end
		local out = callSpec(a.run, player, args, rest)
		return tostring(out or "done"), logId, logParam
	end

	-- headless self-test (SEASONAL_SELFTEST) and the golden runtime test: no player
	function S.commandText(param)
		return (S.eventCommand(nil, param))
	end
end
