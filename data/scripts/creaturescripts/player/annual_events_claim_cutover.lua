-- Fork only, one-time claims migration of the events port. The old event
-- manager is gone; claims made under it (player KV scope "seasonal", "<event>-<what>" = the start of
-- the event's window) move to the event's own KV the first time the player logs in, so nobody gets a
-- second present this year. Each moved key is removed from the old scope, so the work is done once
-- per player. Standalone: needs nothing but the player KV. Bots never log in (no onLogin), so a bot's
-- old claims stay where they are.
local moved = {
	{ from = "christmas-present", scope = "christmas", key = "present" },
	{ from = "valentine-heart-backpack", scope = "valentine", key = "heart-backpack" },
	{ from = "winterlight-percht_queen", scope = "winterlight-percht", key = "participation" },
	{ from = "lcs-wand", scope = "last_creep_standing", key = "wand" },
	{ from = "lcs-forms", scope = "last_creep_standing", key = "forms" },
	{ from = "lcs-boxes", scope = "last_creep_standing", key = "boxes" },
	{ from = "pd-mark", scope = "pirates_death", key = "mark" },
	{ from = "pd-scum", scope = "pirates_death", key = "scum" },
	{ from = "pd-bag", scope = "pirates_death", key = "bag" },
	{ from = "pd-joined", scope = "pirates_death", key = "joined" },
	{ from = "pd-journeys", scope = "pirates_death", key = "journeys" },
}

-- Events on AnnualEvents.claim: every old "<id>-<what>" claim becomes "claim-<what>" in the
-- player KV scoped by the event id.
local claimEvents = { lightbearer = true }
claimEvents.last_creep_standing = true
claimEvents.orcsoberfest = true

local claimCutover = CreatureEvent("AnnualEventsClaimCutover")
function claimCutover.onLogin(player)
	local old = player:kv():scoped("seasonal")
	if next(claimEvents) then
		for _, key in ipairs(old:keys() or {}) do
			local id, what = key:match("^([%w_]+)%-(.+)$")
			if id and claimEvents[id] then
				local value = old:get(key)
				local new = player:kv():scoped(id)
				if value ~= nil and new:get("claim-" .. what) == nil then
					new:set("claim-" .. what, value)
				end
				old:remove(key)
			end
		end
	end
	for _, m in ipairs(moved) do
		local value = old:get(m.from)
		if value ~= nil then
			local new = player:kv():scoped(m.scope)
			if new:get(m.key) == nil then
				new:set(m.key, value)
			end
			old:remove(m.from)
		end
	end
	return true
end
claimCutover:register()
