"""Build a release candidate without writing to the application's trusted baseline."""
import argparse
from datetime import datetime, timezone, timedelta
import hashlib
import json
import os
from pathlib import Path
import sqlite3

from build import BUNDLE, build
from sources import read_snapshot, require


def fingerprint(path):
    # Version and Overpass extraction date alone are not service changes.
    digest = hashlib.sha256()
    with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as db:
        for line in db.iterdump():
            if line.startswith('INSERT INTO "metadata"'):
                fields = db.execute("SELECT city_id,name,timezone,attribution FROM metadata").fetchone()
                line = json.dumps(fields, ensure_ascii=False)
            digest.update((line + "\n").encode())
    return digest.hexdigest()


def prepare(source, destination, previous=None, force=False):
    baseline = json.loads((BUNDLE / "manifest.json").read_text())
    prior = json.loads(previous.read_text()) if previous else None
    if prior:
        require(prior["cityID"] == baseline["cityID"], "wrong release city")
    date = datetime.now(timezone(timedelta(hours=8))).strftime("%Y%m%d")
    version = max(int(date + "01"), baseline["version"] + 1, prior["version"] + 1 if prior else 0)
    candidate = destination.resolve() / ("city_" + baseline["cityID"] + ".sqlite")
    require(candidate.parent != BUNDLE.resolve(), "release candidates must be isolated")
    build(candidate, read_snapshot(source), version)
    sha = fingerprint(candidate)
    report = {"cityID": baseline["cityID"], "version": version, "fingerprint": sha}
    (destination / "network.json").write_text(json.dumps(report, sort_keys=True) + "\n")
    changed = force or prior is None or prior["fingerprint"] != sha or prior["version"] < baseline["version"]
    return {"version": version, "changed": str(changed).lower()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    parser.add_argument("--previous", type=Path)
    parser.add_argument("--force", action="store_true")
    result = prepare(**vars(parser.parse_args()))
    print(json.dumps(result))
    if "GITHUB_OUTPUT" in os.environ:
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            for key, value in result.items():
                print(f"{key}={value}", file=output)
