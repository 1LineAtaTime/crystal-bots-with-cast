function onUpdateDatabase()
	logger.info("Updating database to version 72 (bounty task columns up to 255)")

	-- Signed tinyint ends at 127: reroll tokens reach 255 and talisman levels 180, and one value out of range stops the whole save.
	if not db.query([[ALTER TABLE `player_bounty_tasks`
		MODIFY `reroll_tokens` tinyint UNSIGNED NOT NULL DEFAULT 0,
		MODIFY `talisman_damage_level` tinyint UNSIGNED NOT NULL DEFAULT 0,
		MODIFY `talisman_lifeleech_level` tinyint UNSIGNED NOT NULL DEFAULT 0,
		MODIFY `talisman_loot_level` tinyint UNSIGNED NOT NULL DEFAULT 0,
		MODIFY `talisman_bestiary_level` tinyint UNSIGNED NOT NULL DEFAULT 0]]) then
		error("Could not change the columns of player_bounty_tasks")
	end
end
