"""Build and validate the bundled pack using only the checked-in source snapshot."""
import argparse
from collections import defaultdict
from datetime import datetime, timedelta
from itertools import permutations
import json
from pathlib import Path
import sqlite3
import statistics

from pypinyin import lazy_pinyin

from notices import archive
from services import clock, frequencies, full_paths, services
from sources import BASE, LINES, ROOT, SNAPSHOT, read_snapshot, require

BASELINE_VERSION = 2026121601
BUNDLE = ROOT.parent / "App/Resources"
OVERRIDES = ROOT / "Overrides"


def settings(suffix=""):
    return json.loads((OVERRIDES / f"cn-shanghai{suffix}.json").read_text())


def calendar(config):
    dates = {}
    for year, periods in config["holidays"].items():
        for start, end in periods:
            day = datetime.strptime(year+start, "%Y%m%d").date()
            last = datetime.strptime(year+end, "%Y%m%d").date()
            while day <= last:
                dates[day.strftime("%Y%m%d")] = (8 if day.weekday() in (4, 5) else 4, "法定假期")
                day += timedelta(days=1)
    for key in config["workdays"]:
        dates[key] = (1, "调休工作日")
    for year, periods in config["holidays"].items():
        for start, _ in periods:
            prior = datetime.strptime(year+start, "%Y%m%d").date() - timedelta(days=1)
            while prior.weekday() >= 5 and prior.strftime("%Y%m%d") not in config["workdays"]:
                prior -= timedelta(days=1)
            key = prior.strftime("%Y%m%d")
            if key not in config["workdays"]:
                dates[key] = (2, "节前工作日延时")
    dates.update(config["special"])
    return dates


def coordinate(data, name, split, line):
    points = data["coords"][name]
    chosen = [p for p in points if p[3] in ("上海地铁", "上海市域铁路") and p[4] != "train"]
    points = chosen or [p for p in points if p[4] == "subway"]
    require(points, f"missing WGS-84 for {name}")
    layout = data["layout"][name]
    if split:
        # Both pairs have the Line 2 platform further south than its namesake.
        points.sort(key=lambda p: p[2])
        points = points[:1] if line == 2 else points[1:]
        layout = [sorted(layout, key=lambda x: x[1])[-1 if line == 2 else 0]]
    lat, lon = (statistics.mean(p[i] for p in points) for i in (2, 1))
    require(30.6 < lat < 31.65 and 120.9 < lon < 122, f"{name} outside city")
    x, y = (statistics.mean(p[i] for p in layout) for i in (0, 1))
    return lat, lon, ",".join(p[0] for p in points), x, y


def audit_sources(data, config):
    if data["maglev_chart_sha256"] != config["maglev_chart_sha256"]:
        print("::warning::Maglev chart changed. Retaining verified service times.", data["maglev_chart_sha256"])
    require(not data["discrepancies"], f"exchange conflict {data['discrepancies'][:3]}")
    actual = {(r[2], r[3]): r for r in data["times"] if not r[8]}
    disagreements = []
    for r in data["openmetro"]["timetables"]:
        key = r["source_id"], r["direction_label"]
        if key in actual:
            official = actual[key]
            if (clock(r["first_train"][0]) != clock(official[4]) or
                    clock(r["last_train"][0]) != clock(official[5])):
                disagreements.append([key, r["first_train"][0], r["last_train"][0], official[4:6]])
    # The live operator and the corresponding exchange table take precedence over the mirror.
    return disagreements


def notice_rows(articles, overrides, line_ids, station_ids):
    stops = defaultdict(set)
    for line, name in station_ids:
        stops[line].add(name)
    manual = defaultdict(list)
    for begin, end, lines, station, start, finish, action, note, code in overrides:
        for line in lines:
            manual[code].append((begin, end, line, station, start, finish, action, note))
    for code in sorted(articles.keys() | manual.keys()):
        item = archive(articles[code], stops) if code in articles else {}
        rows = manual[code] or [(*rule, "") for rule in item["rules"]]
        for begin, end, line, station, start, finish, action, note in rows:
            summary = item.get("summary") or note
            yield (begin, end, line_ids[line] if line is not None else None,
                   station_ids[line, station] if station else None, clock(start), clock(finish), action,
                   summary, item.get("source", f"{BASE}/yygg/{code}.htm"), item.get("title", note),
                   item.get("published", ""), item.get("sha256", ""))


