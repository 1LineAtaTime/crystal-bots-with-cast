# Dad's MMO Lab — Tibia (Crystal Bots + Cast) Server: How-To Guide

A local Tibia server (Crystal Server engine) that comes alive with ~500 AI **bot
players** — they hunt, travel, chat, trade, and own houses — plus a built-in
**cast** spectator mode so you can watch any character, bots included. Runs
natively on Linux (the server: no Docker, no Proton).

> Powered by **crystal-bots-with-cast**, a fork of
> [zimbadev/crystalserver](https://github.com/zimbadev/crystalserver) (upstream up to
> commit `05f51a5a0`) with the bot-player + cast systems added.
>
> **Upgrading from the Canary version (installer 1.x)?** Version 2 installs Crystal and
> takes over the same ports and the same Steam entry: it stops the Canary server, keeps its
> folder (`~/tibia-canary-server`, delete it when you no longer need it), and points the old
> launcher path at the new one. Characters do not carry over: Crystal starts a new database.

## What This Installs

- The **Crystal Server** game server (prebuilt binary, or compiled from source), with
  its world map.
- A **private MariaDB** database (its own datadir + port `33066`) seeded with
  ~997 bot characters, hunt routes, market data, equipment, and houses.
- An admin **god** account and the bot account.
- Optionally, the **MyAAC website** (account creation + web), served by PHP.
- A **Gaming Mode launcher** you add to Steam as a non-Steam game.

## Requirements

| | |
|---|---|
| Device | Steam Deck / Arch Linux (`pacman`) |
| Disk | ~15 GB free |
| RAM | 4 GB+ (8 GB+ if you choose compile-from-source) |
| Time | a few minutes (prebuilt) / 30–60 min (compile) |
| Client | CrystalOTC (protocol 15.30), installed for you |

## Step 1 — Run the Installer

```bash
chmod +x install-tibia.sh
./install-tibia.sh
```

The wizard asks two questions: prebuilt vs compile-from-source, and whether to
install the website. Then it does everything.

## What Happens During Install

### Step 1: Summary & Confirm
Shows where it installs and your choices.

### Step 2: Dependencies
Installs MariaDB (+ PHP if you chose the website) via `pacman`.

### Step 3: The Server (you pick one of three)
1. **Prebuilt (default, fast):** downloads the compiled `crystalserver` binary,
   `libbot_engine.so`, and a runtime data tarball (datapack + world map) from the release.
