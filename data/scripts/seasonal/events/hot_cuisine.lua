-- Cooking Event / Hot Cuisine (Aug 1 -> Sep 1, `cooking_month`): Jean Pierre (data-global/npc/
-- jean_pierre.lua) is at home west of the Blue Djinn Fortress only in August (officially: Jean
-- Pierre, "Only appears during August"; Hot Cuisine Quest, "August 1st-31st"). His permanent
-- spawn was removed from data-global/world/world-npc.xml (same tile). The quest itself is
-- Crystal's: his dialog asks Seasonal.isActive("cooking_month"), and each dish's yearly repeat
-- is keyed by this occurrence (Seasonal.window("cooking_month").occ).
Seasonal.content("cooking_month", {
	npcs = {
		{ name = "Jean Pierre", pos = { x = 33066, y = 32530, z = 6 } },
	},
	onStart = function(ctx)
		Seasonal.log("cooking_month: Hot Cuisine open until %s (Jean Pierre near the Blue Djinn Fortress)", Seasonal.fmtTs(ctx.endTs))
	end,
	onEnd = function()
		Seasonal.log("cooking_month: Hot Cuisine closed, Jean Pierre has left")
	end,
})