def transfer_rows(data, config, codes, stop_ids, groups):
    upstream = data["openmetro"]
    original = {r["id"]: r["source_id"] for r in upstream["stops"]}
    seconds = {(original[r["from_stop_id"]], original[r["to_stop_id"]]): r["walk_time_seconds"]
               for r in upstream["transfers"]}
    pairs, variants = {}, list(config["cross_platform"])
    for name, a, b, ab, ba, kind, note, security in config["pairs"]:
        pairs[name, a, b] = (ab, kind, security, note)
        pairs[name, b, a] = (ba, kind, security, note)
    for name in config["shared_platforms"]:
        for a, b in ((3, 4), (4, 3)):
            pairs[name, a, b] = (180, "in_station", 0, "反向换乘留意站台指引")
            for axis in (-1, 1):
                variants.append([name, a, b, axis, axis, 90, "共线同向换乘"])
    rows = []
    for (name, _), lines in sorted(groups.items()):
        all_pairs = list(permutations(sorted(lines), 2))
        times = {(a, b): seconds.get((codes[a, name], codes[b, name]), 180) for a, b in all_pairs}
        uniform = set(times.values()) == {180}
        for a, b in all_pairs:
            key = name, a, b
            if key in pairs:
                walk, kind, security, note = pairs.pop(key)
                source = "curated_verified"
            else:
                walk, kind, security, note = times[a, b], "in_station", 0, ""
                source = "upstream_uniform_default" if uniform else "upstream_differentiated"
            rows.append((stop_ids[a, name], stop_ids[b, name], walk, kind, source, security, note, 0, 0))
    require(not pairs, f"stale overrides {pairs}")
    for name, a, b, src, dst, walk, note in variants:
        rows.append((stop_ids[a, name], stop_ids[b, name], walk, "cross_platform",
                     "curated_verified", 0, note, src, dst))
    return rows


def travel_times(data, codes, shapes, runs):
    lengths = {}
    for pattern in runs:
        if pattern.kind not in ("regular", "cutoff"):
            continue
        for a, b, t, u in zip(pattern.names, pattern.names[1:], pattern.last, pattern.last[1:]):
            if t and u:
                lengths[pattern.line, a, b] = u - t
    for line, paths in shapes.items():
        for path in paths:
            chain = path+[path[0]] if line == 4 else path
            for a, b in zip(chain, chain[1:]):
                for u, v in [(a, b), (b, a)]:
                    key = codes[line, u] + "-" + codes[line, v]
                    if line == 42:
                        value = 8*60, "maglev"
                    elif key in data["seconds"]:
                        value = data["seconds"][key], "operator_plan"
                    else:
                        seconds = lengths[line, u, v]
                        require(0 < seconds <= 900, f"missing reliable time {key}")
                        value = seconds, "operator_last_delta"
                    yield (line, u, v), value


def elapsed(pattern, times, paths):
    result = [0]
    if pattern.kind in ("express", "fixed"):
        return [t - pattern.last[0] for t in pattern.last]
    for i, (a, b) in enumerate(zip(pattern.names, pattern.names[1:])):
        if pattern.kind == "limited":
            if pattern.last[i+1] is not None:
                result.append(pattern.last[i+1] - pattern.last[0])
                continue
            chain = paths[pattern.line][0]
            section = chain[chain.index(a):chain.index(b)+1]
            delta = sum(times[pattern.line, x, y][0] for x, y in zip(section, section[1:]))
        else:
            delta = times[pattern.line, a, b][0]
        require(delta > 0, f"nonpositive duration {a} {b}")
        result.append(result[-1]+delta)
    return result


