# Crystal Bots with Cast

A ready-to-run fork of [Crystal Server](https://github.com/zimbadev/crystalserver)
that adds **autonomous bot players** and a **cast (spectator) system**, so a fresh
server feels populated, and anyone can watch a live character (including bots)
without an account.

- **Bot players** hunt, travel between cities, chat, trade on the market, own
  houses, form parties and guilds, take part in seasonal events, and defend
  themselves. You choose how many are online, and how big the bot pool is (997 by default).
- **Cast** lets spectators log in with the account name `@cast` and watch any bot;
  bots broadcast automatically and wake on click.
- Speaks **protocol 15.30**: connect with [CrystalOTC](https://github.com/zimbadev/CrystalOTC)
  (Windows; it has no Linux build, so on Linux use [OTClient Redemption](https://github.com/opentibiabr/otclient)).

This is the Crystal Server port of
[canary-bots-with-cast](https://github.com/1LineAtaTime/canary-bots-with-cast): the same bot
engine and behaviour on both cores. The full history is kept: upstream Crystal Server's commits
are untouched (same SHAs), and every commit of the port sits on top of them.

## What's in it

**World & liveness**
- Bots idle, wander, dwell at points of interest, and travel between 14 cities on their own.
- **Ambient roam**: bots materialise on a vetted tile just off your screen, wander nearby across floors, then hibernate back when you leave, so the world feels lived-in wherever *you* are. Ambient bots stay inside city areas by default (`botAmbientCitiesOnly`).
- Bots nobody can see **hibernate**; they wake within 100-200 ms when a player or cast viewer arrives, and never appear on a real player's screen out of thin air.
- **Proximity weighting** biases what hibernated bots do next toward where real players are.
- **Rookstayers**: a few low-level bots live around the NPCs of Rookgaard, Dawnport and Newhaven, on top of your bot count
  (`botRookstayersPct` in `config.lua`, 0 = none). They start no fights and only defend themselves.
- **Density caps** keep a crowd from piling onto one player, in three concentric rings.
- Human motion: mid-walk pauses, turn-in-place fidgets, mounts, per-bot outfits and personalities.
- Bots occasionally **drop a cheap item** where they stop, leaving litter that makes areas look used.

**Seasonal events** *(new since the Canary README)*
- Every event runs on Crystal Server's **events scheduler**, from one file: `data/XML/events.xml`.
  The dates need **no year**: fixed days (`12/12`-`01/01`, wrapping into the next year), a day of
  the month over listed months, or the n-th weekday of a month. The calendar repeats every year
  with no edits, and recurring windows switch at the **server save**, like on Global. Each event's
  content lives in `data-global/scripts/annual_events/<id>/`.
- The **bonus weekends** follow Global's 2025/2026 pattern every year: XP/Skill (first Friday of
  March, May, July and September, third Friday of November, and December 23-29), Double Skill
  (first Friday of June), Rapid Respawn (first Friday of February, June, August and December) and
  Double Daily Reward (all of March).
- At startup the server writes `data/XML/events_calendar.xml` (this year's and next year's
  windows) for the website and the client's event calendar.
- Bots join Crystal's calendar events the way players do: **A Piece of Cake** (golem luring, the
  cake tower, Brutus' errand, King Chuck's feast), **Halloween**, **Full Moon** and **Cooking**,
  **Mini World Changes** (Stampede, Fury Gates, Nightmare Isles), **The Lightbearer**, **Christmas**
  (Grynch raids, Santa), **Winterlight Solstice** (Percht Island), **Orcsoberfest**, **Rise of
  Devovorga**, **Nimmersatt's Lair**, **Last Creep Standing**, **A Pirate's Death to Me** and more.
- Each event stage is a strategy (trigger nodes plus multipliers that switch generic behaviour
  off), after AzerothCore mod-playerbots' raid strategies. The stock event scripts are unchanged:
  the engine reads their state and acts inside them like a player would.
- One GM command for every event: **`/event list`**, `/event info <id>`, `/event start <id> [days]`
  (until a server save), `/event stop <id>`, `/event clear <id>` (back to the schedule) and
  `/event date <yyyy-mm-dd>` (the schedule on another day). Event maps ship as standalone `.otbm` files loaded at server start.
- Bots that join are capped per event, roll a join chance (`botEventJoinChancePct`), and leave
  on their own.

**Server-save rhythm** *(new)*
- The **daily reward** can be claimed once per server-save period, as on Global (missed periods
  use a Reward Joker, else the streak resets); one **Reward Joker** arrives at the first server save
  of each month (at most 3).
- The **Dream Scar** champion follows the fixed five-boss cycle and moves on once per server save.
- Rashid, the Dream Courts, raid weekdays, the Heart of Destruction vortex, the boosted creature
  and boss, and house auctions all follow the server save.
- **Oramond voting**: Rathleton's magistrate topics (shortcut, dungeon, boss, raid) are decided by
  player votes cast at Marvin, counted every 14 days at the Monday server save, as on Global.
- **Simulated bot votes**: bots also vote, without being awake: in Oramond, for a wizard in The Colours of Magic, and
  towards the shared goals of Bewitched, Demon's Lullaby, the Autumn Vintage and the Tibia Anniversary. Every chance
  is a `botVotes*` setting in `config.lua`; `/botvotes status` shows the counts.

**Boss raids** *(new)*
- Once a day about 38 bots do **warzones 1, 2 and 3** as one group, and later the same day **warzones 4, 5 and 6**. They come
  from different cities through the gnome entrances, clear the way behind the main tank, kill the three bosses and go home.
- Every vocation has its own part in each fight: who holds the boss, who heals, who shoots from the rows behind.
- Time of day, group size, lowest levels and how well they fight (in percent) are in the "BOSS RAIDS" section of `config.lua`.
  Watch one in the cast: the server window names the main tank when a raid is called.

**Navigation**
- True **multi-floor routing** over a portal graph: stairs, ladders, ropes, holes, levitate chains and teleporters.
- **Door-aware planner**: doors are waypoints, and a bot walks to a far blocking door and opens it.
- **City-route detour splicing** removes pointless z-excursions from authored routes.
- Per-bot **path jitter**, **walking lanes**, **junction branching** and **route-phase desync**: two bots on the same street pick different tiles instead of forming a conga line.
- **NPC approach anchors** so a bot walks up to an NPC and greets it, instead of standing on top of it.
- Tick deadlines and caches keep pathfinding off the critical path; an offline simulator gates changes.

**Hunting**
- 347 enabled hunt scripts, including multi-leg quest routes, with one bot per spawn.
- **Lure mode**: hold fire, walk the patrol while a pack trails you, then engage it all at once.
- **Kite-backtrack**: a cornered keep-distance bot retraces walked waypoints instead of tanking.
- Bots **loot the corpses** they killed, and buy potions, food and runes.
- Supply behaviour: potions, food, **rune crafting**, and **fishing** (they fight back at the shore).

**Parties & guilds**
- Bots accept your party invite from the client, and **walk in to assemble** rather than teleporting.
- Followers trail the leader's actual path, replaying floor transitions exactly.
- Bot-led party hunts with elected leadership, a bounded wait for stragglers, and a population cap.
- **Bot guilds and alliances**; an attacked guild bot calls its allies. Player guilds can invite bots
  (`/botguild invite <bot>`), and those bots may come to help when a player attacks a member.

**Combat & PvP**
- Vocation-appropriate spell ladders (monks included), healing, support spells and runes.
- Self-defense, retaliation, and a party that joins its leader's fight.
- Occasional **gang raids** and random PK, all observer-gated and rate-limited.
- **How well bots fight**, in percent: one number each for hunting alone, teams of bots, teams with a real player, PvP, events and
  warzones ("BOT EFFICIENCY" section of `config.lua`). 100 is the default; at 80 every bot lets one turn in five pass.

**Market: an Auction-House bot, like AHbot on WoW emulators**
- Ships with a **pre-populated market**, so the board is never empty on a fresh server.
- **Survives long breaks**: bot offers that got old while the server was off get new dates at the next start, and a
  thin or empty board fills itself in the background while you play.
- Bots **continuously create new buy and sell orders**, cancel stale ones, and re-stock the book.
- **Real player orders are prioritised**: every offer owned by a human gets its own independent roll each sweep, then a price gate: bots deliberately overpay on the sell side and under-bid on the buy side so a fairly-priced listing actually clears.
- Depth caps steer new offers to empty books; no-reference items are guarded against gold-faucet abuse.
- Every knob is in `config.lua`, and each sweep logs one `[MARKET_ACCEPT]` line with a per-reason breakdown.

**Chat & trade**
- ~4,400-template corpus: observer-gated local banter, keyword replies, and PMs (even to hibernated bots).
- Trade adverts on the **Advertising** channel, deduplicated across the whole population.
- Trade with a bot through the normal trade window; `wts`/`wtb` lines on Advertising get a PM quote,
  and a bot that agrees walks over to you to trade. World Chat "lf ek, ed 300+" recruits bots into your team.

**Houses & shrines**
- Bots own and furnish ~794 houses; they idle, use hirelings, train on dummies and use lockers.
- Players can claim or sub-own a bot house; releasing it hands it back with the furniture restored.
- Bots idle at **reward and imbuing shrines**, including shrines standing inside houses.

**Population** *(new)*
- **Bot pool from `config.lua`**: `botPoolSize`, `botMinLevel` and `botMaxLevel` (997, 8 and 1300;
  the shipped database goes up to 1800 and is scaled down at the first start). At startup the server reconciles the bot characters with them: a smaller
  pool retires bots (kept in the database with their items and houses, never loaded), a bigger
  one brings retired bots back first and then creates new ones (unique names, vocations and towns
  kept balanced), and a new level range re-levels the pool. Unchanged values write nothing.
- **Time-of-day population** (off by default, `botPopulationTimeOfDay`): the online bots follow
  24 hourly percentages of `botPlayersOnline`, with a hard floor and a per-minute login/logout
  limit. Only bots between tasks log out, and never one a player can see.

**Client**
- Bots never send a diagonal turn (a creature has four facings): the official 15.30 client
  crashed on that during bot PvP fights.
- `deployment/otclient_mods/client_calendarfix/`: a CrystalOTC add-on (copy it into the
  client's `mods` folder) that draws event windows crossing New Year, and next year's windows,
  on the right calendar pages.
- Spell words can be orange (`emoteSpells = true`, off by default) and still be hidden with the client's
  *Show Spells* options. `deployment/client/fix_spelltext.py` makes CrystalOTC support both.

**Engine & operations**
- The bot engine is a **modular C++ shared library**: ~121k lines in 43 translation units compiled into one `libbot_engine.so` (linked statically into `crystalserver.exe` on Windows).
- **Hot-reload** (Linux): `/cavebot reload` swaps the engine and re-reads all authored data with no server restart.
- Authored bot data is **CSV in git** (`data/bot/authored/`): no database round-trip to add a hunt.
- Deep `/cavebot` command surface and a debug mode with a live ASCII heartbeat grid.
- A **live World Map** web page showing where every online character is (see below).

---

Behavior, commands, and tuning: **[data/scripts/lib/BOT_SYSTEM_DOCS.md](data/scripts/lib/BOT_SYSTEM_DOCS.md)**.
Complete developer documentation (architecture, behavior internals, performance,
and tuning) for continuing development: **[data/scripts/lib/BOT_SYSTEM_DOCS_EXTENDED.md](data/scripts/lib/BOT_SYSTEM_DOCS_EXTENDED.md)**.

## 🎥 Demo

<sub>The clips and screenshots below were recorded on the Canary implementation
([canary-bots-with-cast](https://github.com/1LineAtaTime/canary-bots-with-cast)). The bot
system is the same on Crystal Server; the client and some map details differ.</sub>

Clips of the bot system in action: 720p/60fps (the two ~5-minute "tour" clips are 480p/60fps). Click any clip to play.

Only the "GOD" and "Legolas" characters are being controlled manually to demonstrate the bot features. The rest of the players are ALL bots.

### Bots living in the world

**Bots walking around the city**

https://github.com/user-attachments/assets/dbed64ea-f161-43d2-9145-d106bedecf01

**Adventurer-stone bots**

https://github.com/user-attachments/assets/762f2661-866e-43f5-8c08-980f7c166a36

**Houses owned &amp; decorated by bots**

https://github.com/user-attachments/assets/282b8c4e-047e-4dd3-bb2d-3972e45b9d56

### Hunting &amp; questing

**Bot team hunt** _(~5 min, in 3 parts)_

Part 1

https://github.com/user-attachments/assets/71c8b5b1-83c7-4b7c-b3db-4c9e2c5f3385

Part 2

https://github.com/user-attachments/assets/aad08b1e-14e1-4835-b701-d13a2c23b992

Part 3

https://github.com/user-attachments/assets/318778e7-ac0a-4ef7-a292-df20398615e5

**Bots questing**

https://github.com/user-attachments/assets/677683d3-a918-4173-9fa2-84a8b06a31fa

**Full tour: depot, cities &amp; more** _(~5 min)_

https://github.com/user-attachments/assets/5c86888e-603b-4c44-9041-f940f94e14ad

### PvP / PK

**PK bot team jumping a player**

https://github.com/user-attachments/assets/6ed612d8-e7cc-43e0-8032-c52b8664483e

**PK bot chasing a player**

https://github.com/user-attachments/assets/21e2b835-3b74-4758-9b87-460d076bb60b

### Systems

**Cast character list**

https://github.com/user-attachments/assets/f8275ba5-20b4-4e05-82fe-6592361d3c8f

**Market bot offers**

https://github.com/user-attachments/assets/022c82b5-0315-4f14-a618-3c7d3e77eca1

## 📸 Screenshots

<sub>Recorded on the Canary implementation, like the clips above.</sub>

### Live World Map

A MyAAC Community page plotting every online bot from the position columns
the server already persists: no extra telemetry, no load on the game server.

**Overview**: floor-agnostic, every character by x/y over the world artwork:

![World Map — Overview](assets/pics/world-map-overview.png)

**Floors**: per-floor minimap renders with a `− 7 +` stepper, showing only the
characters actually on that floor:

![World Map — Floors](assets/pics/world-map-floors.png)

### Market

Bots keep the auction house stocked and clear real players' orders:

![Bot market offers](assets/pics/market.png)

### Advertising channel

Bots post deduplicated trade adverts, so the trade channel is never dead:

![Bots on the Advertising channel](assets/pics/advertising-channel.png)

### Cast chat: live bot activity log

While spectating, the Cast Chat channel streams what the bot is actually doing,
which doubles as the debugging surface:

![Cast chat with bot activity log](assets/pics/cast-chat-bot-log.png)

> [!NOTE]
> **Base version.** This repository is a fork of `zimbadev/crystalserver`. `main` contains
> upstream up to commit **`05f51a5a0`** (2026-12-10, protocol 15.30), with upstream's commits
> kept as they are, and adds the bot + cast features on top. Use that commit as the reference
> point for the underlying Crystal Server version.

## Tested on

| | |
|---|---|
| Host | Windows 11 laptop (local MariaDB 11.4), plus Linux builds in CI |
| Scale | 500-bot waves with every bot held awake, seasonal events on |
| Client | CrystalOTC (protocol 15.30) |

The Canary implementation runs a few hundred bots on a 4-vCPU / 8 GB Proxmox LXC container
(Ubuntu 22.04); the engine is the same here.

---

## Quick start

There are two ways to run it: **our prebuilt binaries** or **build the server yourself**. Crystal Server
keeps the world map in git (`data-global/world/world.otbm`), so there is no separate map download.

### Which download?

| Channel | Where | What it is |
|---|---|---|
| **Latest release** (stable) | [Releases → Latest](https://github.com/1LineAtaTime/crystal-bots-with-cast/releases/latest) | A versioned, tested package. Use this unless you want the newest changes. |
| **Beta pre-release** (automatic) | [`ci-beta`](https://github.com/1LineAtaTime/crystal-bots-with-cast/releases/tag/ci-beta) | Built automatically from the [`beta`](https://github.com/1LineAtaTime/crystal-bots-with-cast/tree/beta) branch, at most once a day and only when `beta` has new commits. Newest fixes and features, **not** manually tested. Always a pre-release, never "Latest". |

Each release's notes list its exact assets and step-by-step commands; the summary below
applies to both.

---

### Option A: Use our release binaries

#### A1. Fresh install

1. Download the binaries for your OS plus the runtime data:
   - **Linux x64:** `crystalserver` + `libbot_engine.so` (beta: `crystal-bots-beta-linux-x64.tar.gz`).
     Needs glibc ≥ 2.35 and GCC 13's `libstdc++` (Ubuntu 24.04 has it; on Ubuntu 22.04
     install `libstdc++6` from `ppa:ubuntu-toolchain-r/test`).
   - **Windows x64:** `crystalserver.exe` (beta: `crystal-bots-beta-win64.zip`). The bot engine is
     linked in: no DLLs, no VC++ redistributable.
   - **Runtime data** `crystal-bots-runtime-<tag>.tar.gz` (beta: `crystal-bots-beta-runtime.tar.gz`):
     `data/`, `data-global/` with the world map, `data-crystal/`, `database/` (the bot data in
     one file, `database/bots/crystal_bots.sql`: accounts, bots, market, houses, hirelings, ...), `schema.sql`, `config.lua.dist`.
     Extract it next to the binaries.
2. Create the database, then fill it either way:
   ```bash
   mysql -u root -p -e "CREATE DATABASE crystal DEFAULT CHARACTER SET utf8mb3;"
   ```
   - **Ready-made:** import the one-file database from `crystal-bots-<tag>-db-fresh.zip`
     (beta: `crystal-bots-beta-db-fresh.zip`): `mysql -u root -p crystal < crystal-bots-<tag>-fresh.sql`
   - **From the sources:** import `schema.sql`, then the bot data, one file:
     `mysql -u root -p crystal < database/bots/crystal_bots.sql`
     (or `cd database/bots && DB_USER=root DB_PASS=yourpass DB_NAME=crystal ./import.sh`;
     the same files are in `crystal-bots-<tag>-sql.zip` under `fresh/`)
3. `cp config.lua.dist config.lua`, then set your `mysql*` connection and `ip`. Crystal takes the
   game port and address from the `worlds` table (`schema.sql` seeds `127.0.0.1:7172`): edit that
   row if the server is not local.
4. Start `crystalserver` (`crystalserver.exe` on Windows). The first boot finishes the Lua migrations.

#### A2. Upgrading an existing install

1. Stop the server and back up the database (`mysqldump`).
2. Apply the new SQL, in order: the release's `crystal-bots-<tag>-sql.zip` `upgrade.sh` (or the
   files of its `upgrade/` folder in the order `UPGRADE.md` lists; see
   [database/bots/README.md](database/bots/README.md)).
3. Replace the binaries, `data/`, `data-global/` and `data-crystal/`. Keep your `config.lua`
   (compare it with the new `config.lua.dist` for new keys).
4. Start the server: it applies any new Lua migration by itself.

> Never import the fresh-install database over an existing install: it replaces your
> accounts and characters.

---

### Option B: Build the server yourself

The build toolchain (vcpkg + CMake) is identical to upstream Crystal Server. If you are new to
building it, follow upstream's guided installers (`linux_installer.sh`,
`crystal_windows_installer.ps1`) or its docs for the vcpkg/`VCPKG_ROOT` setup first, then build
**this** repo (it already contains the bot engine source). Use `main` for the latest release,
or `beta` for the newest changes.

#### B1. Linux

```bash
git clone https://github.com/1LineAtaTime/crystal-bots-with-cast.git crystal-bots
cd crystal-bots            # git checkout beta   for the newest changes
cmake --preset linux-release -DTOGGLE_BIN_FOLDER=ON
cmake --build --preset linux-release -j4
# Low-RAM machines: build with fewer jobs, e.g.
#   cmake --build build/linux-release -j2
```

Outputs `crystalserver` and `libbot_engine.so` under `build/linux-release/bin/`. Copy both into
your server working directory. Builds are portable (`-march=x86-64`) unless you turn on
`OPTIONS_ENABLE_NATIVE_ARCH`.

#### B2. Windows

```powershell
cmake --preset windows-release
cmake --build --preset windows-release
```

Builds one `crystalserver.exe` with the bot engine linked in statically. There is no
`/cavebot reload` on Windows: restart the server instead.

#### B3. Database

- **Fresh install:**
  ```bash
  mysql -u root -p -e "CREATE DATABASE crystal DEFAULT CHARACTER SET utf8mb3;"
  mysql -u root -p crystal < schema.sql
  # The bot data, one file (god account, bot account, bots, market, houses, ...):
  mysql -u root -p crystal < database/bots/crystal_bots.sql
  ```
  (`database/bots/import.sh` does the same and can re-tag the rows for another world; see
  [database/bots/README.md](database/bots/README.md).)
- **Upgrading an existing database:** stop the server, back up, then run the files listed
  after `crystal_bots.sql` in `database/bots/import.sh` that are new since the version you
  built before, in that order.
  The server applies its own Lua migrations at the next start.

#### B4. Configure and run

```bash
cp config.lua.dist config.lua
```

Edit `config.lua`: set your `mysql*` connection, `ip = "127.0.0.1"` for a local install,
and the bot keys (see below). Crystal takes the game address and port from the `worlds` row of
`worldId` (`schema.sql` seeds `127.0.0.1:7172`): edit that row for a server that is not local.
Then start `crystalserver` (on Linux the `.so` is loaded automatically). Connect with CrystalOTC
(or OTClient Redemption on Linux) at protocol 15.30.

---

### Logins

Default logins: account **`@god`** / password **`god12345`** (gamemaster, change it), and
**`@cast`** with any password to watch any bot.

---

### Optional: website, cast and client

- **Client:** [CrystalOTC](https://github.com/zimbadev/CrystalOTC) (protocol 15.30). Its
  `data/things/1530/` assets are not part of its repository; see its README. **CrystalOTC has
  no Linux build** (upstream publishes Windows only): on Linux use
  [OTClient Redemption](https://github.com/opentibiabr/otclient), compile CrystalOTC from source,
  or run its Windows build under Wine/Proton.
- **Website / login:** CrystalOTC logs in over HTTP through `login.php`. Install
  [MyAAC](https://github.com/slawkens/myaac) and drop in our `deployment/web/login.php`: it
  serves the normal account login and routes the viewer account `@cast` (bot camera). The world
  it hands the client (name, address, game port) is Crystal's `worlds` row for `worldId`, and the
  character list only holds that world's characters. See
  [deployment/client/README.md](deployment/client/README.md) for the client `init.lua`
  (`Services` / `Servers_init`) settings.
- **World Map page:** `deployment/web/plugins/worldmap/`, a MyAAC plugin that adds a live map
  under *Community* showing where every online bot is, with a floor-agnostic overview layer and
  a per-floor layer. Install notes:
  [plugins/worldmap/README.md](deployment/web/plugins/worldmap/README.md).

---

## Bots at a glance

- **How many:** `botPlayersOnline` in `config.lua` (default `500`, capped at the pool). The pool
  itself is `botPoolSize` (default `997`) with levels `botMinLevel`-`botMaxLevel` (`8`-`1300`);
  `botPopulationTimeOfDay = true` makes the online count follow the hour of the day.
- **What they do:** idle/wander, walk to POIs (depot/temple/shops/NPCs), hunt,
  travel by boat, chat (observer-gated banter + trade ads + keyword replies),
  trade on the market and with players, own & furnish houses, form parties and guilds,
  join seasonal events, defend themselves, and occasionally run gang raids. Bots no one
  can see **hibernate** to keep CPU flat and **wake** when a player or cast viewer comes near.
- **Geared & alive:** level/vocation-appropriate equipment with forge tiers and
  imbuements, mounts, human-like mid-walk pauses, and the occasional dropped item.

### Key commands

**Player-facing**: anyone can use these:

| Command | Purpose |
|---|---|
| `/cavebot claim [name]` | **Reserve the hunt spawn you're standing in**: the bot working it leaves and no bot takes it for ~1h. It also flags you as hunting, so while you're outside a town, wandering bots stay away and the hunt selector stops steering bots toward you. |
| `/cavebot release` | Release the spawn **and** clear the hunting flag |
| `/party <vocs> [min,max] [teleport]` | Summon bots into your party, e.g. `/party ek,ed 100,500`. They **walk in** to assemble; `teleport` forces instant assembly instead |
| `/party leave` | Dismiss your party bots (each rolls its next activity from where it stands) |
| `/party spawn auto [monsters]` | Your party bots **hunt the spawn you're in**: the tank walks its round and gathers that many monsters at a time, the others play their roles, the loot is yours. `/party spawn <hunt>` names a hunt, `/party spawn stop` ends it. Saying `spawn auto 4` in the party channel works too |
| *(client invite)* | Inviting a bot from the game client works too: it accepts after 1.5-4.5s unless it's mid-fight or on a bot party hunt |
| `/botguild invite <bot>` | Guild leader or vice-leader: invite a bot player into your guild. It accepts or declines (max 5 bots per guild, level up to 3x your top member, never while your guild is at war) and PMs you the answer. PMing the bot `ginvite` works too |
| `/botguild kick <bot>` | Guild leader or vice-leader: remove a bot from your guild (or PM it `gkick`) |
| `/botguild list` | The bots in your guild |
| `/house "<name>" owner` | Claim a free bot house (needs no house + enough gold for rent) |
| `/house "<name>" sub-owner` | Become sub-owner of a bot house |
| `/house "<name>" release` | Release a house you claimed: the bot reclaims it, furniture restored verbatim |
| `/cast on` · `/cast off` | Broadcast your own character. Only when `allowPlayerCast = true` in `config.lua` (default `false`) |

Spectate: log in with account name **`@cast`** and pick a character.

**Gamemaster**: `/event list`, `/event info|start|stop|clear <id>`, `/event date <yyyy-mm-dd>`,
`/cavebot raid status|start|stop|on|off` (boss raids), `/cavebot efficiency` (how well bots fight), and the `/cavebot`
admin surface. They also work in the server window, where `help` lists them all.
Full command list: [BOT_SYSTEM_DOCS.md §12](data/scripts/lib/BOT_SYSTEM_DOCS.md).

| Gamemaster command | Purpose |
|---|---|
| `/createchar <account name or e-mail>, <name>[, vocation][, level][, male\|female][, town]` | Make a character on an account, e.g. `/createchar @god, Some Name, knight, 100, female`. With only the account and the name it is the one the website makes: no vocation, level 1 |
| `/renamechar <character>, <new name>` | Give a character another name, e.g. `/renamechar Some Name, Other Name`. An online character is logged out |

### Configuration (`config.lua`)

All **392** `bot*` keys live in `config.lua`: there is deliberately no second
config file and no override layer. Changing a **value** is hot
(`/cavebot _global reloadconfig`); adding or renaming a key needs a rebuild.

```lua
botPlayersOnline       = 500    -- how many bots load at startup (0 disables)
botPoolSize            = 997    -- bot characters in the database (reconciled at startup)
botMinLevel            = 8      -- level range of the pool
botMaxLevel            = 1300
botPopulationTimeOfDay = false  -- online count follows botPopulationHourlyPct (24 values)
botPlayersShowAsOnline = true   -- count bots in the online list
botDensityCapEnabled   = true   -- cap how many bots wake around a player
botRoamEnable          = true   -- ambient roam: bots wander near players
botAmbientCitiesOnly   = true   -- ambient bots stay inside city areas
botEventEnable         = true   -- bots take part in seasonal events
botEventJoinChancePct  = 25     -- chance a free bot joins a running event
botGuildsEnable        = true   -- bot guilds + alliances (bot_guilds.csv)
botGuildAssistEnable   = true   -- an attacked guild bot / real guild member calls the guild's bots
botGuildPlayersEnable  = true   -- player guilds may invite bots (/botguild invite <bot>)
botTelemetryEnabled    = false  -- leave off in production
```

#### What a bot decides to do: the percentage tables

The odds governing **what a bot does next** are three tables. **A and B must each
sum to 100**; if one doesn't, the server boots anyway, uses the numbers as
written, and stamps `TABLE A/B INVALID` on `/cavebot botcfg` until you fix it.

**TABLE A: which activity to start** (sampled every `botActivityRerollCooldownSec`, 30s):

```lua
botActivityDwell  = 12   -- stand around / micro-idle
botActivityPoi    = 36   -- walk to a point of interest  -> TABLE B
botActivityHunt   = 16   -- take a hunt script
botActivityParty  = 2    -- form or join a party hunt
botActivityTravel = 34   -- travel to another city
```

**TABLE B: which POI**, rolled over what the bot's current town actually has:

```lua
botPoiDepot = 15   botPoiDepotOutside = 9   botPoiTemple = 5
botPoiBoat  = 5    botPoiShop         = 5   botPoiNpc    = 13
botPoiWater = 14   botPoiHouse        = 20  botPoiAdvStone = 6
botPoiRewardShrine = 4   botPoiImbuingShrine = 4
```

**TABLE C: what to do inside a house** (`botPoiHouse` only opens the door):

```lua
botHouseIdle = 16   botHouseHireling = 20   botHouseDummy = 30
botHouseLocker = 19 botHouseShrine   = 15
```

`botActivityRerollCooldownSec` is the biggest single lever: it scales every
activity's absolute rate at once. Run **`/cavebot activity`** to see nominal vs
eligible vs *realised* shares, split by awake and hibernated.

Other weight-style keys worth knowing: `botRoam*` (ambient roam), `botMarket*`
(auction-house behaviour), `botGang*` (raid odds), `botEvent*` (seasonal events), `botVotes*` (simulated votes),
`botWalkPause*` / `botJitter*` (human motion), `botDensityCap*` (crowding), `botProx*`
(player-proximity weighting), and `botFidgetChancePct` (item drops).

Every key is documented inline in `config.lua.dist` and grouped in
[BOT_SYSTEM_DOCS.md §13](data/scripts/lib/BOT_SYSTEM_DOCS.md).

---

### Adding your own hunt routes

Record a route with a **cavebot** (OTClient Redemption's `.cfg` format), save the `.cfg`, then
**drag the file onto `tools/cfg_importer/convert_cfg.py`**: it classifies the
file, infers the name / level / town, writes the authored CSV, validates it, and
copies the cfg in so the import is reproducible from a clean clone.

```bash
python tools/cfg_importer/convert_cfg.py path/to/NewHunt.cfg   # import one cfg
python tools/cfg_importer/convert_cfg.py --dry-run             # validate, write nothing
python tools/cfg_importer/convert_cfg.py                       # re-run the manifest
```

No rebuild, no SQL: commit the CSV, pull on the server, `/cavebot reload` (Linux) or a restart
(Windows). Per-script settings (town, level window, vocation mask, keep-distance,
`min_monsters`, enabled) live in `tools/cfg_importer/cfg_manifest.csv`. The
importer refuses malformed input rather than shipping a tree that would stop
every bot from activating: see
[BOT_SYSTEM_DOCS.md §6c](data/scripts/lib/BOT_SYSTEM_DOCS.md) for the full
model and the five refusal checks.

---

## License & credits

GPL-3.0 (inherited from Crystal Server, which moved from GPL-2.0 to GPL-3.0) — see [LICENSE](LICENSE). Full attribution for
every bundled or derived asset is in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

### The community waypoint scripts

**This project would not exist without people publishing their hunt routes for
free.** A large share of the hunt scripts and the city-navigation routes here
began life as publicly shared cavebot waypoint scripts — shared in the OT
community, collected in public script repositories, and handed around by
players who had every reason to keep them private and chose not to. We parsed and
transformed them onto this server's navigation model; the routes, the local
knowledge, and the sheer patience of walking every corridor to record them are
theirs.

To everyone who published a `.cfg`, a waypoint list, or a write-up explaining
how a spawn should be walked — including **Gesior**'s Thais bot work that
seeded the earliest city routes — thank you. We are glad to pass the result back
to the community in the same spirit. If you recognise your work here and want
specific credit (or want it removed), please open an issue and we'll fix it.

### World Map page

- **The idea** comes from the AzerothCore / World-of-Warcraft emulator scene:
  [DustinsAzerothMap](https://github.com/DustinHendrickson/DustinsAzerothMap)
  (Dustin Hendrickson, 2024) and the
  [azerothcore/playermap](https://github.com/azerothcore/playermap) module it
  fixes (originally by Dmitry Koterov, later maintained by Helias). We took the
  approach — poll the position columns the core already persists and plot them
  over a static map — not any code; the implementation here is our own.
- **The Overview artwork** is the official Tibia world map image, © CipSoft GmbH.
  It is **not redistributed in this repository** — you supply it yourself when
  installing the page. Tibia and the Tibia map artwork are trademarks/property of
  CipSoft GmbH.
- **The per-floor map renders** are
  [tibia-map-data](https://github.com/tibiamaps/tibia-map-data) (MIT), whose
  published bounds also gave us an exact 1 px = 1 tile coordinate mapping. Thanks
  for making both the data and the projection public.
- Map rendering uses [Leaflet](https://leafletjs.com) (BSD-2-Clause).

### Expert PvP

- The Expert PvP rules and the first bot integration are by **TinRulera**
  ([TinRulera/crystalservertin](https://github.com/TinRulera/crystalservertin)), cherry-picked
  with his authorship. They build on Crystal Server pull request 813 by **jprzimba** and pull
  requests 1076, 1082 and 1094 by **Jattartajjar**.

### Seasonal events

- The event strategies and the `/event` command follow AzerothCore's
  [mod-playerbots](https://github.com/mod-playerbots/mod-playerbots) raid strategies and its
  `.event` command. We took the design, not code.

### Other bundled data

- **Market prices** derived in part from community-maintained data under CC BY-SA 3.0 —
  shared back under the same terms (attribution in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).
- **House NPCs and decoration items** credited to **Gunzodus** (community content).
- **Bot behaviour ideas** (condition cures, fighting back against monsters outside a hunt, a data-only
  reload and a reset command) were modelled on the bot system of the **Deletera** server. Thanks to its
  developers.

### Upstream

Built on the upstream [Crystal Server](https://github.com/zimbadev/crystalserver). Thanks to its
contributors and community, to
[CrystalOTC](https://github.com/zimbadev/CrystalOTC), and to the
[Canary](https://github.com/opentibiabr/canary) and
[OTClient Redemption](https://github.com/opentibiabr/otclient) projects, where the bot system
started and whose cavebot `.cfg` format is what makes recording new routes practical.
