--[[
	Seasonal events: calendar (PURE).

	No game API in here: only plain Lua and os.time/os.date for local-time conversion, so
	an offline test can run this file with a stock lua/luajit interpreter.

	Model
	- A "day number" (dn) is a civil day counted from 1970-01-01 (dn 0). Arithmetic on days is
	  done on dn, never on timestamps, so month lengths, leap years and DST never matter.
	- The EVENT DAY of a timestamp is the civil date of the last server save at or before it
	  (Calendar.eventDay). Every window starts and ends at server save, as on the official site, where
	  "Dec 22 -> Jan 10" means "from the Dec 22 server save to the Jan 10 server save".
	- An occurrence is { startDn, endDn } with endDn EXCLUSIVE: active from the server save of
	  startDn to the server save of endDn. The client calendar draws it from startDn to endDn
	  inclusive (the end day carries the "*" end marker), exactly like the official schedule.
	- Chance-based occurrences (dailyChance, candidates) carry `chance`; they are decided by a
	  roll (1..100, success when roll <= chance) that the RUNTIME draws once at the occurrence's
	  server save and persists. This module never draws: it is deterministic given
	  (now, persisted rolls, persisted interval state).

	Rules (Calendar.rules.*)
	- fixed{ "06-21", "06-25" } or fixed{ { "03-15", "03-23" }, { "09-15", "09-23" } }
	      yearly month-day windows; a window whose end is before its start wraps the year.
	- nthWeekday{ months = { 3, 10 }, n = 2, weekday = FRIDAY, toN = 3 }   (or days = 7)
	      starts on the n-th weekday of each listed month, ends on the toN-th weekday of the
	      same month (or `days` later).
	- monthly{ from = 12, to = 15, except = { 3, 9, 10 } }
	      every month from day `from` to day `to` (to <= from wraps into the next month).
	- dates{ { "2026-12-04", "2026-12-07" }, ... }      absolute, operator-edited list.
	- dailyChance{ pct = 10, window = <rule or nil> }   one occurrence per day, each rolled.
	- candidates{ rule = <rule>, chance = 50 }          each occurrence of `rule` is rolled once.
	- interval{ days = 180, duration = 1, randomTime = true, anchor = "2027-01-01" }
	      the next occurrence starts `days` after the previous one, measured in REAL time from
	      the persisted last start (never boots). With randomTime the start falls at a random
	      second of its day (the offset is a persisted roll too).
	- manual{}                                          never on its own; GM start only.
	- external{ rule = <rule> }                         a working datapack script does the
	      work; the rule only mirrors its window (display, bots, /event list).
]]

local Calendar = {}

Calendar.SUNDAY, Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY = 1, 2, 3, 4
Calendar.THURSDAY, Calendar.FRIDAY, Calendar.SATURDAY = 5, 6, 7

local floor = math.floor

local function fdiv(a, b)
	return floor(a / b)
end

