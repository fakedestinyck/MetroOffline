"""Mirror a verified Shanghai release, switching the manifest after the pack is readable."""
import argparse
import hashlib
import json
from pathlib import Path

from cos_relay import COS
from sources import require

PACK = "metrooffline/shanghai/cn-shanghai.metro"
MANIFEST = "metrooffline/shanghai/manifest.json"


def publish(store, directory):
    header = (directory / "manifest.json").read_bytes()
    archive = (directory / "cn-shanghai.metro").read_bytes()
    line, body = archive.split(b"\n", 1)
    require(line + b"\n" == header, "pack and manifest differ")
    manifest = json.loads(header)
    require(manifest["cityID"] == "cn-shanghai", "wrong release city")
    require(len(body) == manifest["packedSize"] and hashlib.sha256(body).hexdigest() == manifest["packedSHA256"],
            "pack integrity check failed")

    current = store.get(MANIFEST)
    if current is not None and current != header:
        previous = json.loads(current)
        require(previous["cityID"] == manifest["cityID"], "wrong mirror city")
        require(previous["version"] < manifest["version"], "refusing rollback or conflicting release")

    for key, data, prior in [(PACK, archive, store.get(PACK)), (MANIFEST, header, current)]:
        if prior != data:
            store.put(key, data, public=True)
            require(store.get(key) == data, "COS readback mismatch")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    publish(COS(), args.directory)
