-- ============================================================================
-- 93_first_start.sql -- UPGRADE ONLY: an existing v2026.12.18 database -> this tree.
-- ----------------------------------------------------------------------------
-- A fresh install never runs it (it is not in import.sh): crystal_bots.sql already does this
-- (its part 33_first_start). Safe to run more than once.
--
-- Marks the game migrations and quest key renames of today as done. A server that was started
-- before has these marks already, then nothing changes. A database that was imported but never
-- started keeps its characters as they are, and its first start is quick.
-- ============================================================================

INSERT IGNORE INTO `kv_store` (`key_name`, `timestamp`, `value`) VALUES -- 0x3001 = true
  ('migrations.20231128213158_move_hireling_data_to_kv', 1798156800000, 0x3001),
  ('migrations.20241708000535_move_achievement_to_kv', 1798156800000, 0x3001),
  ('migrations.20241708362079_move_vip_system_to_kv', 1798156800000, 0x3001),
  ('migrations.20241708485868_move_some_storages_to_kv', 1798156800000, 0x3001),
  ('migrations.20241715984279_move_wheel_scrolls_from_storagename_to_kv', 1798156800000, 0x3001),
  ('migrations.20241715984294_quests_storages_to_kv', 1798156800000, 0x3001),
  ('migrations.20251737599334_reset_charms', 1798156800000, 0x3001);

-- GlobalStorage.KeysUpdate = QuestKeysUpdate[0].latest
INSERT IGNORE INTO `global_storage` (`key`, `value`) VALUES ('40000', '4');
