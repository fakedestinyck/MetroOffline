"""Compile direction- and terminal-specific services without synthesizing trips."""
from collections import defaultdict
from dataclasses import dataclass
import re

from sources import require

DAY = 24 * 3600
ALL, EXTENDED, WEEKDAY, WEEKEND = 15, 10, 3, 12


def clock(text):
    if text == "--":
        return None
    hour, minute = map(int, text.split(":"))
    return ((hour + 24 if hour < 4 else hour) * 60 + minute) * 60


@dataclass
class Service:
    line: int
    direction: str
    axis: int
    kind: str
    days: int
    names: list
    first: list
    last: list
    span: int = 0

    def __post_init__(self):
        require(len(self.names) == len(self.first) == len(self.last) >= 2, f"invalid shape {self.direction}")
        # The first train can originate part-way down the line. Last departures, in contrast,
        # must stay ordered along each service even across midnight.
        times = [v for v in self.last if v is not None]
        require(all(a < b for a, b in zip(times, times[1:])), f"last departures reversed: {self}")
        require(all(a is None or b is None or a <= b for a, b in zip(self.first, self.last)), str(self))


def full_paths(topology, rows):
    stations = {r["id"]: r["name"] for r in topology["stations"]}
    stop_names = {r["id"]: stations[r["station_id"]] for r in topology["stops"]}
    paths = defaultdict(list)
    for shape in topology["patterns"]:
        line = int(shape["line_id"].split("-")[-1])
        paths[line].append([stop_names[k] for k in shape["stop_ids"]])
    for line, options in paths.items():
        if len(options) == 1 and line != 4:
            official = list(dict.fromkeys(r[1] for r in rows if r[0] == line))
            # A strictly longer official non-branch chain may include new stops.
            if options[0] != official:
                require([n for n in official if n in options[0]] == options[0],
                        f"unresolved topology conflict on line {line}")
                paths[line] = [official]
        if len(options) == 2:
            branch, trunk = sorted(options, key=len)
            pivot = trunk.index(branch[0])
            if line in (10, 11):
                other = branch[::-1] + trunk[pivot + 1:]
            else:
                other = trunk[:pivot] + branch
            paths[line] = [trunk, other]
    return paths


