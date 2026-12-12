#!/usr/bin/env python3
"""Export the authored bot-data tables from MySQL to data/bot/authored/*.csv.

Deterministic and re-runnable: running it twice against an unchanged DB must
produce a byte-identical tree. That property is itself a test (Step 3).

Row ORDER is load-bearing and mirrors what the SQL loaders in bot_data.cpp see
today, because line order in the CSV replaces the `seq` column and, for POIs and
travel positions, reproduces vector insertion order:

  hunt waypoints   ORDER BY phase, seq   (phase is an ENUM: MySQL orders it by
                                          declaration = travel_to, hunt_patrol,
                                          travel_from, which is also the
                                          canonical block order the loader wants)
  city routes      ORDER BY id           (ascending id = the Step-1a determinism
                                          fix's iteration order, so the
                                          first-wins POI winner is preserved)
  city POIs        ORDER BY town_id, id  (matches the loader's ORDER BY)
  travel positions ORDER BY source_name  (the join's natural PK order)

Usage:
    python tools/bot_csv/export_from_mysql.py [--host H --user U --password P --db canary]
Credentials default to the environment (DB_HOST/DB_USER/DB_PASS).
"""

import argparse
import io
import os
import sys

import mysql.connector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from csv_common import AUTHORED_DIR, announce_authored_dir, write_csv  # noqa: E402

FORMAT_VERSION = 1


def q(cur, sql):
    cur.execute(sql)
    return cur.fetchall()


def s(v):
    """DB value -> CSV text. NULL and empty are both the empty field."""
    return "" if v is None else str(v)


