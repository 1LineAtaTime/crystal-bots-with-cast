-- Bonus weekends: the rates come from definitions.lua (rates = {...}); this only announces.
local function announce(id, text)
	Seasonal.content(id, {
		onStart = function()
			Game.broadcastMessage(text, MESSAGE_EVENT_ADVANCE)
		end,
	})
end
announce("bonus_xp_skill", "The XP/Skill Event has begun: double experience and skill progression until the next server save of its last day!")
announce("bonus_rapid_respawn", "Rapid Respawn has begun: creatures respawn five times faster!")
announce("bonus_double_loot", "Double Loot has begun: creatures drop twice the loot!")
announce("double_daily_reward", "Double Daily Reward month: every daily reward is doubled until the end of March!")
