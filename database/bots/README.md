# Bot data — `database/bots/`

This folder seeds a fresh Crystal Server database with the bot system's data, in **one file**:
`crystal_bots.sql`. It holds the admin account, the bot account and its 997 bot players (with
their items, depot, storage, KV, prey/charms/wheel and hirelings), the bot-owned houses and their
furniture, market offers and prices, and the hunt / city-route / equipment reference data.

> **The engine does not read the hunt and route tables.** It loads that data from
> `data/bot/authored/*.csv`, which ships in the repo; the `bot_hunt_*`, `bot_city_route*`,
> `bot_equipment` and `bot_town_mapping` tables are there for SQL surveys and anything still
> querying them by hand. Players, storage, items, houses, market data and hirelings are live
> data. To add or change a hunt script, edit the CSVs (BOT_SYSTEM_DOCS.md §6c and
> `tools/cfg_importer/`), not the SQL.

## Prerequisites

1. A MySQL/MariaDB database created and reachable.
2. The repo-root **`schema.sql`** already imported into it. (This distribution's
   `schema.sql` intentionally does **not** seed the default god account or sample
   characters — those come from `crystal_bots.sql`.)

## Import

With a shell:

```bash
DB_HOST=127.0.0.1 DB_USER=root DB_PASS=yourpass DB_NAME=crystal ./import.sh
```

Without one (MySQL Workbench, HeidiSQL, ...), run `crystal_bots.sql` against the database
(after `schema.sql`), or from the command line:

```bash
mysql -u root -p crystal < crystal_bots.sql
```

Defaults of `import.sh` if you omit the variables: host `127.0.0.1`, port `3306`, user `root`,
empty password, database `crystal`, world 1. Import into a **fresh** database: the data uses
plain `INSERT`s and conflicts on a re-import. The file ends with the id-range bump
(`accounts` AUTO_INCREMENT 65001, `players` 66100) that keeps new registrations clear of the
bot ids. It takes about half a minute on a local MariaDB.

**Multi-world (Crystal).** The data loads into world 1 (`players.world_id`, `houses`,
`house_lists`, `tile_store` default to 1). For another world, create its `worlds` row first and
run `WORLD_ID=<id> ./import.sh`: the bot players, houses, house lists, tile_store and
`bot_house_origin*` rows are re-tagged afterwards. Player names and ids are global in Crystal's
schema, so a SECOND world on the same database needs its own population
(`tools/bot_population_generator/generate.py --world-id <id>` with a different id range and
names), not a second copy of this data. The world-scoped bot tables (`bot_hunt_danger`,
`bot_hunt_script_stats`, `bot_startup_config`, `bot_commands`, `bot_test_commands`,
`bot_house_origin*`) carry `world_id`; a queued `bot_commands` row runs on the server of its
`world_id` (default 1).

After import, the default admin login is account **`@god`** / password **`god12345`** —
change the password after the first login.

## What is in `crystal_bots.sql`

The file is built from the numbered SQL parts the project is developed with, in their
fresh-install order; each part starts with a `-- part NN_name.sql` banner, and a comment
that names a numbered file means that part.

| part | contents |
|---|---|
| `00_bot_schema` | all bot table DDL (`CREATE TABLE IF NOT EXISTS`), including the runtime/telemetry tables `bot_active_players`, `bot_pool_retired`, `bot_commands`, `bot_chat_emissions`, `bot_hub_presence_60s` |
| `01_accounts` | god account (`@god` / `god12345`) + bot account |
| `02_players` | the GOD character + the 997 bot players |
| `03_player_storage` | bot/GOD storage (mount & outfit unlocks, etc.) |
| `04`–`10` | hunt scripts, waypoints, targets, fields, exclusion zones, city routes and their waypoints |
| `11_bot_market_item_prices` | market price reference (attribution in its header) |
| `12_bot_equipment`, `13_bot_town_mapping` | per level/vocation equipment loadouts; source-town → town mapping |
| `14_houses`, `15_tile_store` | house ownership + metadata, and the furniture in those houses |
| `16_ice_fishing_waypoints` | tags the 25 Ice Fishing Svargrond stands with the `fish:0,1` marker |
| `16_runtime_compatibility` | runtime tables the engine/Lua write (`bot_state_persistence`, `bot_startup_config`, `bot_nav_events`, `bot_test_commands`) + wider `players.onlinetime` and `player_charms` counters |
| `21_hunt_script_stats` | `bot_hunt_script_stats` (per-world successful hunts / kills counted at the end of a hunt) |
| `23`–`25`, `27` | bot `onlinetime` reset; `bot_state_persistence.saved_at`; `bot_hunt_danger` (learned hunt-danger zones); `bot_state_persistence.adv_trip` |
| `26_monk_conversion`, `28_bot_level_redistribution_1800` | 199 bots turned into monks / exalted monks; the level spread up to 1800 |
| `29_crystal_outfits_mounts` | converts Canary's outfit / mount storage ranges into Crystal's `player_outfits`, `player_mounts` and `players.currentmount`. It must run before the first server start: Crystal's first boot drops those storage rows |
| `30_bot_account_premium` | moves the bot account's premium end to now + `premdays` (else the bots are not premium and premium spells fail) |
| `31_bot_hirelings` | the 34 house hirelings of the bot-owned houses + every hireling skill/outfit unlocked for every bot (KV) |
| `32_canary_prod_state` | **the bots continue from the final state of the Canary server they ran on**: updates the 997 bot players in place (level, experience, skills, balance, position, town, looks, ...) and replaces their items, depot inbox, storage, KV, prey/taskhunt/charms/bosstiary/wheel/rewards/hirelings, the 993 houses (owner/paid/bids/state) + their furniture, bot market offers, hunt danger/stats, market prices, and the bot-claimed house record (`bot_house_origin*`). Then `29` and `31` run again (the production storage carries the Canary outfit/mount ranges; the KV replacement drops the hireling unlocks) |
| `33_first_start` | marks the game migrations and quest key renames of today as done: a new server has no old data, and running them over every character took a minute and a half or more at the first start and cost 512 characters their wagon ticket. Later migrations still run |
| id-range bump | `ALTER TABLE accounts AUTO_INCREMENT = 65001; ALTER TABLE players AUTO_INCREMENT = 66100;` |