def export(cx):
    cur = cx.cursor()
    counts = {}

    # ---------------------------------------------------------------- meta
    auto_inc = q(cur, """
        SELECT AUTO_INCREMENT FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'bot_hunt_scripts'
    """)[0][0]
    max_id = q(cur, "SELECT COALESCE(MAX(id), 0) FROM bot_hunt_scripts")[0][0]
    next_id = max(int(auto_inc or 0), int(max_id) + 1)
    write_csv(os.path.join(AUTHORED_DIR, "meta.csv"), ["key", "value"], [
        ["format_version", FORMAT_VERSION],
        ["next_script_id", next_id],
    ])
    counts["meta"] = 2

    # ---------------------------------------------------------------- hunt_scripts
    # ALL scripts, enabled or not: the loader filters on the `enabled` column
    # AFTER parsing, so a disabled script with a corrupt waypoint file still
    # fails loudly instead of hiding until someone enables it.
    scripts = q(cur, """
        SELECT id, name, town_id, min_level, max_level, vocation_mask,
               keep_distance_ek, keep_distance_ms, keep_distance_ed, keep_distance_rp,
               enabled, is_quest, script_category, source, source_file, town_name, script_type
        FROM bot_hunt_scripts ORDER BY id
    """)
    # BOT_LURE_KITE guard. This exporter rebuilds hunt_scripts.csv from MySQL with a
    # hard-coded header, so any column that exists ONLY in the CSV (min_monsters is the
    # first one) would be silently deleted by a routine re-export — with no error, and
    # no way to notice until bots quietly stopped luring. Refuse instead.
    _guard_csv_only_columns(
        os.path.join(AUTHORED_DIR, "hunt_scripts.csv"),
        ["id", "name", "town_id", "min_level", "max_level", "vocation_mask",
         "keep_distance_ek", "keep_distance_ms", "keep_distance_ed", "keep_distance_rp",
         "enabled", "is_quest", "script_category", "source", "source_file",
         "town_name", "script_type"])
    counts["hunt_scripts"] = write_csv(
        os.path.join(AUTHORED_DIR, "hunt_scripts.csv"),
        ["id", "name", "town_id", "min_level", "max_level", "vocation_mask",
         "keep_distance_ek", "keep_distance_ms", "keep_distance_ed", "keep_distance_rp",
         "enabled", "is_quest", "script_category", "source", "source_file",
         "town_name", "script_type"],
        [[s(c) for c in row] for row in scripts])

    # ---------------------------------------------------------------- hunt_waypoints/<id>.csv
    wp_dir = os.path.join(AUTHORED_DIR, "hunt_waypoints")
    os.makedirs(wp_dir, exist_ok=True)
    keep = set()
    total_wps = 0
    for row in scripts:
        sid = row[0]
        wps = q(cur, f"""
            SELECT phase, waypoint_type, pos_x, pos_y, pos_z, label, extra_data
            FROM bot_hunt_waypoints WHERE script_id = {int(sid)}
            ORDER BY phase, seq
        """)
        # Banner + blank line before each phase block: pure readability, both
        # ignored by the reader. One waypoint per line, phase named on each line.
        banners = []
        seen_phase = None
        for i, w in enumerate(wps):
            if w[0] != seen_phase:
                seen_phase = w[0]
                n = sum(1 for x in wps if x[0] == seen_phase)
                banners.append((i, f"--- {seen_phase} ({n} waypoint{'s' if n != 1 else ''}) ---"))
        path = os.path.join(wp_dir, f"{int(sid)}.csv")
        write_csv(path, ["phase", "waypoint_type", "pos_x", "pos_y", "pos_z", "label", "extra_data"],
                  [[s(c) for c in w] for w in wps], banners=banners)
        keep.add(f"{int(sid)}.csv")
        total_wps += len(wps)
    # Remove stale per-script files so a deleted script cannot leave an orphan
    # (the loader treats orphan waypoint files as a hard error).
    for fn in os.listdir(wp_dir):
        if fn.endswith(".csv") and fn not in keep:
            os.remove(os.path.join(wp_dir, fn))
    counts["hunt_waypoints"] = total_wps

    # ---------------------------------------------------------------- hunt_targets
    targets = q(cur, "SELECT script_id, monster_name FROM bot_hunt_targets ORDER BY script_id, id")
    counts["hunt_targets"] = write_csv(
        os.path.join(AUTHORED_DIR, "hunt_targets.csv"),
        ["script_id", "monster_name"], [[s(c) for c in t] for t in targets])

    # ---------------------------------------------------------------- city_routes
    routes = q(cur, """
        SELECT id, town_id, source_name, enabled FROM bot_city_routes ORDER BY id
    """)
    counts["city_routes"] = write_csv(
        os.path.join(AUTHORED_DIR, "city_routes.csv"),
        ["town_id", "source_name", "enabled"],
        [[s(r[1]), s(r[2]), s(r[3])] for r in routes])

    # ------------------------------------------- city_route_waypoints/town_<id>.csv
    rwp_dir = os.path.join(AUTHORED_DIR, "city_route_waypoints")
    os.makedirs(rwp_dir, exist_ok=True)
    by_town = {}
    for rid, town_id, source_name, enabled in routes:
        by_town.setdefault(int(town_id), []).append((int(rid), source_name))
    keep = set()
    total_rwps = 0
    for town_id in sorted(by_town):
        rows, banners = [], []
        for rid, source_name in by_town[town_id]:
            wps = q(cur, f"""
                SELECT waypoint_type, pos_x, pos_y, pos_z, action_label
                FROM bot_city_route_waypoints WHERE route_id = {rid} ORDER BY seq
            """)
            if not wps:
                continue  # route row with no waypoints: today's INNER JOIN hides it too
            banners.append((len(rows), f"--- {source_name} ({len(wps)} waypoints) ---"))
            for w in wps:
                rows.append([source_name, s(w[0]), s(w[1]), s(w[2]), s(w[3]), s(w[4])])
        path = os.path.join(rwp_dir, f"town_{town_id}.csv")
        write_csv(path, ["source_name", "waypoint_type", "pos_x", "pos_y", "pos_z", "action_label"],
                  rows, banners=banners)
        keep.add(f"town_{town_id}.csv")
        total_rwps += len(rows)
    for fn in os.listdir(rwp_dir):
        if fn.endswith(".csv") and fn not in keep:
            os.remove(os.path.join(rwp_dir, fn))
    counts["city_route_waypoints"] = total_rwps

    # ---------------------------------------------------------------- city_pois
    pois = q(cur, """
        SELECT town_id, name, pos_x, pos_y, pos_z, poi_type, weight, enabled
        FROM bot_city_pois ORDER BY town_id, id
    """)
    counts["city_pois"] = write_csv(
        os.path.join(AUTHORED_DIR, "city_pois.csv"),
        ["town_id", "name", "pos_x", "pos_y", "pos_z", "poi_type", "weight", "enabled"],
        [[s(c) for c in p] for p in pois])

    # ---------------------------------------------------------------- equipment
    equip = q(cur, """
        SELECT level, vocation, slot_head, slot_armor, slot_legs, slot_feet,
               slot_right, slot_left, slot_backpack
        FROM bot_equipment ORDER BY level, vocation
    """)
    counts["equipment"] = write_csv(
        os.path.join(AUTHORED_DIR, "equipment.csv"),
        ["level", "vocation", "slot_head", "slot_armor", "slot_legs", "slot_feet",
         "slot_right", "slot_left", "slot_backpack"],
        [[s(c) for c in e] for e in equip])

    # ---------------------------------------------------------------- travel + mapping
    travel = q(cur, "SELECT source_name, pos_x, pos_y, pos_z FROM travel_positions ORDER BY source_name")
    counts["travel_positions"] = write_csv(
        os.path.join(AUTHORED_DIR, "travel_positions.csv"),
        ["source_name", "pos_x", "pos_y", "pos_z"], [[s(c) for c in t] for t in travel])

    mapping = q(cur, "SELECT source_name, canary_town_id FROM bot_town_mapping ORDER BY source_name")
    counts["town_mapping"] = write_csv(
        os.path.join(AUTHORED_DIR, "town_mapping.csv"),
        ["source_name", "canary_town_id"], [[s(c) for c in m] for m in mapping])

    # ---------------------------------------------------------------- archive (never loaded)
    arc_dir = os.path.join(AUTHORED_DIR, "archive")
    fields = q(cur, """
        SELECT script_id, field_type, action FROM bot_hunt_fields ORDER BY script_id, id
    """)
    counts["archive/hunt_fields"] = write_csv(
        os.path.join(arc_dir, "hunt_fields.csv"),
        ["script_id", "field_type", "action"], [[s(c) for c in f] for f in fields])

    cur.close()
    return counts


