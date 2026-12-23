# Bot data — `database/bots/`

This folder seeds a fresh Crystal Server database with the bot system's data: the admin
account, the bot account and its ~997 bot players, and all hunt / city-route /
market / equipment reference data.

> **The engine no longer reads the hunt and route tables.** Since the BOT_CSV
> migration (2026-08-14) it loads that data from `data/bot/authored/*.csv`, which
> ships in the repo — files `04`–`10`, `12`, `13` and `16` below are imported for
> the SQL-survey workflow (and for anything still querying them by hand), not
> because the bots need them. Files `01`–`03`, `11`, `14` and `15` are live data.
> To add or change a hunt script, edit the CSVs — see BOT_SYSTEM_DOCS.md §6c and
> `tools/cfg_importer/`. Do not edit the SQL dumps expecting the bots to notice.

## Prerequisites

1. A MySQL/MariaDB database created and reachable.
2. The repo-root **`schema.sql`** already imported into it. (This distribution's
   `schema.sql` intentionally does **not** seed the default god account or sample
   characters — those come from the dumps here.)

## Quick import

```bash
DB_HOST=127.0.0.1 DB_USER=root DB_PASS=yourpass DB_NAME=crystal ./import.sh
```

**Multi-world (Crystal).** The dumps load into world 1 (`players.world_id`, `houses`,
`house_lists`, `tile_store` default to 1). For another world, create its `worlds` row first and
run `WORLD_ID=<id> ./import.sh`: the bot players, houses, house lists and tile_store rows are
re-tagged afterwards. Player names and ids are global in Crystal's schema, so a SECOND world on
the same database needs its own population (`tools/bot_population_generator/generate.py
--world-id <id>` with a different id range and names), not a second copy of these dumps. The
world-scoped bot tables (`bot_hunt_danger`, `bot_hunt_script_stats`, `bot_startup_config`,
`bot_commands`, `bot_test_commands`, `bot_house_origin*`) carry `world_id`; a queued
`bot_commands` row runs on the server of its `world_id` (default 1).

Defaults if you omit the variables: host `127.0.0.1`, port `3306`, user `root`,
empty password, database `crystal`, world 1. Import into a **fresh** database (the data
files use plain `INSERT`s and will conflict on a re-import).

After import, the default admin login is **`god` / `god`** — change the password
after first login.

## Manual import (e.g. MySQL Workbench, no shell)

Run the files in this exact order (foreign-key / dependency order):

