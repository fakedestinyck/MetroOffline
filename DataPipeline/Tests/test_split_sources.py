from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import sources


class SplitSourcesTests(unittest.TestCase):
    def setUp(self):
        self.topology = dict(
            stops=[dict(id=k, source_id=f"010{k}") for k in range(3)],
            segments=[dict(from_stop_id=k, to_stop_id=k + 1) for k in range(2)],
            lines=[dict(id=1, loop=True)], patterns=[dict(line_id=1, stop_ids=[0, 1, 2])])
        self.times = [[1, name, f"010{k}"] for k, name in enumerate("甲乙丙")]

    def test_loop_and_split_match_single_collection(self):
        plan = sources.planner_request(self.topology)
        self.assertEqual(plan, {"paths": [["0100", "0101", "0102"]],
                                "edges": [["0100", "0101"], ["0100", "0102"], ["0101", "0102"]]})
        fetch = Mock()
        def read_json(key, url):
            self.assertEqual(urlsplit(url).hostname, "m.shmetro.com" if key == "positions" else "service.shmetro.com")
            if key == "positions":
                return {"levels": [{"locations": [{"title": "甲", "x": 1, "y": 2}]}]}
            self.assertEqual(key, "ride-0100-0100")
            return {"data": {"list": [dict(psid="0100-0101-0102-0100", pstm="0-10-30-60"),
                                      dict(psid="0100-0102-0101-0100", pstm="0-31-52-63")]}}
        fetch.json.side_effect = read_json
        fetch.get.return_value = b"<p>06:45-21:40 07:02-21:42</p>"
        features = {"elements": [], "osm3s": {"timestamp_osm_base": "2026-12-16"}}
        item = dict(title="出行提示", published="20261216", body="平安出行", sha256="digest",
                    source=sources.BASE + "/yygg/1234.htm")
        with patch("sources.timetables", return_value=(self.times, [])), \
                patch("sources.intervals", return_value=({}, {})), patch("sources.announcements", return_value={"1234": item}), \
                patch("sources.openmetro", return_value=self.topology), patch("sources.osm_stations", return_value=features), \
                redirect_stdout(StringIO()):
            data = sources.domestic(fetch, json.loads(json.dumps(plan)))
            self.assertEqual(data["seconds"], {"0100-0101": 10, "0101-0102": 20, "0102-0100": 30,
                                                "0100-0102": 31, "0102-0101": 21, "0101-0100": 11})
            for call in fetch.get.call_args_list:
                self.assertIn(urlsplit(call.args[1]).hostname, {"service.shmetro.com", "www.shairport.com"})
            data.update(openmetro={}, coords={"bad": []}, osm_date="stale")
            result = sources.merge(self.topology, features, json.loads(json.dumps(data)))
            self.assertEqual(result, sources.collect(fetch))
            self.assertEqual(result["openmetro"], self.topology)
            self.assertEqual(result["osm_date"], "2026-12-16")
            self.assertEqual(result["coords"], {})
            self.assertNotIn("body", result["notices"]["1234"])
            item["rules"] = []
            with self.assertRaisesRegex(ValueError, "invalid relayed notice"):
                sources.merge(self.topology, features, data)

    def test_invalid_requests_rejected_before_fetch(self):
        fetch = Mock()
        plan = sources.planner_request(self.topology)
        for bad in [{"edges": [["0100", "../x"]]}, {"paths": [["0100", "１００１"]]},
                    {"paths": [["0101", "0102&d=0100"]]}, {"paths": [["0100"] * 1000]},
                    {"edges": plan["edges"] * 1000}, {"url": "https://example.org"}]:
            with self.subTest(fields=bad.keys()), self.assertRaises(ValueError):
                sources.domestic(fetch, {**plan, **bad})
        self.assertEqual(fetch.mock_calls, [])

    def test_unknown_station_never_reaches_planner(self):
        plan = sources.planner_request(self.topology)
        fetch = Mock()
        with patch("sources.timetables", return_value=(self.times[:-1], [])), self.assertRaisesRegex(ValueError, "station"):
            sources.domestic(fetch, plan)
        self.assertEqual(fetch.mock_calls, [])
