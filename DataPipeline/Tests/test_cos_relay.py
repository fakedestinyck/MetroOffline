import gzip
from io import BytesIO
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import cos_relay as relay
from cos_relay import REQUEST, RESPONSE
import sources


class RelayTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.output = Path(directory.name) / "snapshot.gz"
        self.store = Mock()
        for name, value in [
            ("sources.CACHE", Path(directory.name)), ("sources.openmetro", Mock(return_value={"lines": []})),
            ("sources.planner_request", Mock(return_value={"paths": []})), ("sources.osm_stations", Mock()),
            ("sources.domestic", Mock(return_value={"times": [1], "discrepancies": []})),
            ("cos_relay.time", Mock()),
        ]:
            change = patch(name, value)
            change.start()
            self.addCleanup(change.stop)
        relay.time.time.return_value = 100

    def test_round_trip_ignores_stale_response_and_cleans_up(self):
        objects = {RESPONSE: gzip.compress(b'{"id":"previous"}')}
        self.store.get.side_effect = objects.get
        self.store.put.side_effect = objects.__setitem__
        self.store.delete.side_effect = objects.__delitem__
        relay.time.sleep.side_effect = lambda seconds: relay.worker(self.store)
        with patch("sources.merge", side_effect=lambda topology, features, result: result) as merge:
            relay.collect(self.store, self.output)
        self.assertEqual(objects, {})
        self.assertEqual(sources.read_snapshot(self.output), sources.domestic.return_value)
        merge.assert_called_once_with(sources.openmetro.return_value, sources.osm_stations.return_value,
                                      sources.domestic.return_value)
        self.assertEqual(sources.domestic.call_args.args[1], sources.planner_request.return_value)

    def test_timeout_and_late_match_never_use_snapshot(self):
        def late_response(key):
            job = json.loads(self.store.put.call_args.args[1])
            relay.time.time.return_value = job["deadline"]
            return gzip.compress(json.dumps({"id": job["id"]}).encode())
        self.store.get.side_effect = late_response
        with self.assertRaises(TimeoutError):
            relay.collect(self.store, self.output)
        self.assertEqual(self.store.delete.call_args_list, [call(REQUEST), call(RESPONSE)])
        self.assertFalse(self.output.exists())

    def test_cleanup_even_when_delete_request_fails(self):
        sources.osm_stations.side_effect = ValueError()
        self.store.delete.side_effect = [RuntimeError(), None]
        with self.assertRaises(RuntimeError):
            relay.collect(self.store, self.output)
        self.assertEqual(self.store.delete.call_args_list, [call(REQUEST), call(RESPONSE)])

    def test_worker_skips_missing_expired_or_superseded_jobs(self):
        self.store.get.side_effect = [None, b'{"deadline":100}', b'{"id":"first","deadline":101,"plan":{}}',
                                      b'{"id":"second","deadline":101,"plan":{}}']
        relay.worker(self.store)
        relay.worker(self.store)
        sources.domestic.assert_not_called()
        relay.worker(self.store)
        sources.domestic.assert_called_once()
        self.store.put.assert_not_called()

    def test_decompression_limit(self):
        self.store.get.return_value = gzip.compress(b"x" * 100)
        with patch("cos_relay.MAX_JSON", 20), self.assertRaisesRegex(ValueError, "oversized"):
            relay.collect(self.store, self.output)
        self.assertFalse(self.output.exists())


class StorageTests(unittest.TestCase):
    def setUp(self):
        config = json.dumps(dict(bucket="test", region="test", id="test", key="test"))
        with patch.dict(os.environ, METRO_COS=config), patch("cos_relay.CosS3Client"):
            self.store = relay.COS()
            self.assertNotIn("METRO_COS", os.environ)
        self.client = self.store.client

    def test_cos_does_not_leak_errors_or_hide_access_denials(self):
        for status in (401, 403, 404, 500):
            self.client.get_object.side_effect = relay.CosServiceError("GET", {"message": "confidential"}, status)
            if status == 404:
                self.assertIsNone(self.store.get(REQUEST))
            else:
                with self.assertRaisesRegex(RuntimeError, f"^COS get_object failed \\(HTTP {status}\\)$"):
                    self.store.get(REQUEST)
        self.client.put_object.side_effect = OSError("confidential")
        with self.assertRaisesRegex(RuntimeError, "^COS put_object failed$"):
            self.store.put(RESPONSE, b"data")

    def test_read_limit_and_explicit_public_acl(self):
        body = self.client.get_object.return_value["Body"]
        body.get_raw_stream.side_effect = [BytesIO(b"content"), BytesIO(b"x" * 65537)]
        self.assertEqual(self.store.get(REQUEST), b"content")
        with self.assertRaises(RuntimeError):
            self.store.get(REQUEST)
        self.store.put(RESPONSE, b"private")
        self.assertNotIn("ACL", self.client.put_object.call_args.kwargs)
        self.store.put("pack", b"public", public=True)
        self.client.put_object.assert_called_with(Bucket="test", Key="pack", Body=b"public",
                                                  EnableMD5=True, ACL="public-read", CacheControl="no-cache")
