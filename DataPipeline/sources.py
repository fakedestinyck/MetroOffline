"""Collect the public Shanghai inputs. Normal builds read the bundled snapshot offline."""
import argparse
import collections
import gzip
import hashlib
import json
from pathlib import Path
import re
import subprocess
import time
import urllib.parse

from lxml import etree, html

from notices import archive

ROOT = Path(__file__).resolve().parent
CACHE = ROOT / "cache"
SNAPSHOT = ROOT / "Snapshots/cn-shanghai.json.gz"
BASE = "https://service.shmetro.com"
METROMAP = "https://m.shmetro.com/interface/metromap/metromap.aspx"
OPENMETRO = "https://api.github.com/repos/Naptie/openmetro/contents/data/cn-shanghai"
LINES = [*range(1, 19), 41, 51]
TABLES = {**{n: n for n in range(1, 14)}, 14: 21, 15: 20, 16: 14, 17: 15, 18: 19, 41: 17, 51: 22}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def write_snapshot(data, path=SNAPSHOT):
    raw = json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    with path.open("wb") as dest, gzip.GzipFile(filename="", mode="wb", fileobj=dest, mtime=0) as f:
        f.write(raw)


def read_snapshot(path=SNAPSHOT):
    with gzip.open(path) as f:
        return json.load(f)


class Fetcher:
    def __init__(self, cached):
        CACHE.mkdir(exist_ok=True)
        self.cached = cached

    def get(self, key, url):
        file = CACHE / key
        if not self.cached or not file.exists():
            time.sleep(0.22)
            host = urllib.parse.urlsplit(url).hostname
            options = []
            if host in ("shmetro.com", "shairport.com") or host.endswith((".shmetro.com", ".shairport.com")):
                options = ["--noproxy", "*"]
            elif host == "api.github.com":
                options = ["-H", "Accept: application/vnd.github.raw+json"]
            value = subprocess.check_output([
                "curl", "-fsSL", "--compressed", "--retry", "2", "--max-time", "90",
                "--connect-timeout", "12", "-A", "MetroOffline/1.0 (Shanghai offline metro map development)", *options, url
            ])
            file.write_bytes(value)
        return file.read_bytes()

    def json(self, key, url):
        return json.loads(self.get(key, url).decode("utf-8-sig"))


def table_rows(table):
    return [["".join(cell.text_content().split()) for cell in tr.xpath("./td|./th")]
            for tr in table.xpath("./tr|./tbody/tr")]


def intervals(content):
    doc = html.fromstring(content.decode("utf-8-sig"))
    intervals, extras = {}, {}
    for line, block in TABLES.items():
        windows = []
        for table in doc.xpath(f'//*[@id="chanetable{block}"]//table'):
            rows = table_rows(table)
            if any(r and r[0] == "第一班" for r in rows):
                extras[str(line)] = rows
            if not any("列车间隔" in r for r in rows):
                continue
            for row in rows:
                if not row:
                    continue
                if row[0].startswith(("周一", "周五", "周六", "延时运营列车间隔")):
                    windows.append([row[0], []])
                elif row[0] != "名称" and windows:
                    windows[-1][1].append(row)
        require(windows, f"interval table missing on {line}")
        intervals[str(line)] = windows
    require(set(extras) == {"2", "10"}, "changed fixed Hongqiao services")
    express = []
    for table in doc.xpath('//*[@id="chanetable14"]//table'):
        rows = table_rows(table)
        if rows and rows[0][0].startswith("往"):
            express.append(rows)
    require(len(express) == 4, "unknown express timetable layout")
    extras["16"] = express
    return intervals, extras


def geometry(locations, features, times):
    layout = collections.defaultdict(list)
    for p in locations["levels"][0]["locations"]:
        layout[p["title"].strip()].append([float(p["x"]), float(p["y"])])
    if features is None:
        # Never carry coordinates across a station opening, closure, rename or recoding.
        prior = read_snapshot()
        def stops(rows):
            return {(row[0], row[1], row[2]) for row in rows}
        require(stops(prior["times"]) == stops(times), "new station inventory needs fresh OSM data")
        print("Overpass unavailable. Retaining reviewed WGS-84 coordinates from", prior["osm_date"], flush=True)
        return dict(layout), prior["coords"], prior["osm_date"]
    coords = collections.defaultdict(list)
    for f in features["elements"]:
        tags = f["tags"]
        name = tags.get("name", "").strip().replace("・", "·")
        if name not in layout:
            continue
        point = f.get("center", f)
        coords[name].append([f["type"] + "/" + str(f["id"]), point["lon"], point["lat"],
                             tags.get("network"), tags.get("station"), tags.get("name:en")])
    return dict(layout), dict(coords), features["osm3s"]["timestamp_osm_base"]


