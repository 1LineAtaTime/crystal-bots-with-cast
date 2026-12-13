local spawnByDay = true
local spawnDay = 13
local currentDay = os.date("%d")

-- Feroxa can rise only during the full moon: the seasonal calendar's `full_moon` (12th -> 15th)
-- when it is loaded (data/scripts/seasonal), else the single spawnDay.
local function isFullMoon()
	if Seasonal then
		return Seasonal.isActive("full_moon")
	end
	return spawnDay == tonumber(currentDay)
end

local grimVale = GlobalEvent("grimvale")

function grimVale.onThink(interval, lastExecution)
	local chance = Game.getStorageValue(GlobalStorage.Feroxa.Chance)
	if Game.getStorageValue(GlobalStorage.Feroxa.Active) >= 1 then
		return true
	end

	if spawnByDay then
		if Game.getStorageValue(GlobalStorage.Feroxa.Active) < 1 then
			if isFullMoon() then
				if chance <= 5 then
					addEvent(removeItems, 30 * 60 * 1000)
					addEvent(Game.loadMap, 30 * 60 * 1000, DATA_DIRECTORY .. "/world/world_changes/full_moon/middle.otbm")
					addEvent(grimvaleSpectators, 30 * 60 * 1000)
					Game.setStorageValue(GlobalStorage.Feroxa.Active, 1)
					Game.broadcastMessage("Grimvale drowns in werecreatures as the full moon reaches its apex and ancient evil returns.", MESSAGE_EVENT_ADVANCE)
				else
					Game.setStorageValue(GlobalStorage.Feroxa.Chance, math.random(1, 10))
				end
			end
		end
	end
	return true
end

grimVale:interval(60000)
grimVale:register()