2. **Official Crystal Server + patch (compile):** clones the official
   [zimbadev/crystalserver](https://github.com/zimbadev/crystalserver) at the exact fork
   commit (`05f51a5a0`), applies our `.patch`, and builds with vcpkg (~30–60 min).
   Maximum transparency — you see exactly what we changed on top of upstream.
3. **Our fork (compile):** clones this public fork directly and builds with vcpkg
   (~30–60 min).

All three produce the same server + bots; pick prebuilt for speed, option 2 for
auditability, option 3 for convenience. Compiling needs the vcpkg toolchain (see
upstream Crystal Server's `linux_installer.sh`).

### Step 4: Database
Initializes a private MariaDB datadir, imports the schema + all bot data, and points
the `worlds` row (Crystal reads the game address and ports from it) at `127.0.0.1:7172`.
Admin login afterwards: **`@god` / `god12345`** (change it).

### Step 5: Launcher
Generates `~/tibia-launcher.sh` (starts DB → website → server, stops them
cleanly when you close the window).

## Step 2 — Create Your Account

The seeded admin account is **`@god` / `god12345`** — log in with that to
administer, then change the password. To make normal player accounts, open the
website at `http://127.0.0.1` (if you installed it) and register.

## Step 3 — The Client (installed for you)

The installer sets up **[CrystalOTC](https://github.com/zimbadev/CrystalOTC)** (protocol
15.30) in `~/tibia-crystal-server/crystalotc/`. **CrystalOTC has no Linux release**
(upstream publishes a Windows build only), so you choose:

1. **Windows build through Wine/Proton (default):** downloads
   `CrystalOTC-windows.zip` from the CrystalOTC releases and runs it with Wine
   (`run-client.sh`). You can also add `CrystalOTC.exe` to Steam as a non-Steam game with
   Proton.
2. **Compile natively:** clones CrystalOTC and builds it for Linux (~30–60 min).
3. **Skip:** connect a client of your own. On Linux,
   [OTClient Redemption](https://github.com/opentibiabr/otclient) (native Linux builds) works
   too: point it at `127.0.0.1` with the same login settings shown below.

Then it downloads the game assets, which are not part of the client repository:
`data/things/1530/` (appearances + sprites) and `data/things/1530_mapview/` (the minimap
palette), from the archive linked in the CrystalOTC README. **Sound effects** need a
`sounds-<hash>.dat` next to `data/sounds/catalog-sound.json`; the installer warns when it is
missing (copy it from any 15.30 client). Everything else works without it.

It adds this block to the client's `init.lua` (before the `g_app.setName(` line), so the
client lists your local server:

```lua
Servers_init = {
    ["http://127.0.0.1/login.php"] = { port = 80, protocol = 1530, httpLogin = true, useAuthenticator = false }
}
Services = Services or {}
Services.status        = "http://127.0.0.1/login.php"
Services.websites      = "http://127.0.0.1/?subtopic=accountmanagement"
Services.createAccount = "http://127.0.0.1/clientcreateaccount.php"
```

Without the website it uses the direct login instead
(`["127.0.0.1"] = { port = 7171, protocol = 1530, httpLogin = false }`).

Log in as **`@god` / `god12345`** (admin). To **spectate**, log in with account name
**`@cast`** (any password) and pick a character — bots included; they wake when you
watch them.

## Step 4 — Add to Steam (Gaming Mode)

1. Desktop Mode → Steam → **Games → Add a Non-Steam Game**.
2. Browse to `/usr/bin/` → select **konsole** → Add.
3. Right-click it → **Properties** → rename to **Tibia Server**.
4. Launch Options:
   ```
   --hold -e bash ~/tibia-launcher.sh
   ```
5. **Do NOT enable Proton** — it runs natively.

## Daily Use — Gaming Mode

Launch **Tibia Server** from your library: it starts the database, the website, the
server, and then CrystalOTC. Close the client to stop everything.

## Useful Commands

In-game (god account):

```
/cavebot active        # list active bots
/cavebot population    # how many are online
/cavebot reload        # hot-reload the bot engine (no restart)
/event                 # list the seasonal events; /event start <event> runs one
```

Any player:

```
/party                 # summon nearby bots into a party
/cast on  |  /cast off # broadcast your own character
/house "<name>" owner  # claim a bot-owned house (also: sub-owner | release)
/cavebot claim         # reserve the hunt spawn you're standing in
```

## Files and Paths

| Path | What |
|---|---|
| `~/tibia-crystal-server/` | server binary, datapack + world map, private DB, website, client |
| `~/tibia-crystal-server/config.lua` | server configuration (incl. `botPlayersOnline`) |
| `~/tibia-crystal-server/mariadb-data/` | the private database |
| `~/tibia-launcher.sh` | the Steam launcher |
| `/tmp/tibia-launch.log` | server log (check this if something's wrong) |

## Bot Settings

How many bots load is set by **`botPlayersOnline`** in `config.lua` (default
`500`, range `0`–~997). All other bot tuning lives in `config.lua` under the
`bot*` keys and hot-reloads with `/cavebot reload`. Full reference:
`data/scripts/lib/BOT_SYSTEM_DOCS.md` in the server folder.

## Troubleshooting

### Server won't start / closes immediately
Check `/tmp/tibia-launch.log`. Most common: the prebuilt binary needs a matching
glibc (built on Ubuntu 22.04 / current Arch is fine) — if not, re-run and choose
compile-from-source. If the old Canary server still runs, it holds the ports: the
installer stops it, or run `pkill -f tibia-canary-server/canary`.

### "Database" errors
Make sure nothing else is using port `33066`. The launcher starts a private
MariaDB; it never touches a system database.

### Can't connect from the client
Confirm the client's `init.lua` has the "Dad's MMO Lab: local Crystal server" block,
that the launcher printed "server is up", and that `data/things/1530/` exists in the
client folder. The game port comes from the `worlds` table (`127.0.0.1:7172`).

### Bots don't appear
Give it a minute after boot, and make sure `botPlayersOnline` > 0 in `config.lua`.

## Links

- 📦 github.com/1LineAtaTime/crystal-bots-with-cast
- 📺 youtube.com/@DadsMmoLab
- 📦 github.com/DadsMmoLab/dads-mmo-lab
