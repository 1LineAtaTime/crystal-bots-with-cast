-- Weaker Otherworld entrances (Edron, Dwarf Bridge): a mud stain (1066) that opens into a
-- pitfall (1067) when someone falls in; 1067 decays back to the stain after 60 seconds
-- (items.xml). The map places an always-open pitfall (1080) there. The Ankrahmun and Zao
-- holes follow the vortex rotation (globalevent_vortex_rotation.lua).
local entrances = {
	Position(33192, 31641, 7), -- Edron
	Position(32541, 32021, 7), -- Dwarf Bridge
}

local closeEntrances = GlobalEvent("HeartOfDestructionEntrancesClose")

function closeEntrances.onStartup()
	for _, position in ipairs(entrances) do
		local tile = Tile(position)
		local pitfall = tile and tile:getItemById(1080)
		if pitfall then
			pitfall:transform(1066)
		end
	end
	return true
end

closeEntrances:register()

local openEntrance = MoveEvent()

function openEntrance.onStepIn(creature, item, position, fromPosition)
	local tile = Tile(position)
	local stain = tile and tile:getItemById(1066)
	if stain then
		stain:transform(1067)
		stain:decay()
	end
	return true
end

openEntrance:type("stepin")
for _, position in ipairs(entrances) do
	openEntrance:position(position)
end
openEntrance:register()