-- ---------------------------------------------------------------------------------------------
-- Civil day arithmetic (H. Hinnant's days_from_civil / civil_from_days)
-- ---------------------------------------------------------------------------------------------
function Calendar.dayNumber(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = fdiv(y, 400)
	local yoe = y - era * 400
	local mp = (m + 9) % 12
	local doy = fdiv(153 * mp + 2, 5) + d - 1
	local doe = yoe * 365 + fdiv(yoe, 4) - fdiv(yoe, 100) + doy
	return era * 146097 + doe - 719468
end

function Calendar.civil(dn)
	local z = dn + 719468
	local era = fdiv(z, 146097)
	local doe = z - era * 146097
	local yoe = fdiv(doe - fdiv(doe, 1460) + fdiv(doe, 36524) - fdiv(doe, 146096), 365)
	local y = yoe + era * 400
	local doy = doe - (365 * yoe + fdiv(yoe, 4) - fdiv(yoe, 100))
	local mp = fdiv(5 * doy + 2, 153)
	local d = doy - fdiv(153 * mp + 2, 5) + 1
	local m = mp < 10 and mp + 3 or mp - 9
	if m <= 2 then
		y = y + 1
	end
	return y, m, d
end

-- 1 = Sunday .. 7 = Saturday (the os.date("*t").wday convention). dn 0 was a Thursday.
function Calendar.weekday(dn)
	return (dn + 4) % 7 + 1
end

function Calendar.daysInMonth(y, m)
	local ny, nm = y, m + 1
	if nm > 12 then
		ny, nm = y + 1, 1
	end
	return Calendar.dayNumber(ny, nm, 1) - Calendar.dayNumber(y, m, 1)
end

function Calendar.formatDn(dn)
	local y, m, d = Calendar.civil(dn)
	return string.format("%04d-%02d-%02d", y, m, d)
end

-- M/D/YYYY, the format of data/XML/events.xml (login.php, the local launcher, C++ parser).
function Calendar.formatDnUS(dn)
	local y, m, d = Calendar.civil(dn)
	return string.format("%d/%d/%d", m, d, y)
end

function Calendar.parseDate(s)
	local y, m, d = tostring(s):match("^%s*(%d%d%d%d)%-(%d%d?)%-(%d%d?)%s*$")
	if not y then
		return nil
	end
	y, m, d = tonumber(y), tonumber(m), tonumber(d)
	if m < 1 or m > 12 or d < 1 or d > Calendar.daysInMonth(y, m) then
		return nil
	end
	return Calendar.dayNumber(y, m, d)
end

local function parseMonthDay(s)
	local m, d = tostring(s):match("^%s*(%d%d?)%-(%d%d?)%s*$")
	assert(m, "seasonal calendar: bad month-day '" .. tostring(s) .. "' (want MM-DD)")
	return tonumber(m), tonumber(d)
end

-- ---------------------------------------------------------------------------------------------
-- Server-save clock
-- ---------------------------------------------------------------------------------------------
-- "06:00:00" -> 21600
function Calendar.parseTime(s)
	local h, mi, se = tostring(s or ""):match("^%s*(%d%d?):(%d%d)%:?(%d*)%s*$")
	if not h then
		return 0
	end
	return tonumber(h) * 3600 + tonumber(mi) * 60 + (tonumber(se) or 0)
end

-- Local timestamp of the server save on day dn.
function Calendar.dayStartTs(dn, ssOffset)
	local y, m, d = Calendar.civil(dn)
	local off = ssOffset or 0
	return os.time({ year = y, month = m, day = d, hour = fdiv(off, 3600), min = fdiv(off % 3600, 60), sec = off % 60 })
end

-- The event day of `ts`: the civil date of the last server save at or before it.
function Calendar.eventDay(ts, ssOffset)
	local t = os.date("*t", ts)
	local dn = Calendar.dayNumber(t.year, t.month, t.day)
	if t.hour * 3600 + t.min * 60 + t.sec < (ssOffset or 0) then
		dn = dn - 1
	end
	return dn
end

-- ---------------------------------------------------------------------------------------------
-- Rules
-- ---------------------------------------------------------------------------------------------
local rules = {}
Calendar.rules = rules

function rules.fixed(spec)
	local windows = {}
	if type(spec[1]) == "table" then
		for _, w in ipairs(spec) do
			windows[#windows + 1] = { w[1], w[2] }
		end
	else
		windows[1] = { spec[1], spec[2] }
	end
	local parsed = {}
	for _, w in ipairs(windows) do
		local m1, d1 = parseMonthDay(w[1])
		local m2, d2 = parseMonthDay(w[2])
		parsed[#parsed + 1] = { m1 = m1, d1 = d1, m2 = m2, d2 = d2, wraps = (m2 * 100 + d2) <= (m1 * 100 + d1) }
	end
	return { type = "fixed", windows = parsed }
end

function rules.nthWeekday(spec)
	assert(spec.months and spec.n and spec.weekday, "seasonal calendar: nthWeekday needs months, n, weekday")
	assert(spec.toN or spec.days, "seasonal calendar: nthWeekday needs toN or days")
	return { type = "nthWeekday", months = spec.months, n = spec.n, weekday = spec.weekday, toN = spec.toN, days = spec.days }
end

-- The `weekday` that falls on day fromDay..toDay of each month (minus `except`), lasting `days`;
-- `toDayIn = { [month] = day }` lowers toDay in those months.
-- A Pirate's Death to Me: the Friday on the 18th-23rd (18th-20th in February and June), Friday -> Monday server save.
function rules.weekdayInRange(spec)
	local except = {}
	for _, m in ipairs(spec.except or {}) do
		except[m] = true
	end
	return { type = "weekdayInRange", weekday = spec.weekday, fromDay = spec.fromDay, toDay = spec.toDay, days = spec.days or 1, except = except, toDayIn = spec.toDayIn or {} }
end

function rules.monthly(spec)
	local except = {}
	for _, m in ipairs(spec.except or {}) do
		except[m] = true
	end
	return { type = "monthly", from = spec.from, to = spec.to, except = except }
end

function rules.dates(list)
	local parsed = {}
	for _, w in ipairs(list) do
		local s, e = Calendar.parseDate(w[1]), Calendar.parseDate(w[2])
		assert(s and e and e > s, "seasonal calendar: bad dates entry " .. tostring(w[1]) .. " -> " .. tostring(w[2]))
		parsed[#parsed + 1] = { s, e }
	end
	return { type = "dates", list = parsed }
end

function rules.dailyChance(spec)
	return { type = "dailyChance", pct = spec.pct or spec[1], window = spec.window }
end

function rules.candidates(spec)
	return { type = "candidates", rule = assert(spec.rule, "candidates needs rule"), chance = spec.chance or 50 }
end

function rules.interval(spec)
	return {
		type = "interval",
		days = assert(spec.days, "interval needs days"),
		duration = spec.duration or 1,
		randomTime = spec.randomTime and true or false,
		anchor = spec.anchor and Calendar.parseDate(spec.anchor) or nil,
	}
end

function rules.manual()
	return { type = "manual" }
end

-- The window comes from the server's event schedule (data/XML/events.xml, by id): the runtime
-- asks EventsScheduler; this module generates nothing for it.
function rules.scheduler()
	return { type = "scheduler" }
end

function rules.external(spec)
	return { type = "external", rule = spec and spec.rule or nil }
end

-- ---------------------------------------------------------------------------------------------
-- Occurrence generation
-- ---------------------------------------------------------------------------------------------
local generators = {}

local function overlaps(occ, fromDn, toDn)
	return occ.endDn > fromDn and occ.startDn <= toDn
end

generators.fixed = function(rule, fromDn, toDn, out)
	local y1 = Calendar.civil(fromDn) - 1
	local y2 = Calendar.civil(toDn)
	for y = y1, y2 do
		for _, w in ipairs(rule.windows) do
			local s = Calendar.dayNumber(y, w.m1, w.d1)
			local e = Calendar.dayNumber(w.wraps and (y + 1) or y, w.m2, w.d2)
			out[#out + 1] = { startDn = s, endDn = e }
		end
	end
end

local function nthWeekdayOfMonth(y, m, n, wd)
	local first = Calendar.dayNumber(y, m, 1)
	local shift = (wd - Calendar.weekday(first)) % 7
	return first + shift + (n - 1) * 7
end

generators.nthWeekday = function(rule, fromDn, toDn, out)
	local y1 = Calendar.civil(fromDn) - 1
	local y2 = Calendar.civil(toDn)
	for y = y1, y2 do
		for _, m in ipairs(rule.months) do
			local s = nthWeekdayOfMonth(y, m, rule.n, rule.weekday)
			local e = rule.days and (s + rule.days) or nthWeekdayOfMonth(y, m, rule.toN, rule.weekday)
			out[#out + 1] = { startDn = s, endDn = e }
		end
	end
end

generators.monthly = function(rule, fromDn, toDn, out)
	local y, m = Calendar.civil(fromDn)
	-- start one month early so a window that began last month is seen
	m = m - 1
	if m < 1 then
		y, m = y - 1, 12
	end
	while true do
		local first = Calendar.dayNumber(y, m, 1)
		if first > toDn then
			break
		end
		if not rule.except[m] then
			local s = first + rule.from - 1
			local e
			if rule.to > rule.from then
				e = first + rule.to - 1
			else
				local ny, nm = y, m + 1
				if nm > 12 then
					ny, nm = y + 1, 1
				end
				e = Calendar.dayNumber(ny, nm, rule.to)
			end
			out[#out + 1] = { startDn = s, endDn = e }
		end
		m = m + 1
		if m > 12 then
			y, m = y + 1, 1
		end
	end
end

generators.weekdayInRange = function(rule, fromDn, toDn, out)
	local y, m = Calendar.civil(fromDn)
	m = m - 1
	if m < 1 then
		y, m = y - 1, 12
	end
	while Calendar.dayNumber(y, m, 1) <= toDn do
		if not rule.except[m] then
			for d = rule.fromDay, math.min((rule.toDayIn or {})[m] or rule.toDay, Calendar.daysInMonth(y, m)) do
				local dn = Calendar.dayNumber(y, m, d)
				if Calendar.weekday(dn) == rule.weekday then
					out[#out + 1] = { startDn = dn, endDn = dn + rule.days }
				end
			end
		end
		m = m + 1
		if m > 12 then
			y, m = y + 1, 1
		end
	end
end

generators.dates = function(rule, fromDn, toDn, out)
	for _, w in ipairs(rule.list) do
		out[#out + 1] = { startDn = w[1], endDn = w[2] }
	end
end

local function generate(rule, fromDn, toDn, ctx)
	local out = {}
	local t = rule.type
	if generators[t] then
		generators[t](rule, fromDn, toDn, out)
	elseif t == "external" then
		if rule.rule then
			out = generate(rule.rule, fromDn, toDn, ctx)
		end
	elseif t == "dailyChance" then
		local allowed
		if rule.window then
			allowed = generate(rule.window, fromDn, toDn, ctx)
		end
		for dn = fromDn, toDn do
			local ok = true
			if allowed then
				ok = false
				for _, w in ipairs(allowed) do
					if dn >= w.startDn and dn < w.endDn then
						ok = true
						break
					end
				end
			end
			if ok then
				out[#out + 1] = { startDn = dn, endDn = dn + 1, chance = rule.pct }
			end
		end
	elseif t == "candidates" then
		for _, occ in ipairs(generate(rule.rule, fromDn, toDn, ctx)) do
			occ.chance = rule.chance
			out[#out + 1] = occ
		end
	elseif t == "interval" then
		-- Real time: the next start is `days` after the persisted last start. Without a last
		-- start the anchor (if any) is the first occurrence; otherwise the runtime records the
		-- first evaluation as the clock's origin and nothing is due yet.
		local last = ctx and ctx.lastStartTs
		local startDn
		if last and last > 0 then
			-- the last one (it may still be running) ...
			local lastDn = Calendar.eventDay(last, ctx.ssOffset)
			out[#out + 1] = { startDn = lastDn, endDn = lastDn + rule.duration, startTs = last, endTs = last + rule.duration * 86400, interval = true }
			-- ... and the next one
			local nextTs = last + rule.days * 86400
			startDn = Calendar.eventDay(nextTs, ctx.ssOffset)
		elseif rule.anchor then
			startDn = rule.anchor
		end
		if startDn then
			out[#out + 1] = { startDn = startDn, endDn = startDn + rule.duration, interval = true, randomTime = rule.randomTime }
		end
	end
	-- manual: nothing
	return out
end

--[[
	Calendar.occurrences(def, fromDn, toDn, ctx) -> sorted list of occurrences overlapping
	[fromDn, toDn]. Each: { startDn, endDn, key, chance?, roll?, ok, pending }.
	ctx (all optional):
	  rolls       = { ["<startDn>"] = roll 1..100, ["<startDn>t"] = second-of-day offset }
	  lastStartTs = interval rules: real start time of the previous occurrence
	  ssOffset    = server save, seconds after midnight (startTs/endTs are filled when given)
]]
function Calendar.occurrences(def, fromDn, toDn, ctx)
	ctx = ctx or {}
	local rule = def.rule or def
	local raw = generate(rule, fromDn, toDn, ctx)
	local list, seen = {}, {}
	for _, occ in ipairs(raw) do
		if overlaps(occ, fromDn, toDn) and not seen[occ.startDn] then
			seen[occ.startDn] = true
			occ.key = occ.startDn
			local rolls = ctx.rolls
			if occ.chance then
				local r = rolls and rolls[tostring(occ.key)]
				if r then
					occ.roll = r
					occ.ok = r <= occ.chance
					occ.pending = false
				else
					occ.ok = false
					occ.pending = true
				end
			else
				occ.ok = true
				occ.pending = false
			end
			if ctx.ssOffset then
				occ.startTs = occ.startTs or Calendar.dayStartTs(occ.startDn, ctx.ssOffset)
				occ.endTs = occ.endTs or Calendar.dayStartTs(occ.endDn, ctx.ssOffset)
				if occ.randomTime then
					local off = rolls and rolls[tostring(occ.key) .. "t"]
					if off then
						occ.startTs = Calendar.dayStartTs(occ.startDn, ctx.ssOffset) + off
						occ.endTs = occ.startTs + (occ.endDn - occ.startDn) * 86400
					else
						occ.timePending = true
					end
				end
			end
			list[#list + 1] = occ
		end
	end
	table.sort(list, function(a, b)
		return a.startDn < b.startDn
	end)
	return list
end

-- Convenience for the golden test and the XML generator: plain { startDn, endDn } pairs of the
-- occurrences that are certain (no pending roll) and successful.
function Calendar.windows(def, fromDn, toDn, ctx)
	local out = {}
	for _, occ in ipairs(Calendar.occurrences(def, fromDn, toDn, ctx)) do
		if occ.ok then
			out[#out + 1] = occ
		end
	end
	return out
end

return Calendar
