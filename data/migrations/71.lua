function onUpdateDatabase()
	logger.info("Updating database to version 71 (Expert PvP frag weights)")
	local existing = db.storeQuery([[SELECT 1 FROM information_schema.COLUMNS
		WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'player_kills' AND COLUMN_NAME = 'weight' LIMIT 1]])
	if existing then
		Result.free(existing)
		return
	end
	if not db.query("ALTER TABLE `player_kills` ADD COLUMN `weight` smallint(5) UNSIGNED NOT NULL DEFAULT 100") then
		error("Could not add player_kills.weight")
	end
end