def _guard_csv_only_columns(path, known_cols):
    """Abort if the existing CSV carries a column this exporter cannot reproduce.

    MySQL is a mirror of the authored CSV, not the other way round, so a column that
    lives only in the CSV (min_monsters) has no source here and would be dropped on
    write. Pass --force to overwrite anyway, which DISCARDS those values.
    """
    if "--force" in sys.argv or not os.path.exists(path):
        return
    with io.open(path, encoding="utf-8") as fh:
        header = fh.readline().strip().lstrip("\ufeff")
    if not header:
        return
    have = [c.strip().lower() for c in header.split(",") if c.strip()]
    lost = [c for c in have if c not in known_cols and not c.startswith("_")]
    if lost:
        raise SystemExit(
            "refusing to overwrite %s: it has CSV-only column(s) %s that MySQL cannot\n"
            "supply, so exporting would delete them. Re-add them to the export query, or\n"
            "pass --force to overwrite and lose those values." % (path, ", ".join(lost)))


def main():
    announce_authored_dir("export_from_mysql")
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default=os.environ.get("DB_HOST", "127.0.0.1"))
    ap.add_argument("--user", default=os.environ.get("DB_USER", "root"))
    ap.add_argument("--password", default=os.environ.get("DB_PASS", ""))
    ap.add_argument("--db", default=os.environ.get("DB_NAME", "canary"))
    args = ap.parse_args()

    cx = mysql.connector.connect(host=args.host, user=args.user,
                                 password=args.password, database=args.db)
    try:
        counts = export(cx)
    finally:
        cx.close()

    width = max(len(k) for k in counts)
    for k in sorted(counts):
        print(f"  {k:<{width}}  {counts[k]:>6} rows")
    print(f"\nWrote {AUTHORED_DIR}/")


if __name__ == "__main__":
    main()