def compile_city(db, data, version):
    cfg = settings()
    conflicts = audit_sources(data, cfg)
    city = cfg["city_id"]
    db.executescript((ROOT / "schema.sql").read_text())

    def insert(table, *values):
        db.execute(f"INSERT INTO {table} VALUES ({','.join('?' for _ in range(len(values)+1))})",
                   (city, *values))

    insert("metadata", cfg["name"], cfg["timezone"], version, data["osm_date"][:10],
           "OpenMetro · 上海申通地铁集团 · © OpenStreetMap contributors (ODbL) · RailMapGen")
    topology = data["openmetro"]
    names = {s["id"]: s["name"] for s in topology["stations"]}
    by_id = {s["id"]: s for s in topology["stations"]}
    by_code = {r["source_id"]: by_id[r["station_id"]] for r in topology["stops"]}
    paths = full_paths(topology, data["times"])
    runs = list(services(data, paths, cfg))
    paths[42] = [[r[0] for r in cfg["maglev"]]]
    line_ids = {n: i for i, n in enumerate([*LINES, 42])}
    by_line = {int(r["id"].split("-")[-1]): r for r in topology["lines"]}
    by_line[42] = dict(name="磁浮线", color="#1C5F5B")
    for line, idx in line_ids.items():
        info = by_line[line]
        insert("lines", idx, str(line), info["name"], {42: "maglev", 51: "airport"}.get(line, "metro"),
               *cfg["palette"][str(line)], info["color"])

    codes = {(r[0], r[1]): r[2] for r in data["times"]}
    for r in topology["stops"]:
        key = int(r["line_id"].split("-")[-1]), names[r["station_id"]]
        require(codes[key] == r["source_id"], f"line code changed {key}")
    for i, n in enumerate(paths[42][0]):
        codes[42, n] = f"42{i+1:02d}"
    require(set(codes) == {(l, n) for l, variants in paths.items() for path in variants for n in path},
            "timetable and topology differ")
    stop_ids = {k: i for i, k in enumerate(sorted(codes))}
    groups = defaultdict(list)
    for line, name in stop_ids:
        groups[name, line if name in cfg["separate_stations"] else 0].append(line)
    station_ids = {}
    for idx, ((name, separate), lines) in enumerate(sorted(groups.items())):
        source = by_code.get(codes[lines[0], name])
        geo = coordinate(data, name, separate, lines[0])
        if source:
            stable, english = source["id"], source["names"]["en"]
            require(abs(geo[0]-source["location"]["lat"]) < .018 and
                    abs(geo[1]-source["location"]["lon"]) < .018, f"OSM outlier {name}")
        else:
            stable = city + "-" + codes[lines[0], name]
            english = next(v[5] for v in data["coords"][name] if v[5])
        alias = cfg["aliases"].get(name, "")
        if separate:
            stable = city + "-" + codes[lines[0], name]
            alias = cfg["separate_stations"][name][str(separate)]
        syllables = lazy_pinyin(name, errors=lambda text: [s for s in text if s.isalnum()])
        if name in cfg["pronunciations"]:
            syllables = cfg["pronunciations"][name].split()
        display = f"{name}（{separate}号线）" if separate else name
        insert("stations", idx, stable, display, english, "".join(syllables),
               "".join(v[0] for v in syllables), alias, *geo, 180 if name in cfg["large_hubs"] else 120)
        for line in lines:
            station_ids[line, name] = idx
    for (line, name), idx in stop_ids.items():
        gate = 300 if name in cfg["deep_stops"] or line in (42, 51) else 180
        insert("stops", idx, codes[line, name], station_ids[line, name], line_ids[line], gate,
               60 if line == 42 else 0)

    times = dict(travel_times(data, codes, paths, runs))
    for (line, a, b), value in sorted(times.items()):
        insert("segments", stop_ids[line, a], stop_ids[line, b], *value)
    transfers = transfer_rows(data, settings("-transfers"), codes, stop_ids, groups)
    for idx, values in enumerate(transfers):
        insert("directed_transfers", idx, *values)

    for idx, pattern in enumerate(runs):
        line = pattern.line
        insert("service_patterns", idx, line_ids[line], pattern.direction, pattern.axis, pattern.kind,
               pattern.days, pattern.span, int(pattern.kind == "loop"))
        offsets = elapsed(pattern, times, paths)
        for i, name in enumerate(pattern.names):
            board = i < len(pattern.names)-1 and pattern.last[i] is not None and (
                not pattern.span or i < pattern.span)
            insert("pattern_stops", idx, i, stop_ids[line, name], pattern.first[i],
                   pattern.last[i], offsets[i], int(board))

    for line, *row in frequencies(data):
        insert("frequencies", line_ids[line], *row)
    rules = settings("-calendar")
    for key, (day, reason) in sorted(calendar(rules).items()):
        insert("calendar_exceptions", key, day, reason)
    for row in notice_rows(data["notices"], rules["notices"], line_ids, station_ids):
        insert("notices", *row)
    for i, (width, points) in enumerate(cfg["waterways"]):
        for j, (x, y) in enumerate(points):
            insert("waterways", i, j, x, y, width)
    return conflicts


