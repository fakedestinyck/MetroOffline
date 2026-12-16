from contextlib import redirect_stdout
import hashlib
from io import StringIO
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build import BASELINE_VERSION, BUNDLE, audit_sources, build, compile_city, settings, validate
from sources import Fetcher, geometry, read_snapshot
from services import Service, clock, frequencies


class FetcherTests(unittest.TestCase):
    def test_proxy_routing(self):
        with tempfile.TemporaryDirectory() as tmp, patch("sources.CACHE", Path(tmp)), \
                patch("sources.time.sleep"), patch("sources.subprocess.check_output", return_value=b"ok") as curl:
            fetch = Fetcher(False)
            for host, direct in [
                ("m.shmetro.com", True), ("service.shmetro.com", True),
                ("www.shairport.com", True), ("shairport.com", True),
                ("notshmetro.com", False), ("shairport.com.example.org", False),
                ("api.github.com", False), ("overpass-api.de", False),
            ]:
                with self.subTest(host=host):
                    fetch.get("test", f"https://{host}/m.shmetro.com")
                    args = curl.call_args.args[0]
                    self.assertEqual("--noproxy" in args, direct)
                    if direct:
                        self.assertEqual(args[args.index("--noproxy") + 1], "*")
                    if host == "api.github.com":
                        self.assertIn("Accept: application/vnd.github.raw+json", args)


