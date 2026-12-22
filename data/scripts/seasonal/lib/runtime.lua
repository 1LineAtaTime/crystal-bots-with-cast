--[[
	Seasonal events: runtime.

	Evaluated at boot (onStartup) and at the configured server save (onTime); there is NO think
	loop. Our servers restart at every server save (globalServerSaveShutdown = true) and may
	also be started ad hoc for a local play session, so everything that spans days is counted
	in REAL time stored in KV, never in boots.

	KV scope `seasonal` (public; the C++ player bots read it, keep the shape):
	  seasonal/<id> = { active, occ, startTs, endTs, rewardUntil, roll }
	    active       boolean: running right now
	    occ          the occurrence key: server-save timestamp of its start day (a GM start
	                 uses its own start time). Per-player claims are keyed by it (Cake's runId).
	    startTs/endTs real window of that occurrence (unix seconds, endTs exclusive)
	    rewardUntil  endTs + rewardDays (== endTs when the event has no reward period)
	    roll         chance roll 1..100 of that occurrence, -1 = none / not rolled yet
	  The occurrence described is: the running one; else the one whose reward period is still
	  running; else the next one (active=false); all zeros when there is none (manual/planned).
	  Written for EVERY registered id at each evaluation (a missing key costs a DB read).

	KV scope `seasonal_state` (private): seasonal_state/<id> = { rolls = { ["<dn>"] = roll,
	  ["<dn>t"] = time offset }, variants = { ["<dn>"] = n }, forced, forcedAt, forcedUntil,
	  forcedOcc, lastTs, baseline }. Rolls are drawn once per occurrence, at its server save, and
	  persisted, so a restart never re-rolls.

	Hooks (attached with Seasonal.content(id, {...}); never for external or planned events)
	  onStart(ctx)    once per occurrence (KV-tracked across restarts)
	  onEnd(ctx)      once per occurrence
	  onActive(ctx)   once per PROCESS while active (boot, or the live start): non-persistent
	                  world state such as NPCs, waves, overlays. ctx.boot tells boot from live.
	  onInactive(ctx) live stop in a process that ran onActive (GM stop, server without the
	                  server-save shutdown). A restart makes it unnecessary.
]]

return function(Calendar, defs, config)
	local S = {
		Calendar = Calendar,
		defs = defs,
		byId = {},
		contents = {},
		config = config or {},
		SCOPE = "seasonal",
		STATE_SCOPE = "seasonal_state",
		LOOKBACK = 62,
		LOOKAHEAD = 400,
		cache = {},
		evaluated = false,
	}
	for _, def in ipairs(defs) do
		S.byId[def.id] = def
	end

	-- Survives /reload scripts (the Lua state is kept): what this PROCESS has applied.
	SEASONAL_APPLIED = SEASONAL_APPLIED or {}
	S.applied = SEASONAL_APPLIED

	local function log(fmt, ...)
		local msg = "[Seasonal] " .. string.format(fmt, ...)
		if logger and logger.info then
			logger.info(msg)
		else
			print(msg)
		end
	end
	local function warn(fmt, ...)
		local msg = "[Seasonal] " .. string.format(fmt, ...)
		if logger and logger.warn then
			logger.warn(msg)
		else
			print(msg)
		end
	end
	S.log, S.warn = log, warn

	S.ssOffset = Calendar.parseTime(configManager and configManager.getString(configKeys.GLOBAL_SERVER_SAVE_TIME) or "06:00:00")

	local function pubKV()
		return kv:scoped(S.SCOPE)
	end
	local function stateKV()
		return kv:scoped(S.STATE_SCOPE)
	end

	function S.today(now)
		return Calendar.eventDay(now or os.time(), S.ssOffset)
	end

	-- The server-save day as os.date("*t")-like { year, month, day }: the calendar day an event
	-- day belongs to (before the save time it is still the previous day). External scripts
	-- with a sub-window inside their Seasonal window (Christmas raids, Halloween Hare) use it.
	function S.gameDate(now)
		local y, m, d = Calendar.civil(S.today(now))
		return { year = y, month = m, day = d }
	end

	function S.fmtTs(ts)
		if not ts or ts <= 0 then
			return "-"
		end
		return os.date("%Y-%m-%d %H:%M", ts)
	end

	-- -----------------------------------------------------------------------------------------
	-- State
	-- -----------------------------------------------------------------------------------------
	function S.getState(id)
		local v = stateKV():get(id)
		if type(v) ~= "table" then
			v = {}
		end
		v.rolls = type(v.rolls) == "table" and v.rolls or {}
		v.variants = type(v.variants) == "table" and v.variants or {}
		v.forced = v.forced or ""
		v.forcedAt = v.forcedAt or 0
		v.forcedUntil = v.forcedUntil or 0
		v.forcedOcc = v.forcedOcc or 0
		v.lastTs = v.lastTs or 0
		return v
	end

	-- KV values are written to the DB at the next save; seasonal state is persisted at once so a
	-- crash or a killed local server never loses a roll or a GM override.
	function S.setState(id, st)
		local k = stateKV()
		k:set(id, st)
		k:persist(id)
	end

	local function pruneRolls(st, today)
		local cut = today - S.LOOKBACK
		for _, tbl in ipairs({ st.rolls, st.variants }) do
			for k in pairs(tbl) do
				local dn = tonumber(tostring(k):match("^(%-?%d+)"))
				if dn and dn < cut then
					tbl[k] = nil
				end
			end
		end
	end

	local function occTs(o)
		if o.forced then
			return o.startTs
		end
		return Calendar.dayStartTs(o.startDn, S.ssOffset)
	end
	S.occTs = occTs

	-- -----------------------------------------------------------------------------------------
	-- Per-definition computation (no hooks). Draws and persists the roll of a running chance
	-- occurrence unless opts.dryRun.
	-- -----------------------------------------------------------------------------------------
	-- An event whose window lives in data/XML/events.xml (rule = R.scheduler()): the server's
	-- EventsScheduler gives its last / current / next window, GM overrides and reward period.
	-- At (about) the present the live answer is used, so GM overrides count; for any other time
	-- the schedule as written.
	local function schedulerOcc(window, forced)
		if not window or not window.endTime or window.endTime <= 0 then
			return nil
		end
		local startDn = Calendar.eventDay(window.startTime, S.ssOffset)
		return {
			key = startDn,
			startDn = startDn,
			endDn = Calendar.eventDay(window.endTime - 1, S.ssOffset) + 1,
			startTs = window.startTime,
			endTs = window.endTime,
			rewardUntil = window.rewardUntil,
			ok = true,
			forced = forced or nil,
		}
	end

	function S.computeScheduled(def, now)
		local res = { def = def, now = now, today = S.today(now), state = S.getState(def.id), occs = {} }
		local live = math.abs(now - os.time()) <= 120
		local ev = EventsScheduler and EventsScheduler.getEvent and (live and EventsScheduler.getEvent(def.id) or EventsScheduler.getEvent(def.id, now))
		if not ev then
			warn("%s: no entry with this id in data/XML/events.xml", def.id)
		end
		local current, last, nextOcc
		if ev and ev.enabled then
			current = ev.active and schedulerOcc(ev.current, ev.forced) or nil
			last = schedulerOcc(ev.last)
			nextOcc = schedulerOcc(ev.next)
			res.stopped = ev.stopped or nil
		end
		for _, o in ipairs({ last or false, current or false, nextOcc or false }) do
			if o then
				res.occs[#res.occs + 1] = o
			end
		end
		local rel = current
		if not rel and last and last.rewardUntil and now < last.rewardUntil then
			rel = last
		end
		if not rel and nextOcc then
			rel, res.isNext = nextOcc, true
		end
		res.current, res.rel = current, rel
		res.record = {
			active = current ~= nil,
			occ = rel and rel.startTs or 0,
			startTs = rel and rel.startTs or 0,
			endTs = rel and rel.endTs or 0,
			rewardUntil = rel and (rel.rewardUntil or rel.endTs) or 0,
			roll = -1,
		}
		return res
	end

	function S.compute(def, now, opts)
		if def.rule and def.rule.type == "scheduler" then
			return S.computeScheduled(def, now)
		end
		opts = opts or {}
		local today = S.today(now)
		local st = S.getState(def.id)
		local changed = false
		local res = { def = def, now = now, today = today, state = st }

		if def.planned then
			res.occs = {}
		else
			local rule = def.rule
			if rule.type == "interval" and st.lastTs == 0 and not rule.anchor then
				-- the clock's origin: the first evaluation ever; nothing is due before `days`
				st.lastTs, st.baseline, changed = now, true, true
			end
			local ctx = { rolls = st.rolls, ssOffset = S.ssOffset, lastStartTs = st.lastTs > 0 and st.lastTs or nil }
			local occs = Calendar.occurrences(def, today - S.LOOKBACK, today + S.LOOKAHEAD, ctx)
			if rule.type == "interval" and st.baseline then
				for i = #occs, 1, -1 do
					if occs[i].startTs == st.lastTs then
						table.remove(occs, i)
					end
				end
			end
			for _, o in ipairs(occs) do
				local due = o.startDn <= today and today < o.endDn
				if o.pending and due then
					local r = math.random(1, 100)
					o.roll, o.ok, o.pending, o.rolledNow = r, r <= o.chance, false, true
					if not opts.dryRun then
						st.rolls[tostring(o.key)] = r
						changed = true
						log("roll %s day=%s roll=%d/%d -> %s", def.id, Calendar.formatDn(o.startDn), r, o.chance, o.ok and "active" or "off")
					end
				end
				if o.timePending and o.startDn <= today and today < o.endDn then
					local off = math.random(0, 86399)
					o.startTs = Calendar.dayStartTs(o.startDn, S.ssOffset) + off
					o.endTs = o.startTs + (o.endDn - o.startDn) * 86400
					o.timePending = false
					if not opts.dryRun then
						st.rolls[tostring(o.key) .. "t"] = off
						changed = true
					end
				end
			end
			res.occs = occs
		end

		-- running occurrence
		local current
		for _, o in ipairs(res.occs) do
			if o.ok and o.startTs and o.startTs <= now and now < o.endTs then
				current = o
			end
		end

		-- GM overrides
		if st.forced == "start" then
			if st.forcedUntil > now then
				local dn = Calendar.eventDay(st.forcedAt, S.ssOffset)
				current = { forced = true, key = dn, startDn = dn, endDn = Calendar.eventDay(st.forcedUntil - 1, S.ssOffset) + 1, startTs = st.forcedAt, endTs = st.forcedUntil, ok = true }
			elseif not opts.dryRun then
				st.forced, st.forcedAt, st.forcedUntil, changed = "", 0, 0, true
			end
		elseif st.forced == "stop" then
			if current and occTs(current) == st.forcedOcc then
				res.stopped = current
				current = nil
			elseif not opts.dryRun then
				st.forced, st.forcedOcc, changed = "", 0, true
			end
		end
		if def.planned then
			current = nil
		end

		-- interval: a new run moves the real-time clock
		if current and def.rule.type == "interval" and not current.forced and current.startTs ~= st.lastTs then
			if not opts.dryRun then
				st.lastTs, st.baseline, changed = current.startTs, nil, true
			end
		end

		-- the occurrence the public record describes
		local rewardSecs = (def.rewardDays or 0) * 86400
		local rel = current
		if not rel then
			for i = #res.occs, 1, -1 do
				local o = res.occs[i]
				if o.ok and o.endTs and o.endTs <= now and o.endTs + rewardSecs > now then
					rel = o
					break
				end
			end
		end
		if not rel then
			for _, o in ipairs(res.occs) do
				if (o.ok or o.pending) and o.startTs and o.startTs > now then
					rel = o
					res.isNext = true
					break
				end
			end
		end
		res.current, res.rel = current, rel
		res.record = {
			active = current ~= nil,
			occ = rel and occTs(rel) or 0,
			startTs = rel and rel.startTs or 0,
			endTs = rel and rel.endTs or 0,
			rewardUntil = rel and (rel.endTs + rewardSecs) or 0,
			roll = rel and rel.roll or -1,
		}

		if changed and not opts.dryRun then
			pruneRolls(st, today)
			S.setState(def.id, st)
		end
		return res
	end

	-- -----------------------------------------------------------------------------------------
	-- Content (behaviour attached by ../events/*.lua)
	-- -----------------------------------------------------------------------------------------
	function S.content(id, spec)
		local def = S.byId[id]
		if not def then
			warn("content for unknown event '%s' ignored", tostring(id))
			return
		end
		if def.external then
			warn("event '%s' is external: its content is ignored (the datapack script does the work)", id)
			return
		end
		S.contents[id] = spec
	end

	local function hookCtx(def, rec, extra)
		local ctx = { id = def.id, def = def, occ = rec.occ, startTs = rec.startTs, endTs = rec.endTs, rewardUntil = rec.rewardUntil, roll = rec.roll }
		for k, v in pairs(extra or {}) do
			ctx[k] = v
		end
		return ctx
	end

	local function callHook(def, name, ctx)
		local spec = S.contents[def.id]
		local fn = spec and spec[name]
		local helperFn = S.helperHooks and S.helperHooks[name]
		local ok, err = true, nil
		if helperFn and spec then
			ok, err = pcall(helperFn, def, spec, ctx)
			if not ok then
				warn("%s %s (helpers) failed: %s", def.id, name, tostring(err))
			end
		end
		if fn then
			ok, err = pcall(fn, ctx)
			if not ok then
				warn("%s %s failed: %s", def.id, name, tostring(err))
			end
		end
	end

	-- -----------------------------------------------------------------------------------------
	-- Evaluation
	-- -----------------------------------------------------------------------------------------
	--[[
		S.evaluate(now, opts) -> report
		opts.dryRun  compute only: no KV writes, no hooks, no rates, no schedule file
		opts.reason  "boot" | "serversave" | "gm" | "wake" (logged; "boot" marks onActive ctx.boot)
	]]
	-- Is the event on at any time of this server day (now .. the next server save)?
	function S.dayOn(res, now, today)
		if res.current then
			return true
		end
		local saveTs = Calendar.dayStartTs((today or S.today(now)) + 1, S.ssOffset)
		for _, o in ipairs(res.occs or {}) do
			if (o.ok or o.pending) and o.startTs and o.endTs and o.startTs < saveTs and o.endTs > now then
				return true
			end
		end
		return false
	end

	function S.evaluate(now, opts)
		opts = opts or {}
		now = now or os.time()
		local dry = opts.dryRun
		local report = { now = now, today = S.today(now), rows = {}, dry = dry, reason = opts.reason }

		for _, def in ipairs(S.defs) do
			local res = S.compute(def, now, opts)
			local prev = pubKV():get(def.id)
			local prevActive = type(prev) == "table" and prev.active == true
			local prevOcc = prevActive and prev.occ or 0
			local rec = res.record

			local trans
			if res.current then
				if not prevActive then
					trans = "start"
				elseif prevOcc ~= rec.occ then
					trans = "restart"
				end
			elseif prevActive then
				trans = "end"
			end
			res.trans, res.prev, res.dry = trans, prev, dry
			report.rows[#report.rows + 1] = res

			if not dry then
				local pk = pubKV()
				pk:set(def.id, rec)
				pk:persist(def.id)
				S.cache[def.id] = res

				-- event maps (overlay): loaded at the server start of a day the event is on, before
				-- its onActive; never live, never removed (helpers.lua: overlay)
				if opts.reason == "boot" and not def.external and not def.planned then
					local spec = S.contents[def.id]
					if spec and spec.overlay and S.helpers and S.dayOn(res, now, report.today) then
						S.helpers.loadOverlayMaps(def.id, spec.overlay, res.current and "active at boot" or "starts later today")
					end
				end

				if not def.external and not def.planned then
					local prevRec = type(prev) == "table" and prev or rec
					if trans == "end" or trans == "restart" then
						callHook(def, "onEnd", hookCtx(def, prevRec, { reason = opts.reason }))
						log("%s ended (occurrence %s)", def.id, S.fmtTs(prevRec.occ))
					end
					if trans == "start" or trans == "restart" then
						log("%s started (%s -> %s)", def.id, S.fmtTs(rec.startTs), S.fmtTs(rec.endTs))
						callHook(def, "onStart", hookCtx(def, rec, { reason = opts.reason }))
					end
					local applied = S.applied[def.id]
					if res.current then
						if applied ~= rec.occ then
							if applied then
								callHook(def, "onInactive", hookCtx(def, rec, { reason = opts.reason }))
							end
							S.applied[def.id] = rec.occ
							callHook(def, "onActive", hookCtx(def, rec, { reason = opts.reason, boot = opts.reason == "boot" }))
						end
					elseif applied then
						S.applied[def.id] = nil
						callHook(def, "onInactive", hookCtx(def, rec, { reason = opts.reason }))
					end
				elseif def.external and trans then
					log("%s (external) window %s", def.id, trans == "end" and "closed" or "open")
				end
			end
		end

		if not dry then
			S.evaluated = true
			S.applyRates(report)
			S.scheduleWakeups(report)
			if S.writeSchedule and S.config.writeSchedule ~= false then
				local ok, err = pcall(S.writeSchedule, now)
				if not ok then
					warn("events.xml generation failed: %s", tostring(err))
				end
			end
			local act = {}
			for _, r in ipairs(report.rows) do
				if r.current then
					act[#act + 1] = r.def.id .. (r.def.external and "(ext)" or "")
				end
			end
			log("evaluated (%s) event day %s: %d active [%s]", tostring(opts.reason), Calendar.formatDn(report.today), #act, table.concat(act, ", "))
		end
		return report
	end

	-- A random-time occurrence (interval rules) can start or end inside the day: re-evaluate
	-- then. This is the only timer the runtime owns; it is bounded by the next server save.
	S.wakeTimers = S.wakeTimers or {}
	function S.scheduleWakeups(report)
		local nextSS = Calendar.dayStartTs(report.today + 1, S.ssOffset)
		for _, r in ipairs(report.rows) do
			for _, o in ipairs(r.occs or {}) do
				for _, t in ipairs({ o.startTs, o.endTs }) do
					if o.ok and t and t > report.now and t < nextSS and (t - Calendar.dayStartTs(Calendar.eventDay(t, S.ssOffset), S.ssOffset)) ~= 0 then
						if not S.wakeTimers[t] and addEvent then
							S.wakeTimers[t] = true
							addEvent(function()
								S.wakeTimers[t] = nil
								S.evaluate(os.time(), { reason = "wake" })
							end, (t - report.now) * 1000 + 1000)
						end
					end
				end
			end
		end
	end

	-- -----------------------------------------------------------------------------------------
	-- Rates. Exp/skill/loot live in the SCHEDULE_* Lua globals (data/global.lua), computed as
	-- the C++ EventsScheduler value (events.xml/json, never touched by us) x our factor, so
	-- re-applying is idempotent. Spawn rate is a C++ field read when spawns load (map load,
	-- BEFORE onStartup), so it is applied at script load (S.preflightRates) through the absolute
	-- setter EventsScheduler.setSpawnMonsterSchedule (core change) when available.
	-- -----------------------------------------------------------------------------------------
	function S.rateFactors(rows)
		local f = { exp = 100, skill = 100, loot = 100, bossloot = 100, spawn = 100, dailyReward = 100 }
		for _, r in ipairs(rows) do
			if r.current and r.def.rates then
				for k, v in pairs(r.def.rates) do
					if f[k] then
						f[k] = f[k] * v / 100
					end
				end
			end
		end
		return f
	end

	function S.applySpawnRate(factor)
		if not (EventsScheduler and EventsScheduler.setSpawnMonsterSchedule and EventsScheduler.getSpawnMonsterSchedule) then
			if factor ~= 100 then
				warn("spawn-rate event active but EventsScheduler.setSpawnMonsterSchedule is missing (core change not built): ignored")
			end
			return
		end
		local cur = EventsScheduler.getSpawnMonsterSchedule()
		local saved = stateKV():get("_spawn")
		local base = cur
		if type(saved) == "table" and saved.applied == cur and saved.base then
			base = saved.base -- our own earlier value (script reload): undo it
		end
		local want = math.floor(base * factor / 100 + 0.5)
		if want ~= cur then
			EventsScheduler.setSpawnMonsterSchedule(want)
		end
		stateKV():set("_spawn", { base = base, applied = want })
		stateKV():persist("_spawn")
		SCHEDULE_SPAWN_RATE = want
		if want ~= cur then
			log("spawn rate %d%% (base %d%%, seasonal x%.2f)", want, base, factor / 100)
		end
	end

	function S.applyRates(report)
		local f = S.rateFactors(report.rows)
		if EventsScheduler then
			SCHEDULE_EXP_RATE = EventsScheduler.getEventSExp() * f.exp / 100
			SCHEDULE_SKILL_RATE = EventsScheduler.getEventSSkill() * f.skill / 100
			SCHEDULE_LOOT_RATE = EventsScheduler.getEventSLoot() * f.loot / 100
			SCHEDULE_BOSS_LOOT_RATE = EventsScheduler.getEventSBossLoot() * f.bossloot / 100
		end
		S.applySpawnRate(f.spawn)
		-- events.xml rates (and Double Daily Reward) are the scheduler's; only events defined
		-- here (Kurik's Blessing) add a factor
		if f.exp ~= 100 or f.skill ~= 100 or f.loot ~= 100 or f.bossloot ~= 100 then
			log("rates: exp %d%% skill %d%% loot %d%% bossloot %d%%", SCHEDULE_EXP_RATE or 100, SCHEDULE_SKILL_RATE or 100, SCHEDULE_LOOT_RATE or 100, SCHEDULE_BOSS_LOOT_RATE or 100)
		end
		S.lastFactors = f
	end

	-- At script load (before the map and its spawns load): only the spawn rate needs this.
	function S.preflightRates(now)
		now = now or os.time()
		local rows = {}
		for _, def in ipairs(S.defs) do
			if def.rates and def.rates.spawn and not def.planned then
				rows[#rows + 1] = S.compute(def, now)
			end
		end
		S.applySpawnRate(S.rateFactors(rows).spawn)
	end

	-- -----------------------------------------------------------------------------------------
	-- Query API (Lua). C++ bots read KV scope `seasonal` directly.
	-- -----------------------------------------------------------------------------------------
	local function resultFor(id)
		local def = S.byId[id]
		if not def then
			return nil
		end
		local c = S.evaluated and S.cache[id]
		if c then
			-- The cache is from the last evaluation (boot / server save + 30 s). A window that
			-- opened or closed since (e.g. a script's own onTime at the save time itself, before
			-- the evaluation) is recomputed instead of answered stale.
			local now = os.time()
			local stale = c.current and c.current.endTs and now >= c.current.endTs
			if not stale and not c.current then
				for _, o in ipairs(c.occs or {}) do
					if (o.ok or o.pending or o.timePending) and o.startTs and o.startTs <= now and now < (o.endTs or 0) then
						stale = true
						break
					end
				end
			end
			if not stale then
				return c
			end
			return S.compute(def, now)
		end
		-- before the boot evaluation (another script's onStartup ran first): compute without
		-- hooks; the roll it draws is persisted, so the evaluation reaches the same answer.
		return S.compute(def, os.time())
	end

	function S.isActive(id)
		local r = resultFor(id)
		return r ~= nil and r.current ~= nil
	end

	function S.active()
		local list = {}
		for _, def in ipairs(S.defs) do
			if S.isActive(def.id) then
				list[#list + 1] = def.id
			end
		end
		return list
	end

	-- { active, occ, startTs, endTs, rewardUntil, roll } (the public record) or nil
	function S.window(id)
		local r = resultFor(id)
		if not r then
			return nil
		end
		local rec = {}
		for k, v in pairs(r.record) do
			rec[k] = v
		end
		return rec
	end

	-- the next occurrence that starts after now: { startTs, endTs, chance, pending } or nil
	function S.next(id)
		local r = resultFor(id)
		if not r then
			return nil
		end
		local now = os.time()
		for _, o in ipairs(r.occs or {}) do
			if o.startTs and o.startTs > now and (o.ok or o.pending) then
				return { startTs = o.startTs, endTs = o.endTs, occ = occTs(o), chance = o.chance, pending = o.pending or false }
			end
		end
		return nil
	end

	-- A persisted variant 1..count for the running occurrence (which city, which isle ...).
	function S.variant(id, count)
		local r = resultFor(id)
		if not r or not r.current or count < 1 then
			return nil
		end
		local st = S.getState(id)
		local key = tostring(r.current.key)
		local v = tonumber(st.variants[key])
		if not v or v < 1 or v > count then
			v = math.random(1, count)
			st.variants[key] = v
			S.setState(id, st)
			log("variant %s day=%s variant=%d/%d", id, Calendar.formatDn(r.current.startDn), v, count)
		end
		return v
	end

	-- Has the player already claimed `what` in the occurrence the public record describes?
	-- (Peek without claiming: check first, hand the item out, then S.claim.) Callers should
	-- check S.isActive(id) first: outside the window and its reward days the record describes
	-- the NEXT occurrence.
	function S.claimed(player, id, what)
		local w = S.window(id)
		if not w or w.occ == 0 then
			return false
		end
		return player:kv():scoped("seasonal"):get(id .. "-" .. (what or "claim")) == w.occ
	end

	-- Per-player claim keyed by occurrence (Cake's runId pattern; a yearly flag would break for
	-- events that span New Year). Returns true once per player per occurrence.
	function S.claim(player, id, what)
		local w = S.window(id)
		if not w or w.occ == 0 then
			return false
		end
		local pkv = player:kv():scoped("seasonal")
		local key = id .. "-" .. (what or "claim")
		if pkv:get(key) == w.occ then
			return false
		end
		pkv:set(key, w.occ)
		return true
	end

	function S.hasClaimed(player, id, what)
		local w = S.window(id)
		return w ~= nil and w.occ ~= 0 and player:kv():scoped("seasonal"):get(id .. "-" .. (what or "claim")) == w.occ
	end

	-- -----------------------------------------------------------------------------------------
	-- GM controls (/event start|stop|clear|roll). An external event can be forced too: its
	-- datapack script reads Seasonal.isActive(id), so the forced window is what it sees at its
	-- next check (Cake's /event start also runs the quest's own start: events/piece_of_cake.lua).
	-- -----------------------------------------------------------------------------------------
	local function scheduled(def)
		return def and def.rule and def.rule.type == "scheduler"
	end

	-- GM overrides of an events.xml event are the scheduler's (kept in KV, rates at once)
	local function schedulerOverride(fn, ...)
		local ok, reason = fn(...)
		if updateEventRates then
			updateEventRates()
		end
		if not ok then
			return false, reason == "disabled" and "disabled in data/XML/events.xml" or "unknown event"
		end
		return true
	end

	function S.forceStart(id, days, now)
		local def = S.byId[id]
		if not def or def.planned then
			return false, def and "planned (calendar only)" or "unknown event"
		end
		now = now or os.time()
		days = math.max(1, tonumber(days) or 1)
		if scheduled(def) then
			return schedulerOverride(EventsScheduler.forceStart, id, Calendar.dayStartTs(S.today(now) + days, S.ssOffset) - now)
		end
		local st = S.getState(id)
		st.forced, st.forcedAt = "start", now
		st.forcedUntil = Calendar.dayStartTs(S.today(now) + days, S.ssOffset)
		S.setState(id, st)
		return true
	end

	function S.forceStop(id, now)
		local def = S.byId[id]
		if not def or def.planned then
			return false, def and "planned (calendar only)" or "unknown event"
		end
		now = now or os.time()
		if scheduled(def) then
			return schedulerOverride(EventsScheduler.forceStop, id)
		end
		local st = S.getState(id)
		if st.forced == "start" then
			st.forced, st.forcedAt, st.forcedUntil = "", 0, 0
			S.setState(id, st)
			st = S.getState(id)
		end
		local r = S.compute(def, now)
		if not r.current then
			return true, "not running"
		end
		st = S.getState(id)
		st.forced, st.forcedOcc = "stop", occTs(r.current)
		S.setState(id, st)
		return true
	end

	function S.clearForce(id)
		if scheduled(S.byId[id]) then
			return schedulerOverride(EventsScheduler.clearOverride, id)
		end
		local st = S.getState(id)
		st.forced, st.forcedAt, st.forcedUntil, st.forcedOcc = "", 0, 0, 0
		S.setState(id, st)
	end

	-- Re-roll today's chance roll (and variant) of a chance-based event.
	function S.reroll(id, now)
		local def = S.byId[id]
		if not def or def.planned then
			return false, "unknown or planned event"
		end
		now = now or os.time()
		local today = S.today(now)
		local st = S.getState(id)
		local hit = false
		for _, o in ipairs(Calendar.occurrences(def, today, today, { ssOffset = S.ssOffset })) do
			if o.chance then
				st.rolls[tostring(o.key)] = nil
				st.variants[tostring(o.key)] = nil
				hit = true
			end
		end
		if not hit then
			return false, "no chance-based occurrence today"
		end
		S.setState(id, st)
		return true
	end

	return S
end
