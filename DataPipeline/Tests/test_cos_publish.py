import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, call

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from cos_publish import MANIFEST, PACK, publish


class PublishTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.body = b"packed\nbytes"
        self.manifest = dict(cityID="cn-shanghai", version=2, packedSize=len(self.body),
                             packedSHA256=hashlib.sha256(self.body).hexdigest())
        self.header = self.write_package(self.manifest, self.body)
        self.remote = {}
        self.store = Mock()
        self.store.get.side_effect = self.remote.get
        self.store.put.side_effect = lambda key, data, public: self.remote.update({key: data})

    def write_package(self, manifest, body):
        header = json.dumps(manifest).encode() + b"\n"
        (self.folder / "manifest.json").write_bytes(header)
        (self.folder / "cn-shanghai.metro").write_bytes(header + body)
        return header

    def test_pack_verified_before_manifest_and_no_repeat_writes(self):
        publish(self.store, self.folder)
        self.assertEqual(self.store.mock_calls, [
            call.get(MANIFEST), call.get(PACK),
            call.put(PACK, self.header + self.body, public=True), call.get(PACK),
            call.put(MANIFEST, self.header, public=True), call.get(MANIFEST)])
        self.store.reset_mock()
        publish(self.store, self.folder)
        self.store.put.assert_not_called()

    def test_corruption_and_recovery(self):
        self.remote[MANIFEST] = json.dumps(dict(self.manifest, version=1)).encode()
        self.store.put.side_effect = lambda key, data, public: self.remote.update({key: b"partial"})
        with self.assertRaisesRegex(ValueError, "readback"):
            publish(self.store, self.folder)
        self.assertEqual(json.loads(self.remote[MANIFEST])["version"], 1)
        self.store.put.assert_called_once_with(PACK, self.header + self.body, public=True)
        self.remote[MANIFEST] = self.header
        self.store.put.side_effect = lambda key, data, public: self.remote.update({key: data})
        self.store.reset_mock()
        publish(self.store, self.folder)
        self.store.put.assert_called_once_with(PACK, self.header + self.body, public=True)

    def test_interrupted_after_pack_resumes_at_manifest(self):
        self.remote[PACK] = self.header + self.body
        publish(self.store, self.folder)
        self.store.put.assert_called_once_with(MANIFEST, self.header, public=True)

    def test_reject_rollback_or_conflicting_manifest(self):
        for changes in [dict(version=3), dict(signature="other"), dict(version=1, cityID="other")]:
            self.remote[MANIFEST] = json.dumps(dict(self.manifest, **changes)).encode()
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                publish(self.store, self.folder)
        self.store.put.assert_not_called()

    def test_reject_mismatched_local_files(self):
        for changes in [dict(cityID="other"), dict(packedSize=1), dict(packedSHA256="bad"), dict()]:
            self.write_package(dict(self.manifest, **changes), self.body)
            if not changes:
                (self.folder / "manifest.json").write_bytes(b"{}\n")
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                publish(self.store, self.folder)
        self.assertEqual(self.store.mock_calls, [])
