"""Exchange one Shanghai collection plan and its result via private COS objects."""
import argparse
import gzip
from io import BytesIO
import json
import logging
import os
from pathlib import Path
import secrets
import time

from qcloud_cos import CosConfig, CosS3Client, CosServiceError

import sources
from sources import require

REQUEST = "metrooffline/relay/request.json"
RESPONSE = "metrooffline/relay/response.json.gz"
MAX_RESPONSE = 4 * 1024 * 1024
MAX_JSON = 16 * 1024 * 1024


class COS:
    def __init__(self):
        # SDK retries and exceptions can contain signed headers and endpoint names.
        for name in ("qcloud_cos", "urllib3"):
            logging.getLogger(name).setLevel(logging.CRITICAL + 1)
        config = json.loads(os.environ.pop("METRO_COS"))
        self.bucket = config["bucket"]
        self.client = CosS3Client(CosConfig(Region=config["region"], SecretId=config["id"],
                                           SecretKey=config["key"], Scheme="https", Timeout=30))

    def _call(self, operation, key, **options):
        try:
            result = getattr(self.client, operation)(Bucket=self.bucket, Key=key, **options)
            if operation == "get_object":
                limit = 65536 if key == REQUEST else MAX_RESPONSE
                with result["Body"].get_raw_stream() as stream:
                    data = stream.read(limit + 1)
                require(len(data) <= limit, "oversized COS object")
                return data
        except CosServiceError as error:
            status = error.get_status_code()
            if operation == "get_object" and status == 404:
                return None
            raise RuntimeError(f"COS {operation} failed (HTTP {status})") from None
        except Exception:
            raise RuntimeError(f"COS {operation} failed") from None

    def get(self, key):
        return self._call("get_object", key)

    def put(self, key, data, public=False):
        options = dict(ACL="public-read", CacheControl="no-cache") if public else {}
        self._call("put_object", key, Body=data, EnableMD5=True, **options)

    def delete(self, key):
        self._call("delete_object", key)


def worker(store):
    raw = store.get(REQUEST)
    if raw is None:
        return
    job = json.loads(raw)
    if time.time() >= job["deadline"]:
        return
    data = sources.domestic(sources.Fetcher(False), job["plan"])
    result = json.dumps(dict(id=job["id"], data=data), ensure_ascii=False).encode()
    require(len(result) <= MAX_JSON, "oversized domestic data")
    packed = gzip.compress(result)
    require(len(packed) <= MAX_RESPONSE, "oversized domestic archive")
    if store.get(REQUEST) == raw and time.time() < job["deadline"]:
        store.put(RESPONSE, packed)


def collect(store, output):
    fetch = sources.Fetcher(False)
    topology = sources.openmetro(fetch)
    job = dict(id=secrets.token_hex(16), deadline=int(time.time()) + 18 * 60, plan=sources.planner_request(topology))
    try:
        store.put(REQUEST, json.dumps(job).encode())
        features = sources.osm_stations(fetch)
        while time.time() < job["deadline"]:
            packed = store.get(RESPONSE)
            if packed is not None:
                with gzip.GzipFile(fileobj=BytesIO(packed)) as stream:
                    raw = stream.read(MAX_JSON + 1)
                require(len(raw) <= MAX_JSON, "oversized domestic data")
                result = json.loads(raw)
                if result["id"] == job["id"] and time.time() < job["deadline"]:
                    data = sources.merge(topology, features, result["data"])
                    sources.write_snapshot(data, output)
                    print(len(data["times"]), "time rows,", len(data["discrepancies"]), "exchange differences")
                    return
            time.sleep(15)
        raise TimeoutError("No matching Shanghai collection before the deadline")
    finally:
        try:
            store.delete(REQUEST)
        finally:
            store.delete(RESPONSE)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("worker")
    commands.add_parser("collect").add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "worker":
        worker(COS())
    else:
        collect(COS(), args.output)