| # | File | Contents |
|---|------|----------|
| 00 | `00_bot_schema.sql` | all bot table DDL (`CREATE TABLE IF NOT EXISTS`), including the runtime/telemetry tables `bot_active_players`, `bot_commands`, `bot_chat_emissions`, `bot_hub_presence_60s` |
| 01 | `01_accounts.sql` | god account (`@god` / `god12345`) + bot account |
| 02 | `02_players.sql` | the GOD character + ~997 bot players |
| 03 | `03_player_storage.sql` | bot/GOD storage (mount & outfit unlocks, etc.) |
| 04 | `04_bot_hunt_scripts.sql` | hunt script headers |
| 05 | `05_bot_hunt_waypoints.sql` | hunt waypoints |
| 06 | `06_bot_hunt_targets.sql` | hunt target monsters |
| 07 | `07_bot_hunt_fields.sql` | field (fire/energy/…) handling |
| 08 | `08_bot_hunt_exclusion_zones.sql` | hunt exclusion zones |
| 09 | `09_bot_city_routes.sql` | city navigation routes |
| 10 | `10_bot_city_route_waypoints.sql` | city route waypoints |
| 11 | `11_bot_market_item_prices.sql` | market price reference (see header) |
| 12 | `12_bot_equipment.sql` | per level/vocation equipment loadouts |
| 13 | `13_bot_town_mapping.sql` | source-town → Canary-town mapping |
| 14 | `14_houses.sql` | house ownership + metadata (bots own 794 of 993 houses) |
| 15 | `15_tile_store.sql` | house furniture/items (per-house serialized tile blobs) |
| 16 | `16_ice_fishing_waypoints.sql` | `UPDATE`s (not inserts) — tags the 25 Ice Fishing Svargrond stands with the `fish:0,1` marker. Must run after `05_bot_hunt_waypoints.sql`. The live equivalent is already baked into `data/bot/authored/hunt_waypoints/28.csv`. |
| 16 | `16_runtime_compatibility.sql` | runtime tables the engine/Lua write (`bot_state_persistence`, `bot_startup_config`, `bot_nav_events`, `bot_test_commands`) + widens `players.onlinetime` and the `player_charms` counters on databases created from an older `schema.sql`. Safe to re-run. |
| 21 | `21_hunt_script_stats.sql` | `bot_hunt_script_stats` (per-world successful hunts / kills the engine counts at the end of a hunt). Without it those counters are lost (async INSERT error). Idempotent. |
| 23 | `23_bot_onlinetime_reset.sql` | zeroes the bot account's garbage `onlinetime`. Run with canary stopped. |
| 24 | `24_bot_state_persistence_saved_at.sql` | adds `bot_state_persistence.saved_at` (review); the engine restores only tasks saved within 24 h. Idempotent. **Must run before** an engine built with it starts. |
| 25 | `25_bot_hunt_danger.sql` | creates `bot_hunt_danger` (learned hunt-danger zones; also in `00_bot_schema.sql`). Idempotent; safe with canary up. Without it zones are memory-only. |
| 26 | `26_monk_conversion.sql` | Turns 199 bots (20 % of every loaded/vocation/level-band stratum) into monks / exalted monks IN PLACE — vocation, HP/mana/cap from the 10/10/25 formula, the Monk outfit for half of them. Names, levels and storage unchanged. It is how `02_players.sql` gets its monks (02 is patched by this file, never re-dumped). On a live server run it with canary **stopped** via `tools/bot_population_generator/apply_monk_conversion.sh apply` (backup + exact rollback); `26_monk_conversion.before.sql` is the snapshot rollback, `26_monk_conversion.ids.txt` the converted ids. Idempotent. |
| 27 | `27_bot_state_persistence_adv_trip.sql` | adds `bot_state_persistence.adv_trip`: an Adventurer's Stone trip survives a graceful restart. Idempotent, safe with canary up. Optional: without it the engine leaves the column out (`[ADVSTONE] persist column=0`). |
| 28 | `28_bot_level_redistribution_1800.sql` | Max bot level 1200 -> **1800**, 900-1699 from 148 to 310 bots. In-place `UPDATE` by id (`generate.py --emit-update`) of level, vocation (promotion only; the base, monks included, is kept), health(max), mana(max), experience and cap. Names, looks, towns, skills (flat 100) and storage unchanged. On a live server run it with canary **stopped** via `tools/bot_population_generator/apply_level_redistribution.sh apply` (backup + rollback regenerated from the live rows; `dryrun` proves apply/idempotence/rollback on a scratch copy first). `28_bot_level_redistribution_1800.before.sql` is the 2026-12-08 snapshot rollback of the same columns. Idempotent. Ships with the `equipment.csv` 900/1300 rows and the `equipBot` clamp 1200 -> 2000 (bot_engine .so). |
| 29 | `29_crystal_outfits_mounts.sql` | Crystal: converts the outfit / mount ownership rows of `03_player_storage.sql` (Canary's reserved storage ranges 10001001.. / 10002001.. / 10002011) into `player_outfits`, `player_mounts` and `players.currentmount`, then deletes those storage rows. **Must run before the first server start**: Crystal's first boot runs its game migrations, which load and save every player and drop the reserved-range rows (they are never kept in memory), leaving nothing to convert. Idempotent. |
| 30 | `30_bot_account_premium.sql` | moves the bot account's premium end (`lastday`) to now + `premdays` when it has already passed. The dump's `lastday` (2026-02-18) is in the past, so without this the bots are not premium and every premium spell fails silently. Idempotent. |
| 31 | `31_bot_hirelings.sql` | the 34 house hirelings of the bot-owned houses (30 owners, exported from the live Canary DB, where `/houseingest` + `/housebackfill` made them at runtime so they never reached the SQL) + every hireling skill/outfit unlocked for every bot (KV). Spawned at startup by `HirelingsInit()`. Re-runnable. |
| 32 | `32_canary_prod_state.sql.gz` | **Continue from the final Canary production state** (read-only dump of `canary_1525_port`, 2026-12-13 17:55, players_bots.sql sha256 `99078c20b009a1e6...`). Bot account only: updates the 997 bot players in place (level, experience, skills, balance, position, town, looks, ...; id/name/account/world kept) and REPLACES their `player_items` (18,696), depot inbox `player_inboxitems` (26,511), `player_storage` (254,927 before 29), `kv_store` `player.<bot>.*` (46,914), prey/taskhunt/charms/bosstiary/wheel/rewards/hirelings, the 993 `houses` (owner/paid/bids/state; name, town, size and beds stay the Crystal map's) + their `tile_store` (39,444), bot `market_offers` (20,516), `bot_hunt_danger` (94), `bot_hunt_script_stats` (283), `bot_market_item_prices` (39,969) and the bot-claimed house record `bot_house_origin` (1) + `bot_house_origin_items` (4) (the server creates these two at runtime, so 32 creates them `IF NOT EXISTS` with the DDL of `data/scripts/lib/sql/bot_house_claim.sql`, rows tagged `world_id` 1). Gzipped (18.5 MB of SQL); `import.sh` pipes it through `gzip -dc` and then **re-runs 29 and 31** (production's storage carries the Canary outfit/mount ranges 29 converts; the kv replacement drops 31's hireling unlocks). Re-runnable. `SEED_PROD_STATE=0 ./import.sh` skips it (stops at the June-August repo seed). Not in it: guilds (rebuilt from `data/bot/authored/bot_guilds.csv` at boot), `player_depotitems` (0 rows in production on 2026-12-13; the depot inbox is imported), `bot_startup_config`, telemetry. Regenerate from a newer dump with a maintainer script (local scratch MariaDB only; copies columns by name intersection with the Crystal schema). Manual import: `gzip -dc 32_canary_prod_state.sql.gz \| mysql <db>`, then 29 and 31 again. |

Then bump the auto-increment so new registrations don't collide with the seeded
bot id range:

```sql
ALTER TABLE `accounts` AUTO_INCREMENT = 65001;
ALTER TABLE `players`  AUTO_INCREMENT = 66100;
```

## Schema and `db_version`

- The bot schema is **not** a numbered migration. `data-otservbr-global/migrations/` holds
  upstream's files only, so `db_version` tracks upstream and upstream's own migrations always
  apply.
- `91_upstream_1525_schema.sql` is a **cutover-only** script, not part of the import above. It
  reconciles a database last used by the 15.00 bot server (which our old `62.lua` left at
  `db_version=62`) with upstream's migrations 56-59 and sets `db_version=59`. Run it once, with
  canary stopped and after a mysqldump, before the 15.25 port binary first starts. It is
  idempotent.

## Notes

- **No personal data.** The god account ships with the documented default
  login (account `@god` / password `god12345`), emails are placeholders, and
  last-login IPs are zeroed. Change the password after first login.
- **Data provenance** (`source` / `source_file`) is intentionally omitted from
  the dumps; the functional `source_name` routing key on city routes is kept.
  Market prices derived from CC BY-SA 3.0 data are attributed in the header
  of `11_bot_market_item_prices.sql` and `THIRD_PARTY_NOTICES.md`.
- **House data** (`14_houses.sql` / `15_tile_store.sql`) pre-seeds bot house
  ownership and the furniture in those houses. House ids match the bundled
  map (`data-global/world/world.otbm`; the same 993 houses and entries as Canary's `otservbr` map), so import these into the same map distribution. All owned
  houses belong to bots (account `65000`); there is no real-player ownership or
  bid data. Houses left unowned (owner `0`) simply won't render their stored
  items until a bot claims them.
- **Bot count at runtime** is controlled by `botPlayersOnline` in `config.lua`
  (capped at the pool). You do not need all of them online.
- **The pool itself** (how many bot characters, their level range) follows `botPoolSize` /
  `botMinLevel` / `botMaxLevel` in `config.lua`: the server reconciles it at startup
  (`data/scripts/lib/bot_pool.lua`; retires bots on shrink, restores or creates on grow, re-levels
  on a range change). The defaults (997, 8, 1800) are the seeded pool and change nothing. A seeded
  DB needs no extra file: the server creates `bot_pool_retired` (also in `00_bot_schema.sql`).
- To regenerate the bot population at a different size/name-set, see
  `tools/bot_population_generator/`.
