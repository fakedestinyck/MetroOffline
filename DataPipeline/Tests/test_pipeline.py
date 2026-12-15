import hashlib
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build import BUNDLE, audit_sources, build, compile_city, settings, validate
from sources import geometry, read_snapshot
from services import Service, clock


class PipelineTests(unittest.TestCase):
    def setUp(self):
        self.source = read_snapshot()
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)

    def compile(self):
        return compile_city(self.db, self.source, 2026121501)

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
        for field, invalid in [("notices", {"new": ["线路调整", "hash"]}), ("discrepancies", ["inconsistent"]),
                               ("maglev_chart_sha256", "changed")]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                audit_sources({**self.source, field: invalid}, settings())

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
            build(db, self.source, 2026121501)
            bundle = BUNDLE / "city_cn-shanghai.sqlite"
            signed = json.loads((BUNDLE / "manifest.json").read_text())
            self.assertEqual(hashlib.sha256(bundle.read_bytes()).hexdigest(), signed["sha256"])
            def sql(path):
                with sqlite3.connect(path) as con:
                    return list(con.iterdump())
            self.assertEqual(sql(db), sql(bundle))
