#!/bin/bash
# Run in a prepared checkout. Optional argument is a booted, dedicated iPhone simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
python=python3
if [[ -x .venv/bin/python ]]; then python=.venv/bin/python; fi
for script in Scripts/*.sh DataPipeline/*.sh; do bash -n "$script"; done
"$python" - <<'PY'
from pathlib import Path
import re
import sqlite3
import subprocess

def check(condition, message):
    if not condition:
        raise SystemExit(message)

production = [path for root in ("App", "Sources") for path in Path(root).rglob("*.swift")]
tools = [path for root in ("DataPipeline", "Scripts", "Tests", "MetroOfflineUITests")
         for path in Path(root).rglob("*") if path.suffix in {".swift", ".py", ".mjs"}]
banned = re.compile(r"\bUIScreen\s*\.\s*main\b|\b(?:TODO|FIXME|fatalError|mock\w*|stub\w*|placeholder\w*)\b", re.I)
network = re.compile(r"\b(?:URLSession\w*|NSURLConnection|NWConnection|CFNetwork|WKWebView|import Network)\b|https?://")
for path in production + tools:
    for i, line in enumerate(path.read_text().splitlines(), 1):
        check(not banned.search(line), f"{path}:{i} unfinished code or deprecated screen access")
        if path in production and path.name != "PackManager.swift":
            check(not network.search(line), f"{path}:{i} network dependency outside the updater")
tracked = subprocess.check_output(["git", "ls-files"], text=True).splitlines()
check(not any(p.startswith(".keys/") or p.endswith((".key", ".pem")) for p in tracked), "private key tracked")
print(f"Checked {len(production)} app/library files and {len(tools)} tools/tests")

with sqlite3.connect("file:App/Resources/city_cn-shanghai.sqlite?mode=ro", uri=True) as db:
    names = db.execute("SELECT name,stable_id FROM stations").fetchall()
    app = "\n".join(p.read_text() for p in production)
    for name, key in names:
        check('"' + name + '"' not in app and key not in app, f"station literal in app: {name}")
    palette = Path("DesignReferences/DESIGN_SYSTEM.md").read_text()
    pairs = re.findall(r"\*\*([^*|]+)\*\* \| .#([0-9A-F]{6}). \| .#([0-9A-F]{6}).", palette)
    check(len(pairs) == 20, "design palette is incomplete")
    lines = set(db.execute("SELECT name,background,foreground FROM lines"))
    check(set(pairs) <= lines, f"incorrect line colors: {set(pairs)-lines}")
    check(db.execute("PRAGMA integrity_check").fetchone() == ("ok",), "corrupt baseline")
    check(not db.execute("PRAGMA foreign_key_check").fetchall(), "orphan rows")
    for table in ["lines", "stations", "stops", "segments", "directed_transfers", "service_patterns",
                  "pattern_stops", "frequencies", "calendar_exceptions", "notices"]:
        print(table, db.execute("SELECT count(*) FROM " + table).fetchone()[0])
    stops = {row[0] for row in db.execute("SELECT id FROM stops")}
    check(len(stops) >= 500, "Shanghai network incomplete")
    for endpoint in ["origin", "destination"]:
        check(stops == {row[0] for row in db.execute(f"SELECT {endpoint} FROM segments WHERE seconds>0")},
              f"isolated {endpoint}")
    for field in ["first_time", "last_time"]:
        timed = db.execute(f"SELECT stop FROM pattern_stops WHERE can_board AND {field} IS NOT NULL")
        check(stops == {row[0] for row in timed}, f"missing {field} coverage")
    expected = set(db.execute("SELECT a.id,b.id FROM stops a JOIN stops b ON a.station=b.station WHERE a.id<>b.id"))
    actual = set(db.execute("SELECT origin,destination FROM directed_transfers WHERE walk_seconds>0"))
    check(expected == actual, f"transfer pairs differ: {expected ^ actual}")
    hubs = db.execute("SELECT station FROM stops GROUP BY station HAVING count(*)>1").fetchall()
    print(f"Covered {len(stops)} stops with incoming/outgoing segments and first/last service, {len(hubs)} hubs, {len(actual)} directed pairs")
print("All 20 specified badge pairs match. No embedded station literals.")
PY
"$python" -m unittest discover -s DataPipeline/Tests -v
swift test
swift test -c release --no-parallel
echo "Repeating the compiled Swift tests with all network access denied"
sandbox-exec -p '(version 1) (allow default) (deny network*)' /usr/bin/swift test \
    -c release --skip-build --disable-automatic-resolution --no-parallel --disable-sandbox
if [[ $# -gt 0 ]]; then
    mkdir -p .audit
    out=$(mktemp -d .audit/offline.XXXXXX)
    python3 Scripts/simulator_checks.py "$1" "$out/control" testUpdateOffline
    python3 Scripts/simulator_checks.py "$1" "$out/core" testConfidence testHomeward testMapStationAndLine \
        testNearby testSheetAndZoom testOrdinaryRoute testStation testOuter testMeetup testRotateStation testRailway \
        testMeetupLinePicker testMeetupMapPicker testMeetupStationAssignment testNestedPickerDetails \
        testHomeAndSettingsPickers testLineMapSelection testWeekendCrossCity testAdvisory testNoticeArchive
    echo "Simulator offline reports in $out"
fi