def clean_time(r):
    adjust = json.loads(r["last_time_desc"])["weekday"] if r["last_time_desc"] else [0] * 7
    require(len(adjust) == 7 and all(v == 0 for v in adjust[:5]) and adjust[5] == adjust[6],
            f"unknown calendar {r}")
    return [int(r["line"]), r["name"].strip(), r["stat_id"].zfill(4), r["description"].strip(),
            r["first_time"].strip(), r["last_time"].strip(), int(adjust[5]),
            int(r["firstarrival_time"]), int(r["lastarrival_time"])]


def timetables(fetch):
    times, exchange = [], set()
    for line in LINES:
        raw = fetch.json(f"times{line}", f"{METROMAP}?func=fltime&line={line}")
        connections = fetch.json(f"exchange{line}", f"{METROMAP}?func=exfltime&line1={line}")
        require(raw and connections, f"missing first/last table on line {line}")
        times.extend(map(clean_time, raw))
        exchange.update(tuple(clean_time(r)) for r in connections)
    primary = {tuple(r) for r in times}
    discrepant = sorted(exchange - primary)
    return times, discrepant


def planner_request(topology):
    """Send just the station codes needed for the operator's planner."""
    stops = {s["id"]: s["source_id"] for s in topology["stops"]}
    edges = {(stops[r["from_stop_id"]], stops[r["to_stop_id"]]) for r in topology["segments"]}
    loops = {r["id"] for r in topology["lines"] if r["loop"]}
    paths = []
    for pattern in topology["patterns"]:
        ids = [stops[k] for k in pattern["stop_ids"]]
        paths.append(ids)
        if pattern["line_id"] in loops:
            edges.add((ids[0], ids[-1]))
    pairs = {(min(a, b), max(a, b)) for a, b in edges}
    return dict(edges=[list(pair) for pair in sorted(pairs)], paths=paths)


def running_times(fetch, plan):
    """Extract directed seconds from contiguous runs of line stops in public plans."""
    needed = {(a, b) for a, b in plan["edges"]}
    needed |= {(b, a) for a, b in needed}
    seconds, queries = {}, set()

    def sample(a, b):
        if (a, b) in queries:
            return
        queries.add((a, b))
        url = f"{BASE}/i/c?o={a}&d={b}&t=0"
        try:
            result = fetch.json(f"ride-{a}-{b}", url)
        except (subprocess.CalledProcessError, json.JSONDecodeError):
            return
        for route in result.get("data", {}).get("list", []):
            seq = [v.zfill(4) for v in route["psid"].split("-")]
            offsets = list(map(int, route["pstm"].split("-")))
            require(len(seq) == len(offsets), "planner offsets misaligned")
            for u, v, start, end in zip(seq, seq[1:], offsets, offsets[1:]):
                if (u, v) in needed and end > start:
                    key = u + "-" + v
                    seconds[key] = max(seconds.get(key, 0), end - start)

    for index, ids in enumerate(plan["paths"], 1):
        if (ids[-1], ids[0]) in needed:
            ids = ids + [ids[0]]
        for direction in [ids, ids[::-1]]:
            for start in range(0, len(direction) - 1, 12):
                chunk = direction[start:start + 13]
                if all(a + "-" + b in seconds for a, b in zip(chunk, chunk[1:])):
                    continue
                sample(chunk[0], chunk[-1])
                for i in range(0, len(chunk) - 1, 4):
                    part = chunk[i:i+5]
                    if any(a + "-" + b not in seconds for a, b in zip(part, part[1:])):
                        sample(part[0], part[-1])
        print("Pattern", index, len(seconds), "directed times", flush=True)
    for a, b in sorted(needed):
        if a + "-" + b not in seconds:
            sample(a, b)
    require(len(seconds) >= len(needed) * .85, "insufficient second-level planner coverage")
    return seconds


def announcements(fetch):
    listing = html.fromstring(fetch.get("notice", BASE + "/yygg/index.htm").decode("utf-8-sig"))
    entries = {}
    for a in listing.xpath('//a[@href]'):
        link = urllib.parse.urljoin(BASE + "/yygg/", a.get("href"))
        if not re.fullmatch(re.escape(BASE) + r"/yygg/\d+\.htm", link):
            continue
        code = Path(link).stem
        title = a.get("title") or a.text_content().strip()
        if not title or code in entries:
            continue
        stamp = a.xpath('string(ancestor::li[1]//*[@class="date"])')
        try:
            data = fetch.get("bulletin-" + code, link)
            doc = html.fromstring(data.decode("utf-8-sig", errors="replace"))
        except (subprocess.CalledProcessError, etree.ParserError):
            print(f"::warning::Announcement {code} unavailable. Using its listing.", flush=True)
            doc = html.fromstring("<body/>")
        title = doc.xpath('string(//*[@id="ivs_title"])').strip() or title
        date = re.search(r"\d{4}-\d{2}-\d{2}", doc.xpath('string(//*[@class="rightqi"])') + stamp)
        article = (doc.xpath('//*[@class="con-news"]') or doc.xpath('//*[@id="ivs_content"]')
                   or doc.xpath('//article') or [doc])
        content = article[0]
        for element in content.xpath('.//script|.//style|.//*[@class="share"]'):
            element.drop_tree()
        body = " ".join(content.text_content().split())
        attachments = content.xpath('.//img/@src|.//a/@href')
        digest = hashlib.sha256("\n".join([body, *attachments]).encode()).hexdigest()
        entries[code] = dict(title=" ".join(title.split()), published=date[0].replace("-", "") if date else "",
                             body=body, source=link, sha256=digest)
    require(entries, "empty announcement list")
    return entries