Not in it: guilds (rebuilt from `data/bot/authored/bot_guilds.csv` at boot), `bot_startup_config`
rows and telemetry.

## Upgrading an existing install

Never import `crystal_bots.sql` over an existing install: it is meant for an empty database and
stops at the first duplicate key. Each release ships an SQL zip with `UPGRADE.md` and `upgrade.sh`: the files
added to `import.sh`'s `FILES` list since the release you run, then any new upgrade-only file
(`9N_*.sql` in this folder: never part of a fresh install, it brings an existing database to what
a fresh install creates), all safe on an existing database. Lua migrations (`data/migrations/`)
run by themselves at the next server start.

| upgrade-only file | since | what it does |
|---|---|---|
| `92_bot_pool_expert_pvp.sql` | v2026.12.18 | `bot_pool_retired` (the server also creates it at startup), `player_kills.weight` (Expert PvP, = migration 71) and `db_version` 71 |
| `93_first_start.sql` | v2026.12.18 | the same marks as part `33_first_start`. A server that was started before has them already, then it changes nothing |
| `94_bounty_task_columns.sql` | v2026.12.18 | `player_bounty_tasks`: reroll tokens and talisman levels up to 255 (= migration 72) and `db_version` 72 |
| `95_bot_account_password.sql` | v2026.12.18 | the account that owns the bots had a public password; now no password matches it. A password you chose is kept |

## Schema and `db_version`

- The bot schema is **not** a numbered migration. `data/migrations/` holds upstream's files
  plus `71.lua` (the Expert PvP frag weights, `player_kills.weight`) and `72.lua` (the unsigned
  `player_bounty_tasks` columns), so `db_version` tracks
  upstream and upstream's own migrations always apply.

## Notes

- **No personal data.** The god account ships with the documented default
  login (account `@god` / password `god12345`), emails are placeholders, and
  last-login IPs are zeroed. Change the password after first login.
- **Data provenance** (`source` / `source_file`) is intentionally omitted from
  the data; the functional `source_name` routing key on city routes is kept.
  Market prices derived from CC BY-SA 3.0 data are attributed in the header
  of the `11_bot_market_item_prices` part and in `THIRD_PARTY_NOTICES.md`.
- **House data** pre-seeds bot house ownership and the furniture in those houses. House ids
  match the bundled map (`data-global/world/world.otbm`; the same 993 houses and entries as
  Canary's `otservbr` map), so import it with the same map distribution. All owned houses
  belong to bots (account `65000`); there is no real-player ownership or bid data. Houses left
  unowned (owner `0`) simply won't render their stored items until a bot claims them.
- **Bot count at runtime** is controlled by `botPlayersOnline` in `config.lua`
  (capped at the pool). You do not need all of them online.
- **The pool itself** (how many bot characters, their level range) follows `botPoolSize` /
  `botMinLevel` / `botMaxLevel` in `config.lua`: the server reconciles it at startup
  (`data/scripts/lib/bot_pool.lua`; it retires bots on a shrink, restores or creates bots on a
  grow, and re-levels on a range change). The seeded pool is (997, 8, 1800); `config.lua.dist` sets
  a maximum of 1300, so the first start of a new world scales the levels down once. Retired bots are listed in `bot_pool_retired` and keep their items and houses.
- To regenerate the bot population at a different size/name-set, see
  `tools/bot_population_generator/` (a maintainer tool: it writes the numbered parts of the
  development repository, which are merged into `crystal_bots.sql` for a release).
