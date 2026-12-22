--[[
	Seasonal events system - entry point (issue #525, architecture v2).

	The script loader skips files whose folder is named "lib" or "events" (they load only when
	something includes them), so this is the ONLY file the loader runs from this folder. It
	includes the rest in a fixed order: the pure calendar first, then the runtime, helpers,
	schedule generator and command, then every event's content. Self-contained so the folder
	can later move verbatim to extensions/seasonal/ (Lua only, no ConfigManager keys).

	  lib/settings.lua      this system's own settings
	  lib/calendar.lua      PURE rules + day arithmetic
	  lib/definitions.lua   PURE list of events (when)
	  lib/runtime.lua       KV state, evaluation, hooks, rates, query API (Seasonal.*)
	  lib/helpers.lua       npcs / cityWaves / overlay
	  lib/schedule_xml.lua  data/XML/events.xml generator (client Event Schedule)
	  lib/command.lua       the /event GM command (every event: info/start/stop + registered actions)
	  events/*.lua          per-event content (what), via Seasonal.content(id, {...})
]]

local function baseDir()
	local src = debug and debug.getinfo and debug.getinfo(1, "S").source or ""
	local dir = src:match("^@(.*)[/\\][^/\\]+$")
	if dir then
		local f = io.open(dir .. "/lib/calendar.lua", "rb")
		if f then
			f:close()
			return dir
		end
	end
	return (CORE_DIRECTORY or "data") .. "/scripts/seasonal"
end

local BASE = baseDir()
local config = dofile(BASE .. "/lib/settings.lua")
local Calendar = dofile(BASE .. "/lib/calendar.lua")
local defs = dofile(BASE .. "/lib/definitions.lua")(Calendar)

Seasonal = dofile(BASE .. "/lib/runtime.lua")(Calendar, defs, config)
Seasonal.BASE = BASE
dofile(BASE .. "/lib/helpers.lua")(Seasonal)
dofile(BASE .. "/lib/schedule_xml.lua")(Seasonal)
dofile(BASE .. "/lib/command.lua")(Seasonal)

for _, name in ipairs(config.eventFiles or {}) do
	local ok, err = pcall(dofile, BASE .. "/events/" .. name .. ".lua")
	if not ok then
		Seasonal.warn("event file %s failed to load: %s", name, tostring(err))
	end
end

-- Spawn rate is read when the map's spawns load, which happens after the scripts load and
-- before onStartup: apply it now.
do
	local ok, err = pcall(Seasonal.preflightRates)
	if not ok then
		Seasonal.warn("rate preflight failed: %s", tostring(err))
	end
end

-- Boot evaluation
local seasonalStartup = GlobalEvent("SeasonalStartup")
function seasonalStartup.onStartup()
	Seasonal.evaluate(os.time(), { reason = "boot" })
	-- server_initialization.lua copies the C++ rates into SCHEDULE_* in its own onStartup,
	-- in no fixed order with this one: re-apply ours once every startup handler has run.
	addEvent(function()
		Seasonal.applyRates({ rows = (function()
			local rows = {}
			for _, def in ipairs(Seasonal.defs) do
				if Seasonal.cache[def.id] then
					rows[#rows + 1] = Seasonal.cache[def.id]
				end
			end
			return rows
		end)() })
	end, 0)

	-- parity of the old date rules with data/XML/events.xml:
	-- SEASONAL_PARITY="2026-12-22 400"
	local parity = os.getenv and os.getenv("SEASONAL_PARITY")
	if parity and parity ~= "" then
		local from, days = parity:match("^(%S+)%s+(%d+)")
		local ok, err = pcall(function()
			dofile((os.getenv("SEASONAL_PARITY_DIR") or "a map-building script") .. "/scheduler_parity.lua")(Seasonal, from, tonumber(days))
		end)
		if not ok then
			Seasonal.warn("parity check failed: %s", tostring(err))
		end
	end

	-- headless test hook: SEASONAL_SELFTEST="list;date 2027-02-22;info winterlight;..." runs
	-- /event commands at boot and logs their output (no game client needed)
	local selftest = os.getenv and os.getenv("SEASONAL_SELFTEST")
	if selftest and selftest ~= "" then
		addEvent(function()
			for cmd in selftest:gmatch("[^;]+") do
				Seasonal.log("selftest /event %s", cmd)
				for line in (Seasonal.commandText(cmd) .. "\n"):gmatch("([^\n]*)\n") do
					if line ~= "" then
						Seasonal.log("selftest   %s", line)
					end
				end
			end
		end, 2000)
	end
	return true
end
seasonalStartup:register()

-- Server save: transitions happen here when the server keeps running (shutdown off); with the
-- shutdown on it still runs onEnd/onStart before the restart, and the boot after it finds
-- them done. Evaluated a little past the save so a timer firing early lands on the new day.
local seasonalServerSave = GlobalEvent("SeasonalServerSave")
function seasonalServerSave.onTime(interval)
	Seasonal.evaluate(os.time() + 30, { reason = "serversave" })
	return true
end
seasonalServerSave:time(configManager.getString(configKeys.GLOBAL_SERVER_SAVE_TIME))
seasonalServerSave:register()

-- /event (data/scripts/talkactions/god/event.lua) comes here only for the events this folder still
-- drives (their per-event actions, the Mini World Change rolls); every other /event is the
-- scheduler's own. Goes with this folder once the port has moved every event out.
function Seasonal.handlesEventCommand(param)
	local verb, id = tostring(param or ""):lower():match("^%s*(%S+)%s*(%S*)")
	if verb == "roll" or verb == "xml" then
		return true
	end
	return id ~= nil and id ~= "" and Seasonal.resolveEvent(id) ~= nil
end

function Seasonal.onEventCommand(player, words, param)
	logCommand(player, words, param)
	local text, logId, logParam = Seasonal.eventCommand(player, param)
	text = tostring(text or "")
	-- one log line per output line (the journal readers match line by line, and a continuation
	-- line has no timestamp): "<id>: GM <name>: <action> <args> -> <first line>", then "<id>:   <line>"
	local prefix = logId or "event"
	local first = true
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		if first then
			Seasonal.log("%s: GM %s: %s -> %s", prefix, player:getName(), logId and (logParam or "") or ("/event " .. (param or "")), line)
			first = false
		elseif line ~= "" then
			Seasonal.log("%s:   %s", prefix, line)
		end
	end
	if #text > 240 or text:find("\n") then
		player:showTextDialog(639, text)
	else
		player:sendTextMessage(MESSAGE_ADMINISTRATOR, text)
	end
	return true
end
