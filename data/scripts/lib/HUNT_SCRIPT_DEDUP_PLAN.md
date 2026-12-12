# Hunt Script De-Duplication & `enabled` Cleanup — Implementation Plan

**Branch:** `feat/bot-liveness-pack` · **Status:** rev3 — user decisions applied; artifacts authored (SQL + code), committed, **NOT deployed**.
**Scope:** `bot_hunt_scripts` MySQL table on `db-host.example` + engine/Lua loader. **No deploy / no live-DB run** this round.

> **Rev3 changelog (user decisions D1–D4 + spawn_group drop):**
> - **spawn_group column DROPPED** (not kept). After de-dup there is one row per spawn, so `LOWER(name)` IS the reservation key. Engine + Lua now derive it from the name; [`sql/bot_hunt_drop_spawn_group.sql`](sql/bot_hunt_drop_spawn_group.sql) drops the column — **coupled with the engine deploy** (old .so SELECTs the column, would crash hunt-load if dropped first).
> - **D1:** enable ALL routes at once (no staging).
> - **D2:** `elemental spheres` = different routes → keep BOTH, rename `(Ed)`→` - ED`, `(Ek)`→` - EK`. `medusa tower` + `vampire crypt edron` = keep ONE best route each (widen vmask to cover both vocations), delete the other.
> - **D3:** wind_bot `[VOC]` brackets renamed (bracket stripped), vmask unchanged.
> - **D4:** DB-only — importer (Phase B) deferred. ⚠️ Consequence: the importer still references `spawn_group` and would recreate duplicates; it MUST be updated before its next run.
> - Artifacts: [`sql/bot_hunt_dedup.sql`](sql/bot_hunt_dedup.sql), [`sql/bot_hunt_drop_spawn_group.sql`](sql/bot_hunt_drop_spawn_group.sql), engine `loadHuntData` + `bot_hunting_data.lua` edits.

