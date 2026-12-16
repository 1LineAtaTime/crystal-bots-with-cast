--[[
	A Piece of Cake under the one GM command, /event (data/scripts/seasonal/lib/command.lua). This
	replaces Crystal's /cakequest (talkactions_gm_cakequest.lua, Guilherme, crystalserver #895): the
	status, start and stage/raid/brutus bodies below are that command's, moved here. An upstream merge
	that brings talkactions_gm_cakequest.lua back must delete it again.

	/event info piece_of_cake          stage, substances, golems, layer, window, bites, Brutus/bonus
	/event start piece_of_cake [days]  forces the calendar window (Seasonal) + a fresh occurrence + one raid
	/event stop piece_of_cake          ends the window + wipes the quest (stage 0, bridge/bakers/Brutus gone)
	/event stage piece_of_cake <0-3>   jump to a stage (2 builds the bridge; 3 opens the mark errand)
	/event raid piece_of_cake          one raid now (stage 1 only)
	/event brutus piece_of_cake        Brutus + the world bonus now (stage 3 only)
]]

if not (Seasonal and Seasonal.gm) then
	return
end

local function stageName(stage)
	local names = {
		[0] = "inactive",
		[1] = "stage 1 (raids/substances)",
		[2] = "stage 2 (eating the cake)",
		[3] = "stage 3 (mark errand available; Brutus/bonus may still be pending until next server save)",
	}
	return names[stage] or "unknown"
end

local function resetQuest()
	CakeQuest.set(CakeQuest.Keys.Stage, 0)
	CakeQuest.set(CakeQuest.Keys.SubstancesDelivered, 0)
	CakeQuest.set(CakeQuest.Keys.GolemsLured, 0)
	CakeQuest.set(CakeQuest.Keys.CurrentLayer, 0)
	CakeQuest.set(CakeQuest.Keys.LayerProgress, 0)
	CakeQuest.set(CakeQuest.Keys.EatingWindowActive, false)
	CakeQuest.set(CakeQuest.Keys.PendingBrutusBonus, false)
	CakeQuest.set(CakeQuest.Keys.BrutusAndBonusActive, false)
	CakeQuest.set(CakeQuest.Keys.EventEndCleanedUp, false)
	CakeQuest.set(CakeQuest.Keys.WorldBonusUntil, 0)
	CakeQuest.removeBridge()
	CakeQuest.removeBakers()
	CakeQuest.removeBrutus()
end

Seasonal.gm("piece_of_cake", {
	aliases = { "cake", "cakequest" },
	info = function()
		local stage = CakeQuest.getStage()
		local bonusUntil = CakeQuest.get(CakeQuest.Keys.WorldBonusUntil, 0)
		return ("[A Piece of Cake] Stage: %s | Substances: %d/%d | Golems: %d/%d | Layer: %d/%d | Window open: %s | Bites: %d/%d | Pending Brutus/bonus: %s | Brutus/bonus active: %s%s"):format(
			stageName(stage),
			CakeQuest.get(CakeQuest.Keys.SubstancesDelivered, 0),
			CakeQuest.Config.SUBSTANCE_GOAL,
			CakeQuest.get(CakeQuest.Keys.GolemsLured, 0),
			CakeQuest.Config.GOLEM_LURE_GOAL,
			CakeQuest.get(CakeQuest.Keys.CurrentLayer, 0),
			CakeQuest.Config.LAYERS,
			tostring(CakeQuest.get(CakeQuest.Keys.EatingWindowActive, false)),
			CakeQuest.get(CakeQuest.Keys.LayerProgress, 0),
			CakeQuest.Config.BITES_REQUIRED_PER_LAYER,
			tostring(CakeQuest.get(CakeQuest.Keys.PendingBrutusBonus, false)),
			tostring(CakeQuest.get(CakeQuest.Keys.BrutusAndBonusActive, false)),
			bonusUntil > os.time() and (" | World bonus until: " .. os.date("%d/%m/%Y %H:%M", bonusUntil)) or ""
		)
	end,
	areas = function()
		local P = CakeQuest.Positions
		local list = {}
		for _, city in ipairs({ "Carlin", "Thais", "Edron", "Darashia", "Liberty Bay" }) do
			if P.Cities[city] then
				list[#list + 1] = { name = "golem raid " .. city, positions = P.Cities[city] }
			end
			if P.BakersNPCs[city] then
				list[#list + 1] = { name = "baker " .. city, pos = P.BakersNPCs[city] }
			end
		end
		local a = CakeQuest.Bridge.Area
		list[#list + 1] = { name = "cake bridge (Cormaya)", box = { x1 = a.minX, y1 = a.minY, z1 = a.z, x2 = a.maxX, y2 = a.maxY, z2 = a.z } }
		list[#list + 1] = { name = "Brutus The Baker", pos = P.Brutus }
		return list
	end,
	-- after the calendar start (window forced): the quest's own fresh occurrence + one raid
	onStart = function(player)
		CakeQuest.startFreshOccurrence()
		CakeQuest.runRaid()
		Game.broadcastMessage("A Piece of Cake was force-started by " .. (player and player:getName() or "the server") .. ".", MESSAGE_EVENT_ADVANCE)
		return "A Piece of Cake: fresh occurrence + one raid"
	end,
	onStop = function()
		resetQuest()
		return "A Piece of Cake was reset (bridge, bakers and Brutus removed)"
	end,
	actions = {
		stage = {
			usage = "<0-3>",
			run = function(player, args)
				local value = tonumber(args[1])
				if not value or value < 0 or value > 3 then
					return "usage: /event stage piece_of_cake <0-3>"
				end
				if value == 2 then
					CakeQuest.enterStage2()
				else
					CakeQuest.setStage(value)
					if value == 3 then
						CakeQuest.set(CakeQuest.Keys.PendingBrutusBonus, true)
					end
				end
				return "Stage set to " .. value .. " (" .. stageName(value) .. ")."
			end,
		},
		raid = {
			run = function()
				if CakeQuest.getStage() ~= 1 then
					return "a manual raid needs stage 1 (/event start piece_of_cake or /event stage piece_of_cake 1 first)"
				end
				CakeQuest.runRaid()
				return "Raid triggered manually."
			end,
		},
		brutus = {
			run = function()
				if CakeQuest.getStage() ~= 3 then
					return "Brutus/bonus needs stage 3 (/event stage piece_of_cake 3 first)"
				end
				CakeQuest.activateBrutusAndBonus()
				return "Brutus and the world bonus were activated manually."
			end,
		},
	},
})
