#!/usr/bin/env bash
# ============================================================================
# import.sh — load the bot schema + data into a Crystal Server database.
# ----------------------------------------------------------------------------
# Prerequisite: the main `schema.sql` (repo root) must already be imported into
# the target database. This script then creates the bot tables and loads the
# bundled bot data (god account, bot account, GOD character, and all bot players
# + hunt/route/market/equipment data), in foreign-key order.
#
# Usage:
#   ./import.sh                 # uses the defaults below (local install)
#   DB_HOST=127.0.0.1 DB_USER=root DB_PASS=secret DB_NAME=crystal ./import.sh
#   WORLD_ID=2 ./import.sh      # multi-world: the dumps load into world 1; WORLD_ID re-tags the
#                               # bot players, houses, house lists and tile_store rows afterwards
#
# Re-runnable: schema uses CREATE TABLE IF NOT EXISTS, but the data files use
# plain INSERTs — importing twice into the same DB will fail on duplicate keys.
# Import into a FRESH database.
# ============================================================================
set -euo pipefail

DB_HOST="${DB_HOST:-127.0.0.1}"
DB_PORT="${DB_PORT:-3306}"
DB_USER="${DB_USER:-root}"
DB_PASS="${DB_PASS:-}"
DB_NAME="${DB_NAME:-crystal}"
WORLD_ID="${WORLD_ID:-1}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mysql_args=(-h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER")
[ -n "$DB_PASS" ] && mysql_args+=("-p$DB_PASS")
mysql_args+=("$DB_NAME")

run() {
  echo ">> importing $1"
  mysql "${mysql_args[@]}" < "$DIR/$1"
}

# Order matters: schema first, then parents before children (FKs).
FILES=(
  00_bot_schema.sql
  01_accounts.sql
  02_players.sql
  03_player_storage.sql
  04_bot_hunt_scripts.sql
  05_bot_hunt_waypoints.sql
  06_bot_hunt_targets.sql
  07_bot_hunt_fields.sql
  08_bot_hunt_exclusion_zones.sql
  09_bot_city_routes.sql
  10_bot_city_route_waypoints.sql
  11_bot_market_item_prices.sql
  12_bot_equipment.sql
  13_bot_town_mapping.sql
  14_houses.sql
  15_tile_store.sql
  16_ice_fishing_waypoints.sql
  16_runtime_compatibility.sql
  21_hunt_script_stats.sql
  23_bot_onlinetime_reset.sql
  24_bot_state_persistence_saved_at.sql
  25_bot_hunt_danger.sql
  26_monk_conversion.sql
  27_bot_state_persistence_adv_trip.sql
  28_bot_level_redistribution_1800.sql
  29_crystal_outfits_mounts.sql
  30_bot_account_premium.sql
  31_bot_hirelings.sql
)

for f in "${FILES[@]}"; do run "$f"; done

# Keep new account/character registrations clear of the seeded bot id space.
echo ">> bumping AUTO_INCREMENT past the bot id range"
mysql "${mysql_args[@]}" <<'SQL'
ALTER TABLE `accounts` AUTO_INCREMENT = 65001;
ALTER TABLE `players`  AUTO_INCREMENT = 66100;
SQL

if [ "$WORLD_ID" != "1" ]; then
  echo ">> re-tagging the imported bot rows to world $WORLD_ID"
  mysql "${mysql_args[@]}" <<SQL
UPDATE \`players\` SET \`world_id\` = $WORLD_ID WHERE \`account_id\` IN (1, 65000);
UPDATE \`houses\` SET \`world_id\` = $WORLD_ID WHERE \`world_id\` = 1;
UPDATE \`house_lists\` SET \`world_id\` = $WORLD_ID WHERE \`world_id\` = 1;
UPDATE \`tile_store\` SET \`world_id\` = $WORLD_ID WHERE \`world_id\` = 1;
SQL
fi

echo "Done. Bot data imported into '$DB_NAME'. Default admin login: @god / god12345 (change it)."
