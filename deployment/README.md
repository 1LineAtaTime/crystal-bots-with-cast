# `deployment/` — Server-side files that live OUTSIDE the canary build

Files in this directory are **mirrors of files that run on `lab-host.example` but are not
compiled into the canary binary or its `data/` scripts**. They live here for git
tracking only — the running copy is the one on the LXC server, edited in place by SSH.

## Sync model

- The repo copy is the **source of truth for change tracking**, not the executable.
- After any edit on the LXC, **pull the live file back into this folder** and commit:
  ```bash
  ssh -T root@lab-host.example "cat /var/www/html/login.php" > deployment/web/login.php
  git diff deployment/web/login.php
  git commit -m "sync(deployment): login.php — <reason>"
  ```
- Before editing, push the repo copy to the LXC:
  ```bash
  ssh -T root@lab-host.example "cat > /var/www/html/login.php" < deployment/web/login.php
  ```
- Verify with `md5sum` on both sides after any sync.

## Files

### `web/login.php`

MyAAC PHP login service used by the OTClient distribution (`httpLogin = true` in
`Servers_init`). Mounts at `http://lab-host.example/login.php`. Source MD5 (initial pull
2026-05-19): `3f3f6953e5012279b10725514b943450`.

Notable customization: lines 101-170 intercept `@cast` / `@livestream` account names
before authentication and return the cast viewer character list. The cast-list query
at line 122 is the focus of `implementation_plans/CAST_LIST_ALL_BOTS_PLAN.md` —
must include all bots (`account_id = BOT_ACCOUNT_ID`), not only currently-streaming
ones (`cast_broadcasters`).

Vocation names: MyAAC's `core.vocations` setting (row in `myaac_settings`, NOT
`config.php`) defaults to ids 0-8, so monks (9 Monk / 10 Exalted Monk) came out
"Unknown". `char_vocation_name()` falls back to the canary names, and the website
needs the setting itself extended (highscores, character pages):

    UPDATE myaac_settings SET value = CONCAT(value, ', Monk, Exalted Monk')
     WHERE name = 'core' AND `key` = 'vocations' AND value NOT LIKE '%Monk%';

then clear APCu (see the plugin note below; the settings are cached there too).

### `web/plugins/worldmap/` + `web/plugins/worldmap.json`

MyAAC plugin serving the **World Map** page at
`http://lab-host.example/index.php/worldmap` (Community menu, `tibiacom` template only).
Reads bot positions straight out of `players` + `players_online` — it adds NO
server-side telemetry. Full design: `implementation_plans/BOT_WORLDMAP_PLAN.md`.

Two REQUIRED deploy steps beyond the usual copy:

1. **`rm -rf /var/www/html/system/cache/*` after ANY plugin file change.** MyAAC
   1.2 freezes routes in a FastRoute `route.cache` (env != dev) AND caches
   `Plugins::getRoutes()` separately under `plugins_routes`. Clearing only one
   leaves a phantom 404. Recreate the subdirs afterwards
   (`persistent plugins signatures twig`, owned by `www-data`).
2. **Menu/settings changes also live in APCu**, which the CLI cannot reach
   (`apc.enable_cli = Off`), and `php aac cache:clear` therefore does not clear
   it. `systemctl restart php8.1-fpm` did not clear it either in practice — the
   reliable move is a one-shot PHP file in the webroot calling
   `apcu_clear_cache()`, fetched over HTTP, then deleted.

`static/map_big.jpg` (4.3 MB CipSoft artwork) is **server-only** and gitignored;
push it explicitly from `implementation_plans/map_big.jpg` when rebuilding the
server. Everything else under `worldmap/` is committed.

The plugin is self-contained and portable — `plugins/worldmap/README.md` carries
the fresh-install instructions, `config.php` holds every tunable (which account
to plot, poll interval, cache TTL, layer geometry), and `install.php` adds the
Community menu entry idempotently when installed through the MyAAC admin panel.
With `map_big.jpg` absent the page drops the Overview layer and opens on Floors,
so a fresh install works with only the committed files.

## What does NOT belong here

- Anything under `/home/tibia/canary/` on the LXC — that's the canary source/build,
  managed via the main repo + `cmake --build` per `CLAUDE.md`.
- MyAAC framework code itself (`/var/www/html/system/`, `/var/www/html/vendor/`).
  Only customized files we own go here; the rest stays vendor-managed.
- Secrets (DB credentials, API keys, signing keys). Those live in
  `.claude/secrets.local` (gitignored) or environment files on the LXC.
