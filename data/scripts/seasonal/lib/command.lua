--[[
	Seasonal events: /seasonal GM command (text building; the TalkAction lives in seasonal.lua).

	/seasonal [list]               every event: state, window, next
	/seasonal start <id> [days]    GM start (until the server save `days` days ahead, default 1)
	/seasonal stop <id>            stop the running occurrence (until it would end anyway)
	/seasonal clear <id>           drop a GM start/stop override
	/seasonal roll <id>            re-roll today's chance roll (+ variant) of a chance event
	/seasonal date <yyyy-mm-dd> [force]
	                               simulate the evaluation one hour after that day's server save:
	                               dry run (no KV, no hooks, unrolled chances shown as ~);
	                               `force` runs it for real (persists, runs hooks) - test only
	/seasonal xml                  regenerate data/XML/events.xml now and show its entries
]]

return function(S)
	local Calendar = S.Calendar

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

	function S.listText(report)
		local L = {}
		L[#L + 1] = string.format("Seasonal events - event day %s%s", Calendar.formatDn(report.today), report.dry and " (simulated, dry run)" or "")
		local planned = {}
		for _, r in ipairs(report.rows) do
			if r.def.planned then
				planned[#planned + 1] = r.def.id
			else
				L[#L + 1] = rowLine(r)
			end
		end
		L[#L + 1] = "planned (calendar only): " .. table.concat(planned, ", ")
		if EventsScheduler and report.showRates then
			L[#L + 1] = string.format("rates now: exp %s skill %s loot %s spawn %s (C++ EventsScheduler exp %d skill %d loot %d spawn %d)", tostring(SCHEDULE_EXP_RATE), tostring(SCHEDULE_SKILL_RATE), tostring(SCHEDULE_LOOT_RATE), tostring(SCHEDULE_SPAWN_RATE), EventsScheduler.getEventSExp(), EventsScheduler.getEventSSkill(), EventsScheduler.getEventSLoot(), EventsScheduler.getSpawnMonsterSchedule())
		end
		if report.showRates and kv then
			L[#L + 1] = string.format("daily reward multiplier x%s (KV eventscheduler/daily-reward-multiplier)", tostring(kv:scoped("eventscheduler"):get("daily-reward-multiplier") or 1))
		end
		return table.concat(L, "\n")
	end

	local function activeIds(report)
		local a = {}
		for _, r in ipairs(report.rows) do
			if r.current then
				a[#a + 1] = r.def.id
			end
		end
		return a
	end

	function S.commandText(param)
		param = (param or ""):gsub("^%s+", ""):gsub("%s+$", "")
		local args = {}
		for w in param:gmatch("%S+") do
			args[#args + 1] = w
		end
		local cmd = (args[1] or "list"):lower()
		local id = args[2]
		local now = os.time()

		if cmd == "list" then
			local report = S.evaluate(now, { dryRun = true })
			report.showRates, report.dry = true, false
			return S.listText(report)
		elseif cmd == "start" or cmd == "stop" or cmd == "clear" or cmd == "roll" then
			if not id or not S.byId[id] then
				return "Unknown event '" .. tostring(id) .. "'. /seasonal list shows the ids."
			end
			local ok, why
			if cmd == "start" then
				ok, why = S.forceStart(id, args[3], now)
			elseif cmd == "stop" then
				ok, why = S.forceStop(id, now)
			elseif cmd == "roll" then
				ok, why = S.reroll(id, now)
			else
				S.clearForce(id)
				ok = true
			end
			if not ok then
				return string.format("/seasonal %s %s refused: %s", cmd, id, tostring(why))
			end
			local report = S.evaluate(now, { reason = "gm" })
			for _, r in ipairs(report.rows) do
				if r.def.id == id then
					return string.format("/seasonal %s %s: done%s\n%s", cmd, id, why and (" (" .. why .. ")") or "", rowLine(r))
				end
			end
			return "done"
		elseif cmd == "date" then
			local dn = Calendar.parseDate(id or "")
			if not dn then
				return "Usage: /seasonal date <yyyy-mm-dd> [force]"
			end
			local ts = Calendar.dayStartTs(dn, S.ssOffset) + 3600
			local force = args[3] == "force"
			local report = S.evaluate(ts, { dryRun = not force, reason = force and "gm-date" or nil })
			local L = { S.listText(report) }
			L[#L + 1] = "active at " .. S.fmtTs(ts) .. ": " .. table.concat(activeIds(report), ", ")
			local tr = {}
			for _, r in ipairs(report.rows) do
				if r.trans and not r.def.planned then
					tr[#tr + 1] = r.def.id .. ":" .. r.trans
				end
			end
			L[#L + 1] = "transitions vs stored state: " .. (#tr > 0 and table.concat(tr, " ") or "none")
			return table.concat(L, "\n")
		elseif cmd == "xml" then
			local ok, n, dropped = S.writeSchedule(now)
			local entries = S.scheduleEntries(now, S.preservedEvents(nil))
			local L = { string.format("events.xml: %d generated entries (%d dropped by the 4/day cap) -> %s", n or 0, dropped or 0, S.schedulePath()) }
			for _, e in ipairs(entries) do
				L[#L + 1] = string.format("  %-24s %s -> %s%s", e.def.name, Calendar.formatDnUS(e.startDn), Calendar.formatDnUS(e.endDn), e.def.display.seasonal and " (seasonal)" or "")
			end
			return table.concat(L, "\n")
		end
		return "Usage: /seasonal [list] | start <id> [days] | stop <id> | clear <id> | roll <id> | date <yyyy-mm-dd> [force] | xml"
	end
end