def services(data, paths, config):
    indexed = defaultdict(list)
    used = set()
    for r in data["times"]:
        label = r[3].removesuffix("方向")
        if label == "往虹桥2号航站楼站":
            label = "往虹桥2号航站楼"
        indexed[r[0], r[1], label].append(r)

    def row(line, n, label, arrival=False):
        results = indexed[line, n, label]
        if len(results) > 1:
            results = [r for r in results if bool(r[8]) == arrival]
        require(len(results) == 1, f"ambiguous station time {(line, n, label)}")
        used.add(tuple(results[0]))
        return results[0]

    def regular(line, names, axis, labels, kind="regular", extended=False):
        rr = [row(line, n, label) for n, label in zip(names, labels)]
        first = [clock(r[4]) for r in rr]
        last = [clock(r[5]) for r in rr]
        if extended:
            active = [i for i, r in enumerate(rr) if r[6] > 0]
            require(active and active == list(range(active[0], active[-1]+1)), f"extension gap {line}")
            names = [names[i] for i in active]
            first = [last[i] for i in active]  # lower bound, not a first-train claim
            last = [last[i] + rr[i][6] * 60 for i in active]
        return Service(line, names[-1], axis, "extension" if extended else kind,
                       EXTENDED if extended else ALL, names, first, last)

    for line, options in sorted(paths.items()):
        if line == 4:
            for axis, circle in [(1, "内"), (-1, "外")]:
                chain = options[0][::axis]
                pivot = chain.index("宜山路")
                chain = chain[pivot:] + chain[:pivot+1]
                for short in [False, True]:
                    label = ("终点：宜山路" if short else "全程") + f"（{circle}）"
                    rr = [row(4, n, label, i == len(chain)-1) for i, n in enumerate(chain)]
                    first, last = [clock(r[4]) for r in rr], [clock(r[5]) for r in rr]
                    if short:
                        yield Service(4, circle+"圈 · 宜山路", axis, "cutoff", ALL, chain, first, last)
                    else:
                        # Only origin occurrences on the first lap allow boarding.
                        span = len(chain) - 1
                        yield Service(4, circle+"圈", axis, "loop", ALL, chain + chain[1:],
                                      first + [None]*span, last + [None]*span, span)
            continue
        for route in options:
            for axis in (1, -1):
                names = route[::axis]
                def destination_labels(destination):
                    if line == 10:
                        return [names[0] + "始发 往" + destination] * len(names)
                    if line == 11 and axis == 1:
                        return [(names[0] if i < names.index("嘉定新城") else "") +
                                "往" + destination for i in range(len(names))]
                    return ["往" + destination] * len(names)
                labels = destination_labels(names[-1])
                yield regular(line, names, axis, labels)
                if line in (1, 8) or (line == 7 and axis == 1) or (line == 13 and axis == -1) or (
                    line == 10 and axis == -1 and names[-1] == "虹桥火车站"
                ):
                    yield regular(line, names, axis, labels, extended=True)
                if line == 2 and axis == 1:
                    yield regular(line, names[:names.index("广兰路")+1], axis, destination_labels("广兰路"), "short")
                if line == 11 and names[-1] == "花桥":
                    yield regular(line, names[:names.index("安亭")+1], axis, destination_labels("安亭"), "short")
                if line == 7 and axis == -1:
                    yield regular(line, names[:names.index("祁华路")+1], axis, destination_labels("祁华路"), extended=True)
                if line == 9:
                    a, b = ("佘山", "杨高中路")[::axis]
                    yield regular(line, names[names.index(a):names.index(b)+1], axis, destination_labels(b), extended=True)
                if line == 10 and axis == 1 and names[0] == "虹桥火车站":
                    yield regular(line, names[:names.index("新江湾城")+1], axis, destination_labels("新江湾城"), extended=True)
                if line == 13 and axis == 1:
                    yield regular(line, names[:names.index("华鹏路")+1], axis, destination_labels("华鹏路"), extended=True)

    # The operator publishes the initial short trip separately from the first through train.
    early = [r for r in data["times"] if r[0] == 1 and r[3] == "往上海火车站"]
    ticks = [clock(r[4]) for r in early]
    yield Service(1, early[-1][1], 1, "fixed", ALL, [r[1] for r in early], ticks, ticks)
    for r in data["times"]:
        if tuple(r) not in used and r[5] != "--":
            require(r[3] in ("往上海火车站", "航中路始发 往新江湾城"), f"unmapped service {r}")
    for i, table in enumerate(data["fixed"]["16"]):
        for column in zip(*table[1:]):
            if column[0] == "滴水湖站":
                continue
            pairs = sorted((clock(t.split("（")[0]), r[0].removesuffix("站"))
                           for r, t in zip(table[1:], column) if t != "-")
            ticks, names = map(list, zip(*pairs))
            yield Service(16, names[-1], 1 if names[0] == "龙阳路" else -1,
                          "express", WEEKDAY if i < 2 else WEEKEND, names, ticks, ticks)
    for line in (2, 10):
        rows = data["fixed"][str(line)]
        board = ["虹桥火车站", "虹桥2号航站楼", "虹桥1号航站楼"][:2 if line == 2 else 3]
        drop = [n.removesuffix("站") for n in "、".join(rows[1 if line == 2 else 2][-2:]).split("、")]
        for r in rows[-2:]:
            ticks = list(map(clock, r[1:])) + [None] * len(drop)
            yield Service(line, drop[-1], 1, "limited", ALL if line == 2 else 5, board+drop, ticks, ticks)
    for index, (name, first, last) in enumerate(config["maglev"]):
        other = config["maglev"][1-index][0]
        yield Service(42, other, 1 if index == 0 else -1, "regular", ALL,
                      [name, other], [clock(first), None], [clock(last), None])


def duration(text):
    values = re.findall(r"(\d+)分(?:钟)?(?:(\d+)秒)?", text)
    require(values, "unrecognized headway " + text)
    return max(int(m)*60 + int(s or 0) for m, s in values)


def frequencies(data):
    for code, sections in data["intervals"].items():
        line = int(code)
        for heading, rows in sections:
            category = 4 if heading.startswith("延时") else 3 if heading.startswith("周六") else 2 if heading == "周五" else 1
            if category == 4 and line not in (1, 7, 8, 9, 10, 13):
                continue
            windows, other = [], []
            for row in rows:
                if row[0] in ("其他时段", "其余时段", "全天"):
                    other = row[1:]
                    continue
                interval = re.match(r"(\d+:\d+)[~～](\d+:\d+|运营结束)", row[1]) if len(row) > 1 else None
                if interval:
                    start, end = interval.groups()
                    windows.append((clock(start), clock(end) if end != "运营结束" else 100800, []))
                # Directional and branch values can continue on the following row.
                if windows:
                    windows[-1][2].extend(v for v in row if "分" in v)
            gap = max(map(duration, other), default=None)
            offpeak_max = None if any("平均" in v for v in other) else gap
            cursor = 14400
            for start, end, cells in windows:
                if cursor < start and gap:
                    yield line, category, cursor, start, gap, offpeak_max
                values = list(map(duration, cells))
                explicit = [seconds for cell, seconds in zip(cells, values) if "平均" not in cell]
                # A denser service can use this day's published off-peak ceiling.
                # Averages never supply a ceiling, including on an overnight extension.
                if category != 4 and offpeak_max is not None:
                    maximum = max([offpeak_max] + explicit)
                else:
                    maximum = max(explicit) if len(explicit) == len(values) else None
                yield line, category, start, end, round(sum(values)/len(values)), maximum
                cursor = end
            if cursor < 100800 and gap:
                yield line, category, cursor, 100800, gap, offpeak_max
    yield 42, 1, 14400, 100800, 1200, 1200