> **Rev2 changelog (Sonnet review round 1):** M1 telemetry preservation (paren variants hold 312 hunts / 73,116 kills — accumulate, don't drop); M2 explicit in-memory collapse for importer; M3 lower/trim target dedup; M4 vmask overflow guard; M5 de-suffix fires on hand-curated survivors too; N1 back up exclusion_zones; N2 separate edge-case transactions; N3 post-migration verification SELECT; N4 wind_bot bracket spawn_group gap documented; N5 don't OR cross-source masks; N6 in-SQL name-collision abort guard.

---

## 1. Problem statement (from user)

1. Hunt routes are duplicated per vocation — e.g. `Darashia Dragon Lords (Ed)`, `(Ek)`, `(Ms)`, `(Rp)`.
   There should be **one route per physical spawn**, with the `(EK)`/`(ED)`/`(RP)`/`(MS)` suffix removed from `name`.
2. `spawn_group` "looks the same as `name`" — is it redundant?
3. The `enabled` column: if it's actually used for hunt assignment, make sure every route is enabled;
   if it's NOT used, delete the column.

---

## 2. Research findings (evidence-backed)

### 2.1 Who reads the table at runtime
Two consumers, **both filter `WHERE enabled = 1`**:

| Consumer | File | Columns it actually uses |
|---|---|---|
| **C++ engine (authoritative AI)** | [bot_engine.cpp:14869](../../../src/creatures/players/bot/bot_engine.cpp#L14869) `loadHuntData()` | `id, name, town_id, min_level, max_level, vocation_mask, keep_distance_ek/ms/ed/rp, enabled, spawn_group, is_quest, script_category` + waypoints + **targets: `monster_name` ONLY** |
| Lua loader (legacy/parallel) | [bot_hunting_data.lua:74](../../../data/scripts/lib/bot_hunting_data.lua#L74) `_loadScripts` | `name, source, town_name, town_id, min_level, max_level, vocation_mask, script_type, spawn_group` |

The live tick is C++ (`g_botEngine().tick()`, [game.cpp:598](../../../src/game/game.cpp#L598)). Combat melee-vs-distance is driven by **`keep_distance_*` per bot vocation** ([`getEffectiveKeepDistance`](../../../src/creatures/players/bot/bot_engine.cpp#L2917)), **not** by `bot_hunt_targets.behavior`.

### 2.2 The `enabled` column IS used → cannot be deleted
Both loaders gate on `enabled = 1`. Deleting the column would break both queries. **Resolution of user point #3: keep the column, enable the survivors.**

- Current: **340 rows total — 216 enabled, 124 disabled.**
- Of the 124 disabled: **122 are paren-suffixed variants**, 2 are non-paren cloud_bot (`Goblin Distance Train`, `Sea Serpent South -1`).
- All 124 disabled rows have **valid `town_id`, patrol waypoints, and travel waypoints** — they are not disabled for missing nav data.
- `enabled` originates from the importer (main.py:128 `enabled = info.town_id is not None`) and has since served as a **hand-curated "verified-working" flag** (only 3 paren groups — `thais paw collector`, `venore amazon camp`, `venore elves` — were left enabled). ⚠️ See risk in §5.

### 2.3 The vocation variants are byte-identical except `vocation_mask`
For every multi-variant tibia_bot group (verified with `group_concat_max_len` raised to avoid truncation artifacts):

- **Waypoints:** identical across variants — `distinct_wp_layouts = 1` for **all groups except `elemental spheres`** (which has 2 genuinely different routes; see §4 edge cases).
- **`keep_distance_*`:** identical across all variants in every group (e.g. dragon lords = ek 0 / ms 3 / ed 3 / rp 3 in all four rows). EK row carries `keep_distance_ek=0` (melee) and the same row carries ed/ms/rp=3 (distance) — so **a single merged row already produces correct per-vocation behavior** via `getEffectiveKeepDistance`.
- **Targets (`monster_name`):** effectively identical. The few groups that hashed as "2 monster sets" differ only by an accidental duplicate target row (e.g. `Liberty Bay Bonelords (Ek)` lists `Crypt Shambler` twice). Merge logic will UNION distinct names so nothing is lost.
- **`behavior` (melee/distance) differs (EK=melee vs others=distance) but is DEAD** — the C++ target loader ([line 14937](../../../src/creatures/players/bot/bot_engine.cpp#L14937)) reads only `monster_name`; no Lua reads `target.behavior` either. Discarding it is safe.

**Conclusion:** collapsing N vocation variants → 1 row with `vocation_mask = OR(all variants)` is behavior-preserving (actually an improvement: one reservation, all vocations served, correct keep-distance).

### 2.4 `spawn_group` is NOT redundant — it's the reservation key
`spawn_group` = `name` with the voc suffix stripped + lowercased (compute_spawn_group). The C++ engine and Lua use it as the **1-bot-per-physical-spawn reservation key** ([bot_hunting_data.lua:467](../../../data/scripts/lib/bot_hunting_data.lua#L467), C++ `spawnGroup`). Because the 4 variants already share one `spawn_group`, **only one bot ever hunts a given spawn today** regardless of the duplicate rows — so the duplicates cause DB clutter and ugly names, not double-hunting.

After de-dup, for merged rows `LOWER(name) == spawn_group`, but the column is still required (it's the normalized key the code reads, and a few distinct-named scripts legitimately share a group). **Resolution of user point #2: keep `spawn_group`, document its purpose; do not drop it.**

### 2.5 No name collisions
Stripping the suffix from any paren row produces a name that does **not** already exist as another row (verified). E.g. `Darashia Minotaurs` exists with no paren variants, so no clash.

---

## 3. Counts (what the change touches)

| Bucket | Rows | Action |
|---|---|---|
| Multi-variant tibia_bot paren groups | **32 groups / 125 rows** | merge → keep 1/group, delete the rest |
| → auto-mergeable (identical routes) | 31 groups | merge to `vmask=OR`, strip suffix, enable |
| → **`elemental spheres`** (2 real routes) | 1 group / 2 rows | **manual review** (§4) |
| Rows deleted by the 32-group merge | **83 rows** | `DELETE` (cascades waypoints/targets/fields) |
| Single-variant paren rows (lone `(Ek)`) | **10 rows** | strip suffix, keep narrow `vmask`, enable |
| Mixed/cloud same-`spawn_group` | `medusa tower`, `vampire crypt edron` | **manual review** (§4) |
| wind_bot `[VOC]`/`[EK]` bracket scripts | **37 rows** | **separate follow-up** (§4) |

Net: `bot_hunt_scripts` drops from 340 → ~257 rows; surviving paren routes get clean names and (per user) `enabled=1`.

---

## 4. Edge cases that must NOT be blindly merged

1. **`elemental spheres`** — `(Ed)` vmask 2 and `(Ek)` vmask 8 have **different waypoint layouts AND different monster lists**. These are two genuinely different routes that happen to share a spawn_group. Options: (a) keep both rows (strip suffix → two `Elemental Spheres` rows, distinct vmask/route — assignment picks by voc, reservation still 1-bot); (b) pick the better single route. **Recommend (a)**; flag for user.
2. **`medusa tower`** — `tibia_bot` vmask 8 (131 wps) vs `cloud_bot` vmask 4 (59 wps): different sources, different routes. Both currently enabled. Do not merge; optionally pick the preferred one. Flag for user.
3. **`vampire crypt edron`** — two `cloud_bot` rows, vmask 8 (106 wps) vs vmask 3 (114 wps): routes differ slightly. Could merge to vmask 11 but would discard one route. Flag for user.
4. **wind_bot `[VOC]` bracket scripts (37)** — e.g. `[EK] Carlin Coryms`, `[RP] Fibula Dragons`. These are **single-vocation unique spawns** (no cross-voc sibling). Their `spawn_group` still contains the bracket (the suffix regex only strips trailing `(Voc)`, not leading `[Voc]`). Treatment: **cosmetic rename + spawn_group normalization only; DO NOT widen `vocation_mask`** (an EK melee route must not be handed to a druid). Note data bug: `[RP] Liberty Bay Rotworms` has vmask 8. **Recommend deferring to a separate pass**; flag for user.
5. **Cross-source logical duplicates with DIFFERENT spawn_group** (e.g. `Edron Vampire Crypt 3,4` (tibia) vs `Vampire Crypt Edron` (cloud) vs `[EK] Edron - Vampire Crypt` (wind); `Darashia Minotaurs` vs `Minotaur Cults` vs `Minotaur Darashia`). These let multiple bots hunt one physical area because their spawn_group strings differ. **Out of scope** for this task (semantic dedup, needs map judgement) — documented here for awareness only.

---

## 5. Risk: enabling all survivors

`enabled` has functioned as a curated "verified-working" set. Enabling the ~83 currently-disabled survivors activates routes that were never field-verified — many imported scripts are underground with floor-change/pathing quirks. Worst case is **suboptimal hunting (bots stuck at stairs / teleport-home loops), not crashes** — the engine has teleport-to-start (>30 tiles) and teleport-home (>50 tiles) safeguards. The user explicitly asked for "all enabled," so the plan honors it, but this tradeoff needs a conscious sign-off. **Mitigation option:** enable in two waves (surface-z routes first, underground second) and watch `bot_nav_events` / journal for stuck signatures before the second wave.

---

## 6. Implementation steps

### Phase A — Backup & migration SQL (committed, not yet run)
1. Take a full dump of the affected tables first (incl. `bot_hunt_exclusion_zones` — it also has `ON DELETE CASCADE`, even though 0 rows reference paren scripts today):
   `mysqldump … bot_hunt_scripts bot_hunt_waypoints bot_hunt_targets bot_hunt_fields bot_hunt_exclusion_zones > backups/bot_hunt_scripts_predepup_<date>.sql`
2. Author an idempotent, transactional migration (`dedup_hunt_scripts.sql` in the importer):
   - **Survivor selection (per group):** prefer the **already-`enabled`** row; among ties prefer **highest `successful_hunts`**; final tiebreak lowest `id`. *(Telemetry matters: the paren variants currently hold **312 successful_hunts / 73,116 total_kills** combined — one variant alone is 85 hunts / 30,396 kills. Lowest-id selection would silently discard battle-tested history.)*
   - **Accumulate telemetry before delete (M1):** `UPDATE survivor SET successful_hunts = <SUM of group>, total_kills = <SUM of group>` so no run history is lost when non-survivors are deleted.
   - **`UPDATE survivor SET vocation_mask = <BIT_OR of group>, name = <stripped>, enabled = 1;`** — this UPDATE fires on **every** survivor, including the 3 hand-curated-enabled groups (`thais paw collector`, `venore amazon camp`, `venore elves`), so their names still get de-suffixed (M5).
   - **vocation_mask overflow guard (M4):** the column is `TINYINT UNSIGNED` (≤255). Current masks OR to ≤15, but the SQL must assert `BIT_OR(vocation_mask) <= 255` and abort otherwise.
   - **Target UNION (M3):** when a deleted variant has a `monster_name` not on the survivor, insert it — but dedup by **`LOWER(TRIM(monster_name))`** (the engine lower+trims on load, [line 14951](../../../src/creatures/players/bot/bot_engine.cpp#L14951)); there is no UNIQUE on `(script_id, monster_name)`, and accidental dups already exist (e.g. `Crypt Shambler` twice on the Bonelords Ek variant). Prefer simply keeping the survivor's target set + inserting only the genuinely-missing names.
   - `DELETE FROM bot_hunt_scripts WHERE id IN (<non-survivors>)` (FK `ON DELETE CASCADE` clears waypoints/targets/fields/exclusion_zones).
   - For the 10 singletons: `UPDATE … SET name = <stripped>, enabled = 1;` (vmask unchanged — they are knight-only routes with no sibling).
   - **Name-collision abort guard (N6):** before any UPDATE, `SELECT` that no stripped target name already exists on a non-survivor row; abort the transaction if so (protects against partial re-runs).
   - Wrap the 31 auto-merge groups + 10 singletons in **one** `START TRANSACTION … COMMIT`. Include a dry-run `SELECT` preamble printing the exact survivor/delete/rename set, and a **post-COMMIT verification SELECT** with hard-coded expected numbers (rows 340→~257; enabled +~83; `GROUP BY spawn_group HAVING COUNT(*)>1` returns only the held edge cases; the 3 hand-curated groups still `enabled=1`).
3. **Hold** the edge-case groups (§4 items 1–4) out of the auto-migration; place each in its **own separate, commented-out** transaction block in the same file (so they cannot be accidentally run with the main block) pending user choice.

### Phase B — Importer fix (prevent regression on next re-import)
4. In main.py, collapse per-`spawn_group` at insert time instead of one row per vocation XBST file. Required behavior (M2 — must be explicit, not "choose a representative"):
   - Group parsed `hunt_data_list` by `compute_spawn_group(name)` **before** insert.
   - For each group, build ONE merged script: `vocation_mask |=` across members, UNION distinct lower/trimmed targets, keep one waypoint set, `enabled = OR(members)`.
   - Pick **one representative `source_file`** as the `UNIQUE(source, source_file)` key (e.g. the EK file, or lowest path). The other voc files are **explicitly dropped after accumulation — never inserted as their own rows.** This is the key fix: the current `ON DUPLICATE KEY UPDATE` keys on the per-voc file, so a naive re-run re-creates duplicates or silently skips. Collapsing in-memory first sidesteps it.
   - ⚠️ Caveat (N5): `import_cloud_bot` force-sets `vocation_mask=15` when a script lacks README metadata. OR-ing that with a correct narrow tibia mask yields 15 (all vocs) — pre-existing data-quality risk the collapse can amplify. Out of scope to fix here, but the collapse should **not** OR across *different sources* for the same spawn_group (keep cross-source rows separate — they're different routes anyway, see §4.2–4.3); only collapse within `source='tibia_bot'`.
   - Note: `successful_hunts`/`total_kills` are live-only columns (not in `db.py` schema) — importer leaves them at default 0; the live migration (Phase A) is what preserves existing telemetry.
5. Update [BOT_SYSTEM_DOCS.md] / `.claude/CLAUDE.md` hunt-system notes: spawn_group purpose, `behavior` column is dead, one-row-per-spawn invariant, and the known wind_bot `[VOC]` bracket spawn_group gap (N4 — those rows keep the bracket in spawn_group, isolating them from future merges).

### Phase C — Apply & verify (DEFERRED — explicitly NOT this round)
6. Run the migration against `db-host.example`, then `/cavebot reload` (re-runs `loadHuntData`) — no rebuild needed (data-only).
7. Acceptance: enabled count rises by ~83; `SELECT spawn_group, COUNT(*) … HAVING COUNT(*)>1` returns only the held edge cases; spot-check a merged route in debug mode (`/cavebot reload debug,1`) for one knight + one druid bot to confirm correct keep-distance.

### Open question for `behavior` / dead columns
- `bot_hunt_targets.behavior`, `priority`, `min_hp_percent`, `max_hp_percent`, `count`, `proximity_radius` are unused by the C++ engine. **Not** dropping them in this task (out of scope), but noted as future cleanup.
- The `keep_distance_*` columns ARE used — keep.

---

## 7. Deliverable for this round
Research + this plan only. **No DB mutation, no code edit to engine, no deploy.** Commit this doc to `feat/bot-liveness-pack` and push. Await user approval before Phase A SQL authoring is executed.

---

## 8. Decisions needed from user
- **D1 (enabled):** Enable ALL survivors now, or stage surface-first / underground-second (§5)?
- **D2 (elemental spheres / medusa tower / vampire crypt edron):** keep both routes, or pick one each? (§4.1–4.3)
- **D3 (wind_bot `[VOC]` bracket rename):** include cosmetic rename + spawn_group normalization in this task, or defer? (§4.4)
- **D4 (importer fix):** include Phase B now (recommended) or DB-only for now?