class PipelineTests(unittest.TestCase):
    def setUp(self):
        self.source = read_snapshot()
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)

    def compile(self):
        return compile_city(self.db, self.source, BASELINE_VERSION)

    def scalar(self, sql):
        return self.db.execute(sql).fetchone()[0]

    def test_coverage(self):
        self.assertEqual(self.compile(), [])
        counts = validate(self.db)
        self.assertGreaterEqual(counts["stations"], 418)
        self.assertGreaterEqual(counts["segments"], 1024)
        self.assertEqual(self.scalar("SELECT count(*) FROM service_patterns WHERE kind='extension'"), 12)
        self.assertGreaterEqual(self.scalar("SELECT count(*) FROM service_patterns WHERE kind='express'"), 61)
        self.assertEqual(self.scalar("SELECT count(*) FROM stations WHERE osm_ids='' OR english=''"), 0)
        self.assertEqual(self.scalar("SELECT count(*) FROM stations WHERE name LIKE '浦东南路（%'"), 2)

    def test_first_last_exceptions(self):
        self.compile()
        self.assertEqual(clock("00:15"), 87300)
        self.assertEqual(clock("--"), None)
        def last(name, kind, axis):
            return self.scalar(f"""SELECT MAX(last_time)/60 FROM pattern_stops ps JOIN stops st ON st.id=ps.stop
                JOIN stations s ON s.id=st.station JOIN service_patterns p ON ps.pattern=p.id
                WHERE name='{name}' AND p.kind='{kind}' AND p.axis={axis} AND can_board""")
        self.assertEqual(last("上海火车站", "cutoff", 1), 22*60+55)
        self.assertEqual(last("上海火车站", "cutoff", -1), 23*60+18)
        self.assertIsNone(last("中科路", "extension", -1))
        self.assertEqual(last("华鹏路", "extension", -1), 24*60)
        self.assertEqual(self.scalar("SELECT count(*) FROM pattern_stops WHERE first_time=45000 AND can_board"), 2)
        self.assertEqual(self.scalar("SELECT day FROM calendar_exceptions WHERE date='20260930'"), 2)
        self.assertEqual(self.scalar("SELECT day FROM calendar_exceptions WHERE date='20261010'"), 1)
        self.assertEqual(self.scalar("SELECT count(*) FROM frequencies f JOIN lines l ON f.line=l.id WHERE code='7' AND category=4 AND max_gap IS NOT NULL"), 0)

    def test_peak_bounds_by_service_day(self):
        self.compile()
        rows = self.db.execute("""SELECT code,category,start_time,end_time,typical,max_gap
            FROM frequencies f JOIN lines l ON l.id=f.line""").fetchall()
        for code, category, start, end, typical, maximum in rows:
            with self.subTest(line=code, category=category, start=start):
                if code in ("41", "51") or (code == "7" and category == 4):
                    self.assertIsNone(maximum)
                else:
                    self.assertIsNotNone(maximum)
                    self.assertGreaterEqual(maximum, typical)
        self.assertIn(("10", 3, 25200, 81000, 417, 840), rows)
        self.assertIn(("17", 3, 27000, 75600, 420, 840), rows)
        self.assertIn(("10", 4, 81000, 100800, 900, 900), rows)

    def test_explicit_and_average_intervals(self):
        rows = [["高峰", "7:00～8:00", "6分～13分", "平均4分"], ["平均5分"],
                ["平峰", "8:00～9:00", "平均4分"], ["其余时段", "6分～11分"]]
        days = [["周一～周五", rows], ["周六、周日", [["全天", "平均15分"]]],
                ["延时", [["延时运营", "22:30～运营结束", "平均18分"]]]]
        parsed = list(frequencies({"intervals": {"7": days}}))
        self.assertIn((7, 1, 25200, 28800, 440, 780), parsed)
        self.assertIn((7, 1, 28800, 32400, 240, 660), parsed)
        self.assertIn((7, 3, 14400, 100800, 900, None), parsed)
        self.assertIn((7, 4, 81000, 100800, 1080, None), parsed)

    def test_repair_lagging_openmetro(self):
        topo = self.source["openmetro"]
        missing = next(r for r in topo["stops"] if r["source_id"] == "1852")
        topo["stops"].remove(missing)
        topo["stations"] = [s for s in topo["stations"] if s["id"] != missing["station_id"]]
        for shape in topo["patterns"]:
            if missing["id"] in shape["stop_ids"]:
                shape["stop_ids"].remove(missing["id"])
        self.compile()
        validate(self.db)
        self.assertEqual(self.scalar("SELECT count(*) FROM stops WHERE code='1852'"), 1)

    def test_missing_transfer(self):
        self.compile()
        self.db.execute("DELETE FROM directed_transfers WHERE id=0")
        with self.assertRaisesRegex(ValueError, "missing transfer"):
            validate(self.db)

    def test_data_conflicts(self):
        with self.assertRaisesRegex(ValueError, "exchange conflict"):
            audit_sources({**self.source, "discrepancies": ["inconsistent"]}, settings())

    def test_retain_verified_maglev(self):
        self.source["maglev_chart_sha256"] = "changed"
        with redirect_stdout(StringIO()) as log:
            self.compile()
        self.assertIn("Maglev chart changed", log.getvalue())
        validate(self.db)
        rows = self.db.execute("""SELECT ps.first_time,ps.last_time FROM pattern_stops ps
            JOIN service_patterns p ON p.id=ps.pattern JOIN lines l ON p.line=l.id
            WHERE l.mode='maglev' AND ps.can_board ORDER BY ps.first_time""").fetchall()
        self.assertEqual(rows, [(clock(start), clock(end)) for _, start, end in settings()["maglev"]])

    def test_bad_gps(self):
        for point in self.source["coords"]["康文路"]:
            point[1] = 0
        with self.assertRaisesRegex(ValueError, "outside city"):
            self.compile()

    def test_coordinate_reuse_requires_identical_stations(self):
        locations = {"levels": [{"locations": [{"title": name, "x": x, "y": y}
                     for name, points in self.source["layout"].items() for x, y in points]}]}
        times = self.source["times"]
        _, coords, stamp = geometry(locations, None, times)
        self.assertEqual(coords, self.source["coords"])
        self.assertEqual(stamp, self.source["osm_date"])
        times[0][2] = "new-code"
        with self.assertRaisesRegex(ValueError, "new station inventory"):
            geometry(locations, None, times)

    def test_bad_time(self):
        with self.assertRaisesRegex(ValueError, "reversed"):
            Service(1, "B", 1, "regular", 15, ["A", "B"], [100, 120], [600, 550])

    def test_determinism_and_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / "city.sqlite"
            build(db, self.source, BASELINE_VERSION)
            bundle = BUNDLE / "city_cn-shanghai.sqlite"
            signed = json.loads((BUNDLE / "manifest.json").read_text())
            self.assertEqual(hashlib.sha256(bundle.read_bytes()).hexdigest(), signed["sha256"])
            def sql(path):
                with sqlite3.connect(path) as con:
                    return list(con.iterdump())
            self.assertEqual(sql(db), sql(bundle))
