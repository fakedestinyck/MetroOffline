import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from candidate import fingerprint, prepare
from sources import SNAPSHOT


class CandidateTests(unittest.TestCase):
    def test_only_meaningful_changes_publish(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            first = prepare(SNAPSHOT, root / "a")
            self.assertEqual(first["changed"], "true")
            meta = root / "a/network.json"
            second = prepare(SNAPSHOT, root / "b", meta)
            self.assertEqual(second["changed"], "false")
            self.assertGreater(second["version"], first["version"])
            db = root / "a/city_cn-shanghai.sqlite"
            old = fingerprint(db)
            with sqlite3.connect(db) as con:
                con.execute("UPDATE metadata SET source_date='2030-01-01'")
            self.assertEqual(old, fingerprint(db))
            with sqlite3.connect(db) as con:
                con.execute("UPDATE directed_transfers SET walk_seconds=walk_seconds+30 WHERE id=0")
            self.assertNotEqual(old, fingerprint(db))
            self.assertEqual(prepare(SNAPSHOT, root / "c", meta, True)["changed"], "true")
            meta.write_text(json.dumps({"cityID": "wrong-city"}))
            with self.assertRaisesRegex(ValueError, "wrong release city"):
                prepare(SNAPSHOT, root / "d", meta)
