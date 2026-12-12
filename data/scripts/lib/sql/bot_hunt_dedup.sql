-- ============================================================================
-- bot_hunt_dedup.sql  —  De-duplicate per-vocation hunt routes + enable all
-- ----------------------------------------------------------------------------
-- Target: live bot DB (canary @ db-host.example).  DATA-ONLY — safe to run against the
-- CURRENT engine with NO rebuild.  (Column drop is a SEPARATE, coupled step:
-- run bot_hunt_drop_spawn_group.sql ONLY together with the matching engine .so
-- that derives the reservation key from LOWER(name).)
--
-- NOT auto-applied. Review the dry-run SELECTs (bottom) first, then run the file.
-- All DML is inside ONE transaction; it auto-COMMITs at the end. To abort, run
-- ROLLBACK before the COMMIT line.
--
-- Categories:
--   CAT1  merge tibia_bot per-vocation variants  (vmask=BIT_OR, telemetry summed)  — 31 groups, -83 rows
--   CAT2  strip "(Voc)" from lone singletons      (vmask unchanged)                 — 10 rows
--   CAT3  elemental spheres → "(Ed)"→" - ED" etc  (KEEP BOTH — different routes)    — 2 rows
--   CAT4  cross-source same-spawn: keep best route, widen vmask                     — Medusa Tower, Vampire Crypt Edron
--   CAT5  strip leading "[VOC]" bracket from wind_bot names (vmask unchanged)       — 46 rows (collisions auto-skipped)
--   FINAL enable everything; verify
--
-- Pre-verified facts (see HUNT_SCRIPT_DEDUP_PLAN.md):
--   * waypoints + keep_distance_* identical across each merged group;
--   * every survivor already holds the full monster set (no target union needed);
--   * LOWER(name) == old spawn_group for every suffixless row;
--   * no stripped name collides with an existing row (except CAT5 id 1220, auto-skipped).
-- ============================================================================

START TRANSACTION;

-- ---------------------------------------------------------------------------
-- CAT1 — merge tibia_bot per-vocation variants (exclude elemental spheres)
-- ---------------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS _surv;
CREATE TEMPORARY TABLE _surv AS
WITH ranked AS (
  SELECT id, spawn_group,
    ROW_NUMBER() OVER (PARTITION BY spawn_group ORDER BY successful_hunts DESC, id DESC) AS rn,
    BIT_OR(vocation_mask) OVER (PARTITION BY spawn_group) AS or_mask,
    SUM(successful_hunts) OVER (PARTITION BY spawn_group) AS sum_h,
    SUM(total_kills)      OVER (PARTITION BY spawn_group) AS sum_k,
    COUNT(*)              OVER (PARTITION BY spawn_group) AS n
  FROM bot_hunt_scripts
  WHERE source = 'tibia_bot' AND name LIKE '%(%' AND spawn_group <> 'elemental spheres'
)
SELECT spawn_group, id AS survivor_id, or_mask, sum_h, sum_k
FROM ranked WHERE rn = 1 AND n > 1;

-- M4 overflow guard: vocation_mask is TINYINT UNSIGNED (≤255). Current masks OR to ≤15.
-- If this SELECT ever returns a row, STOP — the UPDATE below would silently truncate.
SELECT spawn_group, or_mask AS overflow_mask FROM _surv WHERE or_mask > 255;

-- 1a. promote survivors: strip suffix, OR the vocation mask, sum telemetry, enable
UPDATE bot_hunt_scripts s JOIN _surv v ON v.survivor_id = s.id
SET s.name            = TRIM(REGEXP_REPLACE(s.name, '[[:space:]]*\\((Ed|Ek|Ms|Rp|All|Mage)\\)[[:space:]]*$', '')),
    s.vocation_mask   = v.or_mask,
    s.successful_hunts = v.sum_h,
    s.total_kills     = v.sum_k,
    s.enabled         = 1;

-- 1b. delete the non-survivor variants (FK ON DELETE CASCADE clears waypoints/targets/fields/exclusion_zones)
DELETE s FROM bot_hunt_scripts s
JOIN _surv v ON v.spawn_group = s.spawn_group
WHERE s.source = 'tibia_bot' AND s.name LIKE '%(%' AND s.id <> v.survivor_id;

-- ---------------------------------------------------------------------------
-- CAT2 — lone "(Voc)" singletons: strip suffix only, keep narrow vmask, enable
-- (after CAT1 the only tibia_bot paren rows left are the 10 singletons + 2 elemental spheres)
-- ---------------------------------------------------------------------------
UPDATE bot_hunt_scripts
SET name    = TRIM(REGEXP_REPLACE(name, '[[:space:]]*\\((Ed|Ek|Ms|Rp|All|Mage)\\)[[:space:]]*$', '')),
    enabled = 1
WHERE source = 'tibia_bot' AND name LIKE '%(%' AND spawn_group <> 'elemental spheres';

-- ---------------------------------------------------------------------------
-- CAT3 — elemental spheres: genuinely different routes, KEEP BOTH, rename to " - VOC"
-- (distinct names → distinct reservation keys → an RP and an EK bot can hunt each concurrently)
-- ---------------------------------------------------------------------------
UPDATE bot_hunt_scripts SET name = 'Elemental Spheres - ED', enabled = 1 WHERE id = 315; -- was "Elemental Spheres (Ed)" vmask 2
UPDATE bot_hunt_scripts SET name = 'Elemental Spheres - EK', enabled = 1 WHERE id = 316; -- was "Elemental Spheres (Ek)" vmask 8