def osm_stations(fetch):
    query = urllib.parse.urlencode({
        "data": '[out:json][timeout:45];nwr["railway"="station"](30.6,120.90,31.65,122);out center;'
    })
    for host in ["overpass-api.de", "overpass.private.coffee"]:
        try:
            key = "osmfull" if host == "overpass-api.de" else "osmfull-alt"
            result = fetch.json(key, f"https://{host}/api/interpreter?{query}")
        except (subprocess.CalledProcessError, json.JSONDecodeError) as error:
            print(f"{host}: {error}", flush=True)
            continue
        if result.get("elements") and "remark" not in result:
            print(f"OSM {host}: {len(result['elements'])} station features", flush=True)
            return result
    return None


def openmetro(fetch):
    topology = {}
    for layer in ["stations", "stops", "patterns", "lines", "segments", "transfers", "timetables"]:
        data = fetch.json(layer + ".json", f"{OPENMETRO}/{layer}.json?ref=main")
        require(data["network_id"] == "cn-shanghai", f"wrong network in {layer}")
        topology[layer] = data["records"]
    return topology


def domestic(fetch, plan):
    """Only accept bounded station-code lists from the relay, never URLs or cache keys."""
    require(isinstance(plan, dict) and set(plan) == {"edges", "paths"}, "invalid planner request")
    codes = set()
    for key, count, length in [("edges", 1024, 2), ("paths", 64, 64)]:
        rows = plan[key]
        require(isinstance(rows, list) and 0 < len(rows) <= count, f"invalid planner {key}")
        for row in rows:
            require(isinstance(row, list) and 2 <= len(row) <= length, f"invalid planner {key}")
            for code in row:
                require(isinstance(code, str) and re.fullmatch("[0-9]{4}", code), "invalid station code")
                codes.add(code)
    times, discrepancies = timetables(fetch)
    require(codes <= {r[2] for r in times}, "unknown planner station")
    intervals_by_line, fixed = intervals(fetch.get("official.html", BASE + "/hcskb/index.htm"))
    positions = fetch.json("positions", METROMAP)
    airport = html.fromstring(fetch.get("magairport", "https://www.shairport.com/cxf/index.html").decode("utf-8"))
    require({"06:45-21:40", "07:02-21:42"}.issubset(set(re.findall(r"\d\d:\d\d-\d\d:\d\d", airport.text_content()))),
            "maglev first/last changed")
    maglev = fetch.get("cf.png", BASE + "/skin/timetable/cf-flt.png")
    return dict(times=times, discrepancies=discrepancies, intervals=intervals_by_line, fixed=fixed,
                positions=positions, notices=announcements(fetch), maglev_chart_sha256=hashlib.sha256(maglev).hexdigest(),
                seconds=running_times(fetch, plan))


def merge(topology, features, domestic_data):
    times = domestic_data["times"]
    layout, coords, osm_date = geometry(domestic_data["positions"], features, times)
    stops = collections.defaultdict(set)
    for line, name, *_ in times:
        stops[line].add(name)
    config = json.loads((ROOT / "Overrides/cn-shanghai.json").read_text())
    stops[42] = {row[0] for row in config["maglev"]}
    notices = {}
    for code, item in domestic_data["notices"].items():
        require(set(item) == {"title", "published", "body", "source", "sha256"} and
                code.isdecimal() and item["source"] == f"{BASE}/yygg/{code}.htm", "invalid relayed notice")
        notices[code] = archive(item, stops)
    return dict(openmetro=topology, times=times, discrepancies=domestic_data["discrepancies"],
                intervals=domestic_data["intervals"], fixed=domestic_data["fixed"], layout=layout, coords=coords,
                osm_date=osm_date, notices=notices,
                maglev_chart_sha256=domestic_data["maglev_chart_sha256"], seconds=domestic_data["seconds"])


def collect(fetch):
    topology = openmetro(fetch)
    return merge(topology, osm_stations(fetch), domestic(fetch, planner_request(topology)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", action="store_true", help="reuse already fetched files during development")
    parser.add_argument("--output", type=Path, default=SNAPSHOT)
    args = parser.parse_args()
    data = collect(Fetcher(args.cache))
    write_snapshot(data, args.output)
    print(len(data["times"]), "time rows,", len(data["discrepancies"]), "exchange differences")
