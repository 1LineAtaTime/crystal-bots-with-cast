-- Bonus weekends: the rates come from definitions.lua (rates = {...}); this only announces.
local function announce(id, text, extra)
	local spec = {
		onStart = function()
			Game.broadcastMessage(text, MESSAGE_EVENT_ADVANCE)
		end,
	}
	for k, v in pairs(extra or {}) do
		spec[k] = v
	end
	Seasonal.content(id, spec)
end
announce("bonus_xp_skill", "The XP/Skill Event has begun: double experience and skill progression until the next server save of its last day!")
announce("bonus_rapid_respawn", "Rapid Respawn has begun: creatures respawn five times faster!")
announce("bonus_double_loot", "Double Loot has begun: creatures drop twice the loot!")

-- Double Daily Reward (March): the multiplier is the `dailyReward` rate (runtime applyRates ->
-- KV eventscheduler/daily-reward-multiplier, read by the C++ DailyRewards for the claim and the
-- reward wall). Each doubled claim logs `[SEASONAL] daily reward claim ...` from C++.
local function ddrMultiplier()
	return kv and kv:scoped("eventscheduler"):get("daily-reward-multiplier") or 1
end
announce("double_daily_reward", "Double Daily Reward month: every daily reward is doubled until the end of March!", {
	onActive = function(ctx)
		-- applyRates runs right after the hooks of this evaluation: report once it has
		addEvent(function()
			Seasonal.log("double_daily_reward: active (%s) until %s, daily reward multiplier x%s", ctx.boot and "boot" or tostring(ctx.reason), Seasonal.fmtTs(ctx.endTs), tostring(ddrMultiplier()))
		end, 1000)
	end,
	onEnd = function()
		Seasonal.log("double_daily_reward: over, daily rewards back to normal")
	end,
	onInactive = function()
		addEvent(function()
			Seasonal.log("double_daily_reward: inactive, daily reward multiplier x%s", tostring(ddrMultiplier()))
		end, 1000)
	end,
})