def validate(db):
    require(db.execute("PRAGMA integrity_check").fetchone() == ("ok",), "SQLite damaged")
    require(not db.execute("PRAGMA foreign_key_check").fetchall(), "invalid references")
    def scalar(query):
        return db.execute(query).fetchone()[0]
    counts = {table: scalar(f"SELECT count(*) FROM {table}") for table in (
        "lines", "stations", "stops", "segments", "directed_transfers", "service_patterns",
        "pattern_stops", "frequencies", "calendar_exceptions", "notices")}
    require(counts["stops"] >= 532 and counts["lines"] == 21, "Shanghai pack is incomplete")
    require(scalar("""SELECT count(*) FROM stops s WHERE NOT EXISTS (
        SELECT 1 FROM pattern_stops ps WHERE s.id=ps.stop AND ps.can_board AND ps.first_time IS NOT NULL
        AND ps.last_time IS NOT NULL)""") == 0, "missing first/last anchor")
    require(scalar("""SELECT count(*) FROM pattern_stops a JOIN pattern_stops b
        ON a.pattern=b.pattern AND a.seq+1=b.seq WHERE a.elapsed>=b.elapsed OR a.last_time>=b.last_time""") == 0,
        "decreasing timetable")
    require(scalar("""SELECT count(*) FROM stops a JOIN stops b ON a.station=b.station AND a.id<>b.id
        WHERE NOT EXISTS (SELECT 1 FROM directed_transfers d WHERE d.origin=a.id AND d.destination=b.id
        AND d.from_axis=0 AND d.to_axis=0)""") == 0, "missing transfer direction")
    require(scalar("SELECT count(*) FROM service_patterns WHERE kind='cutoff' AND NOT allow_through_riding") == 2,
            "missing loop terminal")
    require(scalar("SELECT count(DISTINCT line) FROM service_patterns WHERE kind='extension'") == 6,
            "missing late service")
    edges = list(db.execute("""SELECT a.stop,b.stop FROM pattern_stops a JOIN pattern_stops b
        ON a.pattern=b.pattern AND b.seq=a.seq+1 WHERE a.can_board
        UNION SELECT origin,destination FROM directed_transfers"""))
    for side in (0, 1):
        graph = defaultdict(set)
        for edge in edges:
            graph[edge[side]].add(edge[1-side])
        reached, stack = {0}, [0]
        while stack:
            for node in graph[stack.pop()] - reached:
                reached.add(node)
                stack.append(node)
        require(len(reached) == counts["stops"], f"not strongly connected: {len(reached)} reached")
    return counts


def build(output, data, version):
    output.parent.mkdir(parents=True, exist_ok=True)
    temp = output.with_suffix(".building")
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        conflicts = compile_city(db, data, version)
        db.commit()
        counts = validate(db)
        print(json.dumps({"version": version, **counts, "operator_overrides": conflicts,
                          "notice_actions": dict(db.execute("SELECT action,count(*) FROM notices GROUP BY action")),
                          "travel_sources": dict(db.execute("SELECT source,count(*) FROM segments GROUP BY source"))},
                         ensure_ascii=False))
    finally:
        db.close()
    temp.replace(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SNAPSHOT)
    parser.add_argument("--output", type=Path, default=BUNDLE / "city_cn-shanghai.sqlite")
    parser.add_argument("--version", type=int, default=BASELINE_VERSION)
    args = parser.parse_args()
    build(args.output, read_snapshot(args.source), args.version)