-- ---------------------------------------------------------------------------
-- CAT4 — cross-source duplicates at one physical spawn: keep ONE best route, widen vmask
-- Rule: prefer the more complete / more proven route; widen vmask to cover both vocations.
-- ---------------------------------------------------------------------------
-- Medusa Tower: keep id 353 (tibia, 131 wps — far more complete route; hunts 29 vs 32 ≈ tie),
--               widen vmask 8|4=12, sum telemetry (29+32 / 6247+8005), delete cloud id 1619 (59 wps).
UPDATE bot_hunt_scripts SET vocation_mask = 12, successful_hunts = 61, total_kills = 14252, enabled = 1 WHERE id = 353;
DELETE FROM bot_hunt_scripts WHERE id = 1619;

-- Vampire Crypt Edron: keep id 70 (41 proven hunts vs 1; 106 wps), widen vmask 8|3=11,
--               sum telemetry (41+1 / 1677+386), delete id 72 (114 wps but only 1 hunt).
UPDATE bot_hunt_scripts SET vocation_mask = 11, successful_hunts = 42, total_kills = 2063, enabled = 1 WHERE id = 70;
DELETE FROM bot_hunt_scripts WHERE id = 72;

-- ---------------------------------------------------------------------------
-- CAT5 — strip leading "[VOC]" bracket from wind_bot names (vmask unchanged)
-- Uniform rule: drop everything up to & incl. the FIRST ']' + leading separators.
-- (keeps secondary location brackets, e.g. "[ANY] [Darashia] ..." → "[Darashia] ...")
-- ---------------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS _brk;
CREATE TEMPORARY TABLE _brk AS
SELECT id, TRIM(REGEXP_REPLACE(SUBSTRING(name, LOCATE(']', name) + 1), '^[[:space:]-]+', '')) AS new_name
FROM bot_hunt_scripts WHERE name LIKE '[%';

-- collision guard: drop any rename that would clash with a different existing row
-- (auto-skips id 1220 "[EK] Mutated Humans" → clashes with id 45 "Mutated Humans" — see plan §4.5)
DELETE b FROM _brk b JOIN bot_hunt_scripts x ON LOWER(x.name) = LOWER(b.new_name) AND x.id <> b.id;
-- intra-batch collision guard: if two bracket rows strip to the same name, keep lowest id.
-- (join against a distinct COPY — MySQL can't reference the same temp table twice in one query.)
DROP TEMPORARY TABLE IF EXISTS _brk2;
CREATE TEMPORARY TABLE _brk2 AS SELECT * FROM _brk;
DELETE b FROM _brk b JOIN _brk2 b2 ON LOWER(b2.new_name) = LOWER(b.new_name) AND b2.id < b.id;
DROP TEMPORARY TABLE IF EXISTS _brk2;

UPDATE bot_hunt_scripts s JOIN _brk b ON b.id = s.id SET s.name = b.new_name, s.enabled = 1;

-- ---------------------------------------------------------------------------
-- FINAL — enable every remaining route (per user: all routes enabled)
-- (also flips the 2 non-paren disabled cloud rows: Goblin Distance Train, Sea Serpent South -1)
-- ---------------------------------------------------------------------------
UPDATE bot_hunt_scripts SET enabled = 1 WHERE enabled <> 1;

-- ===========================================================================
-- VERIFICATION (inspect output; all should match expectations before you rely on it)
-- ===========================================================================
SELECT 'total_rows (expect ~257)' AS check_name, COUNT(*) AS val FROM bot_hunt_scripts
UNION ALL SELECT 'enabled_rows (expect == total)', COUNT(*) FROM bot_hunt_scripts WHERE enabled = 1
UNION ALL SELECT 'disabled_rows (expect 0)', COUNT(*) FROM bot_hunt_scripts WHERE enabled <> 1
UNION ALL SELECT 'tibia paren leftovers (expect 0)', COUNT(*) FROM bot_hunt_scripts WHERE source='tibia_bot' AND name LIKE '%(%'
-- bracket leftovers: expect 4 = id 1220 (collision-skipped, see §4.5) + 3 location-bracket keepers
-- (1281 "[Darashia]…", 1282 "[Yalahar]…", 1283 "[LibertyBay]…" — only the leading VOC bracket is stripped)
UNION ALL SELECT 'bracket leftovers (expect 4: 1220 + 3 location brackets)', COUNT(*) FROM bot_hunt_scripts WHERE name LIKE '[%';

-- duplicate reservation keys after rename (LOWER(name)) — expect ONLY rows you accept as same-spawn
SELECT LOWER(name) AS reservation_key, COUNT(*) AS n, GROUP_CONCAT(id) AS ids
FROM bot_hunt_scripts GROUP BY LOWER(name) HAVING COUNT(*) > 1 ORDER BY n DESC;

COMMIT;

-- ===========================================================================
-- DRY-RUN PREVIEW (run these BEFORE the transaction if you want to inspect first;
-- they are read-only and independent of the DML above):
-- ---------------------------------------------------------------------------
-- -- CAT1 survivors + what gets deleted:
-- WITH ranked AS (SELECT id, name, spawn_group, vocation_mask, successful_hunts,
--   ROW_NUMBER() OVER (PARTITION BY spawn_group ORDER BY successful_hunts DESC, id DESC) rn,
--   COUNT(*) OVER (PARTITION BY spawn_group) n
--   FROM bot_hunt_scripts WHERE source='tibia_bot' AND name LIKE '%(%' AND spawn_group<>'elemental spheres')
-- SELECT spawn_group, MAX(IF(rn=1,id,NULL)) survivor, GROUP_CONCAT(IF(rn>1,id,NULL)) deleted
-- FROM ranked WHERE n>1 GROUP BY spawn_group;
-- ===========================================================================
